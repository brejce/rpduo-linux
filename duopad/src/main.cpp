// duopad：下屏分裂键盘 + 触摸板。画在 DSI-2 上，按键经 uinput 打到上屏焦点窗口，
// 下屏触摸自己读 evdev 并 EVIOCGRAB 独占（不依赖 compositor 的触摸路由）。
#include <poll.h>
#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>
#include <vector>

#include "evdev.h"
#include "input/haptics.h"
#include "input/touch_evdev.h"
#include "input/uinput_device.h"
#include "input/uinput_mouse.h"
#include "keys.h"
#include "layout.h"
#include "render.h"
#include "settings.h"
#include "touchpad.h"
#include "wayland.h"
#include "x11.h"

// X.h 把 None 定义成宏，layout.h 的枚举器（Icon::None 等）会因此炸掉。
// duopad 只用 X 的窗口/图像接口，不需要任何 X 资源常量，先去宏再用。
#ifdef None
#undef None
#endif
#ifdef Status
#undef Status
#endif

namespace {

constexpr int WIDTH = 1280;
constexpr int HEIGHT = 960;
constexpr int64_t LONG_PRESS_MS = 400;  // 长按多久开始连发 / 直出副标签
constexpr int64_t REPEAT_MS = 55;       // 连发间隔
constexpr int HAPTIC_KEY_MS = 45;       // 按键振动时长（照 splitkey 的「中」档）
constexpr int HAPTIC_TAP_EXTRA_MS = 6;  // 触摸板点击略长一点，区分「手势」和「按键」
// 下屏触摸屏的 evdev 设备名（DUOPAD_TOUCH_NAME 可覆盖）
constexpr const char* TOUCH_NAME = "bottom_touchscreen";
// 下屏背光（Armada device-env：ARMADA_SECONDARY_BACKLIGHT=ae96000.dsi.0）。
// 权限由 /etc/udev/rules.d/99-duopad-backlight.rules 放开给 input 组。
constexpr const char* BL_PATH = "/sys/class/backlight/ae96000.dsi.0/brightness";
constexpr const char* BL_MAX_PATH = "/sys/class/backlight/ae96000.dsi.0/max_brightness";
constexpr int DIM_PERCENT = 15;  // 暗屏降到原亮度的百分比

int64_t now_ms() {
    timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

// CLOCK_BOOTTIME 含挂起时长；它和 MONOTONIC 的差值变大 = 刚从挂起里回来
int64_t now_boot_ms() {
    timespec ts;
    clock_gettime(CLOCK_BOOTTIME, &ts);
    return ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

struct Press {
    int id;
    const Key* key;
    float x, y;       // 最后一次触摸位置，抬起时用它判断还按在原键上
    int64_t next_ms;  // 0 = 没有定时任务
    bool long_fired;
};

// 按住会连发的键：空格 / ⌫ / 方向键（照 splitkey KeyboardView.repeatable）
bool repeatable(const KeySpec& spec) {
    if (spec.action.kind == ActionKind::Char) return spec.action.ch == ' ';
    if (spec.action.kind != ActionKind::Key) return false;
    switch (spec.action.code) {
        case EV_BACKSPACE:
        case EV_DELETE:
        case EV_LEFT:
        case EV_RIGHT:
        case EV_UP:
        case EV_DOWN:
            return true;
        default:
            return false;
    }
}

int read_backlight() {
    FILE* f = std::fopen(BL_PATH, "r");
    if (f == nullptr) return -1;
    int v = -1;
    const int n = std::fscanf(f, "%d", &v);
    std::fclose(f);
    return n == 1 ? v : -1;
}

void write_backlight(int v) {
    if (v < 0) return;
    FILE* f = std::fopen(BL_PATH, "w");
    if (f == nullptr) {
        std::fprintf(stderr, "duopad: 写不了背光（%s）\n", BL_PATH);
        return;
    }
    std::fprintf(f, "%d", v);
    std::fclose(f);
}

// 内核挂起计数器：每次 suspend +1。比时钟差值可靠（s2idle 下 MONOTONIC 可能不停走）。
int read_suspend_count() {
    FILE* f = std::fopen("/sys/power/suspend_stats/success", "r");
    if (f == nullptr) return -1;
    int v = -1;
    if (std::fscanf(f, "%d", &v) != 1) v = -1;
    std::fclose(f);
    return v;
}

int read_backlight_max() {
    FILE* f = std::fopen(BL_MAX_PATH, "r");
    if (f == nullptr) return 3445;  // RP Duo 下屏的硬件最大值
    int v = 3445;
    if (std::fscanf(f, "%d", &v) != 1) v = 3445;
    std::fclose(f);
    return v < 1 ? 3445 : v;
}

class App {
public:
    bool init(const std::string& output_name, int width, int height, bool toplevel, bool x11);
    bool init_common(int width, int height);
    void run();
    // 退出前还原背光，别让下屏卡在暗屏值
    void finish() {
        if (saved_bl_ >= 0) write_backlight(saved_bl_);
    }

private:
    void down(int id, float x, float y);
    void motion(int id, float x, float y);
    void up(int id);
    void cancel();
    void toggle_pad_expanded();
    void settings_press(float x, float y);
    void sync_params();
    void wake_screen();
    void tick();
    int next_timeout_ms() const;
    void fire(const Key* key);
    void draw();
    std::vector<const Key*> pressed_keys() const;
    Press* find_press(int id);

    Wayland wl_;
    X11Backend x11_;  // --x11 时用：gamescope 不重画 shm wayland 客户端，XWayland 正常
    Layout layout_;
    input::UinputDevice uinput_;  // 一台设备同时当键盘和鼠标
    Keyboard kbd_{uinput_};
    input::UinputMouse mouse_{uinput_};
    input::TouchEvdev touch_;  // 独占下屏触摸；打不开就退回 wl_touch
    Touchpad touchpad_;
    input::Haptics haptic_;  // aw86927 马达；打不开就是没振动，照常跑
    int haptic_ms_ = 0;      // 0 = 关闭（DUOPAD_HAPTIC_MS=0）
    Params params_;           // 设置页参数（$HOME/.config/duopad.conf 持久化）
    bool settings_open_ = false;
    // 超时亮度状态：0 正常 / 1 已暗屏 / 2 已熄屏。下屏空闲才计时，触摸即唤醒。
    int64_t last_touch_ms_ = 0;
    int screen_state_ = 0;
    int saved_bl_ = -1;  // 暗屏前的背光值，唤醒时还原
    int64_t boot_mono_off_ms_ = 0;  // 挂起探测器（后备）：BOOTTIME-MONOTONIC 基准差
    int suspend_count_ = -1;         // 挂起探测器（主）：内核 suspend_stats 计数
    std::vector<Press> presses_;
};

bool App::init(const std::string& output_name, int width, int height, bool toplevel, bool x11) {
    if (x11) {
        // 触摸自己读 evdev、UI 不吃 X 事件，所以 X 后端不需要 wayland 那套回调。
        if (!x11_.connect(nullptr)) return false;
        if (!x11_.create_window(width, height)) {
            std::fprintf(stderr, "duopad: 创建 X11 窗口失败\n");
            return false;
        }
        return init_common(width, height);
    }
    if (!wl_.connect()) return false;

    wl_output* output = wl_.find_output(output_name);
    if (output == nullptr) {
        std::fprintf(stderr, "duopad: 找不到输出 %s，可用输出：\n", output_name.c_str());
        for (const auto& info : wl_.outputs()) {
            std::fprintf(stderr, "  %s\n", info->name.empty() ? "(unnamed)" : info->name.c_str());
        }
        return false;
    }

    if (!wl_.create_surface(output, width, height, toplevel)) {
        std::fprintf(stderr, "duopad: 创建 surface 失败\n");
        return false;
    }
    return init_common(width, height);
}

// 公共部分：uinput、振动、触摸 evdev、触摸板。两个后端都要走。
bool App::init_common(int width, int height) {
    params_load(params_);  // 设置页参数；没配置文件就用默认值
    last_touch_ms_ = now_ms();  // 空闲计时从启动开始算
    boot_mono_off_ms_ = now_boot_ms() - now_ms();
    suspend_count_ = read_suspend_count();
    // 上个进程被 kill 时 finish() 跑不到，下屏可能黑着留在那：启动直接修回。
    // （正常重启/首次开机时驱动自己会亮，这里不会误触发）
    if (read_backlight() == 0) write_backlight(read_backlight_max());
    sync_params();
    // 调试用：让程序启动就停在设置页（远程截图/排查用，正常启动不受影响）
    settings_open_ = std::getenv("DUOPAD_START_SETTINGS") != nullptr;
    if (!uinput_.open()) {
        std::fprintf(stderr, "duopad: 初始化 uinput 设备失败（/dev/uinput 权限？）\n");
        return false;
    }
    touchpad_.attach(&layout_, &mouse_, &kbd_);
    touchpad_.on_click = [this] {
        if (haptic_ms_ > 0) haptic_.play(now_ms(), haptic_ms_ + HAPTIC_TAP_EXTRA_MS);
    };

    const char* haptic_env = std::getenv("DUOPAD_HAPTIC_MS");
    haptic_ms_ = haptic_env != nullptr ? std::atoi(haptic_env) : params_.haptic_ms;
    if (haptic_ms_ < 0) haptic_ms_ = 0;
    if (haptic_ms_ > 0) {
        if (haptic_.open()) {
            std::fprintf(stderr, "duopad: 按键振动 %s（%dms，DUOPAD_HAPTIC_MS 可调）\n",
                         haptic_.path().c_str(), haptic_ms_);
        } else {
            std::fprintf(stderr, "duopad: 没有振动设备（aw86927-haptics），按键反馈关闭\n");
        }
    }

    const char* touch_name_env = std::getenv("DUOPAD_TOUCH_NAME");
    const std::string touch_name = touch_name_env ? touch_name_env : TOUCH_NAME;
    if (touch_.open(touch_name)) {
        std::fprintf(stderr, "duopad: 独占触摸 %s（%s）\n", touch_.path().c_str(),
                     touch_name.c_str());
        touch_.set_surface_size(width, height);
        touch_.on_down = [this](int id, float x, float y) { down(id, x, y); };
        touch_.on_move = [this](int id, float x, float y) { motion(id, x, y); };
        touch_.on_up = [this](int id) { up(id); };
        touch_.on_cancel = [this] { cancel(); };
    } else if (x11_.ok()) {
        std::fprintf(stderr, "duopad: X11 后端没有 evdev 触摸，打不开只能退出\n");
        return false;
    } else {
        std::fprintf(stderr,
                     "duopad: 退回 compositor 的 wl_touch 路径（多指可能被路由到上屏，"
                     "见 README「为什么自己读 evdev」）\n");
        wl_.on_touch_down = [this](int id, float x, float y) { down(id, x, y); };
        wl_.on_touch_motion = [this](int id, float x, float y) { motion(id, x, y); };
        wl_.on_touch_up = [this](int id) { up(id); };
        wl_.on_touch_cancel = [this] { cancel(); };
    }

    if (!x11_.ok()) {
        wl_.on_configure = [this](int w, int h) {
            cancel();  // 布局重算会让 Key 指针和触摸坐标一起失效
            layout_.recompute(w, h);
            touch_.set_surface_size(w, h);
            draw();
        };
    } else {
        // wayland 靠 configure 触发首帧；X11 没有等价回调，map/Expose 时自己画
        x11_.on_expose = [this] { draw(); };
        layout_.recompute(width, height);
        draw();
    }
    return true;
}

void App::run() {
    const bool use_x11 = x11_.ok();
    while (use_x11 ? x11_.running : wl_.running) {
        pollfd fds[2];
        nfds_t count = 0;
        if (x11_.ok()) {
            fds[count++] = pollfd{x11_.fd(), POLLIN, 0};
        } else {
            if (!wl_.begin_poll()) break;
            fds[count++] = pollfd{wl_.fd(), POLLIN, 0};
        }
        const bool has_touch = touch_.ok();
        if (has_touch) fds[count++] = pollfd{touch_.fd(), POLLIN, 0};

        const int ready = ::poll(fds, count, next_timeout_ms());
        if (x11_.ok()) {
            if (ready > 0 && (fds[0].revents & POLLIN)) {
                if (!x11_.dispatch()) break;
            }
            if (ready > 0 && (fds[0].revents & (POLLERR | POLLHUP))) break;
        } else {
            const bool wl_readable = ready > 0 && (fds[0].revents & POLLIN) != 0;
            if (!wl_.end_poll(wl_readable)) break;
            if (ready > 0 && (fds[0].revents & (POLLERR | POLLHUP))) wl_.running = false;
        }

        // evdev 可读就一次读到 EAGAIN，期间不阻塞 wayland
        if (ready > 0 && has_touch && (fds[1].revents & POLLIN)) touch_.drain();
        if (ready > 0 && has_touch && (fds[1].revents & (POLLERR | POLLHUP))) {
            std::fprintf(stderr, "duopad: 触摸设备出错，停止使用（键盘照常，重启程序可重试）\n");
            touch_.close();
            cancel();
        }

        tick();
    }
}

Press* App::find_press(int id) {
    auto it = std::find_if(presses_.begin(), presses_.end(),
                           [id](const Press& p) { return p.id == id; });
    return it == presses_.end() ? nullptr : &*it;
}

void App::settings_press(float x, float y) {
    // 设置页是全屏的：按下就改值（不用抬起确认），改完立刻存盘重画。
    int row = 0;
    const SettingHit hit = settings_hit(x, y, WIDTH, HEIGHT, row);
    if (hit == SettingHit::None) return;
    if (hit == SettingHit::Close) {
        settings_open_ = false;
        draw();
        return;
    }
    params_set(params_, row, params_step(params_, row, hit == SettingHit::Inc));
    params_save(params_);
    sync_params();
    if (haptic_ms_ > 0) haptic_.play(now_ms(), haptic_ms_);
    draw();
}

// 参数变了：把副本同步进触摸板，振动时长走 App 自己的字段
void App::sync_params() {
    touchpad_.set_params(params_.speed, params_.accel_cap, params_.wheel_px, params_.tap_ms,
                         params_.inertia);
    haptic_ms_ = params_.haptic_ms;
}

// 暗屏/熄屏后的唤醒：还原背光，且这次触摸不楼任何键（防误触）
void App::wake_screen() {
    if (screen_state_ != 0) {
        // 没存到原值（外部把背光写 0 之类）就亮到最大，别黑屏死循环
        write_backlight(saved_bl_ > 0 ? saved_bl_ : read_backlight_max());
        saved_bl_ = -1;
        screen_state_ = 0;
        draw();
    }
}

void App::down(int id, float x, float y) {
    last_touch_ms_ = now_ms();
    if (screen_state_ != 0) {
        if (std::getenv("DUOPAD_DEBUG") != nullptr) {
            std::fprintf(stderr, "duopad-dbg: 唤醒触摸 id=%d state=%d\n", id, screen_state_);
        }
        wake_screen();
        return;  // 唤醒这一次只亮屏，不触发任何键/手势
    }
    if (settings_open_) {
        settings_press(x, y);
        return;
    }
    if (std::getenv("DUOPAD_DEBUG") != nullptr) {
        const Key* h0 = layout_.hit(x, y);
        const Rect& p0 = layout_.pad();
        std::fprintf(stderr, "duopad-dbg: down id=%d (%.1f,%.1f) hit=%s pad=(%d,%d %dx%d)\n", id, x,
                     y, h0 ? h0->spec->label : "none", p0.x, p0.y, p0.w, p0.h);
    }
    // 放大/缩小按钮先于一切手势判定，否则会被当成点按（TouchpadView 同序）
    if (layout_.in_zoom_button(x, y)) {
        if (haptic_ms_ > 0) haptic_.play(now_ms(), haptic_ms_);  // 按下就震，不等抬起
        toggle_pad_expanded();
        return;
    }

    const Key* key = layout_.hit(x, y);
    if (key != nullptr) {
        Press press{id, key, x, y, 0, false};
        if (key->spec->sub != nullptr || repeatable(*key->spec)) {
            press.next_ms = now_ms() + LONG_PRESS_MS;
        }
        if (haptic_ms_ > 0) haptic_.play(now_ms(), haptic_ms_);  // 按下就震（抬手再震会滞后）
        presses_.push_back(press);
        draw();
        return;
    }

    if (touchpad_.accepts(x, y)) touchpad_.down(id, x, y);
}

void App::motion(int id, float x, float y) {
    last_touch_ms_ = now_ms();
    if (Press* press = find_press(id)) {
        press->x = x;
        press->y = y;
        return;
    }
    touchpad_.move(id, x, y);
}

void App::up(int id) {
    last_touch_ms_ = now_ms();
    Press* found = find_press(id);
    if (found == nullptr) {
        touchpad_.up(id);
        return;
    }
    const Press press = *found;  // 可能是最后一个元素，先拷一份
    presses_.erase(presses_.begin() + (found - presses_.data()));

    // 只有抬起时还落在按下的那个键上才触发
    const Key* key = layout_.hit(press.x, press.y);
    if (!press.long_fired && key != nullptr && key == press.key) fire(key);
    draw();
}

void App::cancel() {
    presses_.clear();
    touchpad_.cancel();
    draw();
}

void App::toggle_pad_expanded() {
    presses_.clear();
    touchpad_.cancel();
    layout_.toggle_pad_expanded();
    draw();
}

void App::tick() {
    haptic_.tick(now_ms());
    touchpad_.tick();

    const int64_t now = now_ms();
    // 整机挂起探测①（主）：内核挂起计数涨了 = 刚醒。
    {
        const int sc = read_suspend_count();
        if (suspend_count_ >= 0 && sc > suspend_count_ && screen_state_ != 0) {
            if (std::getenv("DUOPAD_DEBUG") != nullptr) {
                std::fprintf(stderr, "duopad-dbg: 挂起计数 %d → %d，唤醒\n", suspend_count_, sc);
            }
            last_touch_ms_ = now;
            wake_screen();
        }
        if (sc >= 0) suspend_count_ = sc;
    }
    // 整机挂起探测②（后备）：挂起时 MONOTONIC 停走、BOOTTIME 继续走，差值跳变 > 500ms。
    {
        const int64_t off = now_boot_ms() - now;
        if (off > boot_mono_off_ms_ + 500 && screen_state_ != 0) {
            if (std::getenv("DUOPAD_DEBUG") != nullptr) {
                std::fprintf(stderr, "duopad-dbg: 时钟差值 %lld → %lld，唤醒\n",
                             (long long)boot_mono_off_ms_, (long long)off);
            }
            last_touch_ms_ = now;
            wake_screen();
        }
        boot_mono_off_ms_ = off;
    }
    // 超时亮度：下屏空闲 dim_sec 秒 → 降到 15%；再过 off_sec 秒 → 归零（0 = 关）
    if (screen_state_ == 0 && params_.dim_sec > 0 &&
        now - last_touch_ms_ >= params_.dim_sec * 1000) {
        const int bl = read_backlight();
        if (bl > 0) {  // 正常暗屏：存原值再降
            saved_bl_ = bl;
            write_backlight(bl * DIM_PERCENT / 100);
            screen_state_ = 1;
        } else {  // 外部已经把屏关了：直接当熄屏态管
            screen_state_ = 2;
        }
    } else if (screen_state_ == 1 && params_.off_sec > 0 &&
               now - last_touch_ms_ >= (params_.dim_sec + params_.off_sec) * 1000) {
        write_backlight(0);
        screen_state_ = 2;
    }

    bool changed = false;
    for (size_t i = 0; i < presses_.size(); ++i) {
        Press& p = presses_[i];
        if (p.next_ms == 0 || now < p.next_ms) continue;
        if (!p.long_fired) {
            p.long_fired = true;
            if (p.key->spec->sub != nullptr) {  // 字母键长按直出副标签，不连发
                kbd_.send_char(p.key->spec->sub[0]);
                p.next_ms = 0;
                changed = true;
                continue;
            }
        }
        const Key* key = p.key;  // 换层 / 全屏触摸板会清空 presses_，之后不能再碰 p
        fire(key);
        if (i >= presses_.size() || presses_[i].key != key) break;
        presses_[i].next_ms = now + REPEAT_MS;
        changed = true;
    }
    if (changed) draw();
}

int App::next_timeout_ms() const {
    int best = touchpad_.next_timeout_ms();
    const int haptic_wait = haptic_.next_timeout_ms(now_ms());
    if (haptic_wait >= 0 && (best < 0 || haptic_wait < best)) best = haptic_wait;
    // 超时亮度的下一个期限（到点醒来干活，poll 别一直睡）
    if (screen_state_ == 0 && params_.dim_sec > 0) {
        int64_t delay = last_touch_ms_ + params_.dim_sec * 1000 - now_ms();
        if (delay < 0) delay = 0;
        if (best < 0 || delay < best) best = static_cast<int>(delay);
    } else if (screen_state_ == 1 && params_.off_sec > 0) {
        int64_t delay =
                last_touch_ms_ + (params_.dim_sec + params_.off_sec) * 1000 - now_ms();
        if (delay < 0) delay = 0;
        if (best < 0 || delay < best) best = static_cast<int>(delay);
    }
    // 2 秒心跳：挂起探测靠 tick 跑，不能让 poll 无限期睡下去
    if (best < 0 || best > 2000) best = 2000;
    const int64_t now = now_ms();
    for (const Press& p : presses_) {
        if (p.next_ms == 0) continue;
        int64_t delay = p.next_ms - now;
        if (delay < 0) delay = 0;
        if (best < 0 || delay < best) best = static_cast<int>(delay);
    }
    return best;  // -1 = 一直等事件
}

void App::fire(const Key* key) {
    const Action action = key->spec->action;  // 换层/换几何会重算布局，按值拿一份
    switch (action.kind) {
        case ActionKind::Char:
            kbd_.send_char(action.ch);
            break;
        case ActionKind::Key:
            kbd_.send_keycode(action.code);
            break;
        case ActionKind::Mod:
            kbd_.tap_mod(action.mod);
            break;
        case ActionKind::Layer:
            presses_.clear();
            layout_.set_layer(action.layer);
            break;
        case ActionKind::Settings:
            settings_open_ = true;
            presses_.clear();
            break;
        case ActionKind::PadToggle:
            toggle_pad_expanded();
            break;
        case ActionKind::Exit:
            wl_.running = false;
            break;
        case ActionKind::None:
            break;
    }
}

std::vector<const Key*> App::pressed_keys() const {
    std::vector<const Key*> keys;
    for (const Press& p : presses_) {
        if (p.key != nullptr) keys.push_back(p.key);
    }
    return keys;
}

void App::draw() {
    if (x11_.ok()) {
        Canvas* canvas = x11_.begin_frame();
        if (canvas == nullptr) return;
        if (settings_open_) render_settings(*canvas, params_);
        else render_ui(*canvas, layout_, kbd_.mods(), pressed_keys());
        x11_.present();
        return;
    }
    // 两块 shm buffer 都画：present() 只 attach 当前那块，合成器却可能按自己的节奏
    // 交替显示两块。只画一块的话，切换布局（键盘 ↔ 全屏触摸板）后另一块永远是旧画面，
    // 下屏就会在两张图之间闪。
    for (size_t i = 0; i < wl_.buffer_count(); ++i) {
        Canvas* canvas = wl_.canvas_at(i);
        if (canvas == nullptr) continue;
        if (settings_open_) render_settings(*canvas, params_);
        else render_ui(*canvas, layout_, kbd_.mods(), pressed_keys());
    }
    wl_.present();
}

void usage() {
    std::fprintf(stderr,
                 "用法: duopad [--output NAME] [--toplevel] [--list-outputs] [--probe-touch] [--probe-haptics]\n"
                 "  --output NAME   画在哪个输出上，默认 DSI-2\n"
                 "  --toplevel      用 xdg-shell 全屏窗口代替 layer surface（gamescope 不合成 layer surface）\n"
                 "  --x11           走 XWayland（gamescope 不重画 shm wayland 客户端，但重画 X 窗口）\n"
                 "  --list-outputs  只列出输出名后退出\n"
                 "  --probe-touch   只查下屏触摸设备（evdev 节点 + abs 范围）后退出，"
                 "不需要 compositor\n"
                 "                  设备名默认 %s，可用 DUOPAD_TOUCH_NAME 覆盖\n"
                 "  --probe-haptics 只查振动马达（aw86927-haptics）并振三下后退出\n"
                 "                  时长用 DUOPAD_HAPTIC_MS 调（默认 %dms，0 = 关闭）\n",
                 TOUCH_NAME, HAPTIC_KEY_MS);
}

// --probe-touch：按名字找触摸设备并打印 evdev 节点与 abs 范围。
// 找不到就把现有输入设备列出来，方便用 DUOPAD_TOUCH_NAME 指定正确的名字。
int probe_touch() {
    const char* env = std::getenv("DUOPAD_TOUCH_NAME");
    const std::string want = env ? env : TOUCH_NAME;
    const std::vector<input::TouchDeviceInfo> found = input::find_touch_devices(want);
    int unreadable = 0;
    for (const input::TouchDeviceInfo& info : found) {
        if (!info.readable) ++unreadable;
    }
    if (found.empty()) {
        std::printf("未找到 name=\"%s\"\n", want.c_str());
        std::printf("现有输入设备（用 DUOPAD_TOUCH_NAME=<name> 指定）：\n");
        for (const input::TouchDeviceInfo& info : input::scan_input_devices()) {
            std::printf("  %s name=\"%s\"\n", info.path.c_str(), info.name.c_str());
        }
        return 2;
    }
    for (const input::TouchDeviceInfo& info : found) {
        if (!info.readable) {
            std::printf("path=%s name=\"%s\" 打不开（当前用户不在 input 组？）\n",
                        info.path.c_str(), info.name.c_str());
            continue;
        }
        std::printf("path=%s name=\"%s\" ABS_MT_POSITION_X=%d..%d ABS_MT_POSITION_Y=%d..%d "
                    "protocol=%s\n",
                    info.path.c_str(), info.name.c_str(), info.x_min, info.x_max, info.y_min,
                    info.y_max, info.protocol_b ? "B" : "unknown");
    }
    // 0 = 能找到且打得开，1 = 找到了但打不开（多半是没加进 input 组），2 = 没找到
    return unreadable == static_cast<int>(found.size()) ? 1 : 0;
}

// --probe-haptics：确认节点、FF_RUMBLE 能力和 effect 上传，然后真振三下
// （间隔 400ms，方便人确认到底是哪一下在响）。返回 0 = 硬件链路通了。
int probe_haptics() {
    input::Haptics haptic;
    if (!haptic.open()) {
        std::printf("没找到可用的振动设备（aw86927-haptics）\n");
        return 1;
    }
    std::printf("path=%s FF_RUMBLE=ok 振三下（各 %dms，间隔 400ms）\n", haptic.path().c_str(),
                HAPTIC_KEY_MS);
    for (int i = 0; i < 3; ++i) {
        haptic.play(now_ms(), HAPTIC_KEY_MS);
        const int64_t end = now_ms() + 400;
        while (now_ms() < end) {
            haptic.tick(now_ms());
            ::usleep(5000);
        }
    }
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
    std::string output_name = "DSI-2";
    bool list_outputs = false;
    bool probe = false;
    bool probe_haptic = false;
    bool toplevel = false;
    bool x11 = false;

    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--list-outputs") {
            list_outputs = true;
        } else if (arg == "--probe-touch") {
            probe = true;
        } else if (arg == "--probe-haptics") {
            probe_haptic = true;
        } else if (arg == "--toplevel") {
            toplevel = true;
        } else if (arg == "--x11") {
            x11 = true;
        } else if (arg == "--output" && i + 1 < argc) {
            output_name = argv[++i];
        } else if (arg.rfind("--output=", 0) == 0) {
            output_name = arg.substr(std::strlen("--output="));
        } else if (arg == "-h" || arg == "--help") {
            usage();
            return 0;
        } else {
            std::fprintf(stderr, "duopad: 不认识的参数 %s\n", arg.c_str());
            usage();
            return 2;
        }
    }

    if (probe) return probe_touch();  // 不需要 compositor
    if (probe_haptic) return probe_haptics();

    if (list_outputs) {
        Wayland wl;
        if (!wl.connect()) return 1;
        for (const auto& info : wl.outputs()) {
            std::printf("%s\n", info->name.empty() ? "(unnamed)" : info->name.c_str());
        }
        return 0;
    }

    App app;
    if (!app.init(output_name, WIDTH, HEIGHT, toplevel, x11)) return 1;
    app.run();
    app.finish();  // 还原背光，别让下屏卡在暗屏值
    return 0;
}
