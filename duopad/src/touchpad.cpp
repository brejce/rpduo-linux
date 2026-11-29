#include "touchpad.h"

#include <linux/input-event-codes.h>

#include <cmath>
#include <ctime>

namespace {

// ---- 手势参数，与 splitkey TouchpadView 一致 ----
// 双击窗口、滚轮一格像素、加速上限等可调参数在 Touchpad 成员里（settings.h 的 Params）
constexpr float TAP_MOVE_PX = 14.0f;      // 超过这个位移才算「移动」，否则算点按
constexpr float AXIS_LOCK_PX = 10.0f;     // 双指落下后移动多少像素才锁定方向
constexpr float INERTIA_DECAY = 0.93f;    // 惯性衰减系数（每帧）
constexpr float INERTIA_MIN = 0.04f;      // 起惯性所需的最小速度 px/ms
constexpr int64_t FRAME_MS = 16;
constexpr float SWIPE_MIN_PX = 90.0f;     // 三指滑动触发的最小位移

int64_t now_ms() {
    timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

}  // namespace

bool Touchpad::accepts(float x, float y) const {
    (void)y;
    if (layout_->pad_expanded()) return true;
    const Rect& pad = layout_->pad();
    if (x >= pad.x && x < pad.x + pad.w) return true;
    // 滚轮条只看 x（TouchpadView 的 wheelZone 也不看 y）；板与滚轮之间的缝不归任何人
    const Rect& wheel = layout_->wheel();
    return x >= wheel.x && x < wheel.x + wheel.w;
}

Touchpad::Point* Touchpad::find(int id) {
    for (Point& p : pts_) {
        if (p.id == id) return &p;
    }
    return nullptr;
}

float Touchpad::avg_x() const {
    float sum = 0;
    for (const Point& p : pts_) sum += p.x;
    return pts_.empty() ? 0.0f : sum / static_cast<float>(pts_.size());
}

float Touchpad::avg_y() const {
    float sum = 0;
    for (const Point& p : pts_) sum += p.y;
    return pts_.empty() ? 0.0f : sum / static_cast<float>(pts_.size());
}

void Touchpad::down(int id, float x, float y) {
    if (pts_.empty()) {
        down_x_ = last_x_ = x;
        down_y_ = last_y_ = y;
        moved_ = false;
        scrolling_ = false;
        had_multi_ = false;
        did_scroll_ = false;
        suppress_pointer_ = false;
        axis_lock_ = 0;
        scroll_accum_ = 0;
        scroll_vel_ = 0;
        move_acc_x_ = 0;
        move_acc_y_ = 0;
        stop_inertia();  // 一碰就停惯性，和笔记本一致
        in_wheel_ = layout_->in_wheel(x, y);
        if (!in_wheel_) second_tap_ = (now_ms() - last_tap_up_ms_) < tap_ms_;
        pts_.push_back(Point{id, x, y});
        return;
    }
    pts_.push_back(Point{id, x, y});
    pointer_down();
}

void Touchpad::pointer_down() {
    if (pts_.size() == 2) {
        had_multi_ = true;
        suppress_pointer_ = true;  // 别让多指手势污染双击拖动判定
        last_tap_up_ms_ = 0;
        two_down_ = true;
        scrolling_ = true;
        axis_lock_ = 0;
        two_down_x_ = last_x_ = avg_x();
        two_down_y_ = last_y_ = avg_y();
        scroll_accum_ = 0;
        scroll_vel_ = 0;
        stop_inertia();
    } else if (pts_.size() >= 3) {
        had_multi_ = true;
        suppress_pointer_ = true;
        last_tap_up_ms_ = 0;
        three_down_ = true;
        three_down_x_ = three_last_x_ = avg_x();
        three_down_y_ = three_last_y_ = avg_y();
        scrolling_ = false;
    }
}

void Touchpad::move(int id, float x, float y) {
    Point* p = find(id);
    if (p == nullptr) return;
    p->x = x;
    p->y = y;

    if (in_wheel_) {
        const float dy = y - last_y_;
        last_y_ = y;
        emit_scroll_v(dy / wheel_px_, true);
        return;
    }

    if (three_down_) {
        // 只在三根都还在时更新重心：抬起一根后算出的重心已被拉偏，不能当三指位置
        if (pts_.size() >= 3) {
            three_last_x_ = avg_x();
            three_last_y_ = avg_y();
        }
        return;  // 三指只记录，不移动/不滚动
    }

    if (two_down_ || scrolling_) {
        const float ax = avg_x();
        const float ay = avg_y();
        const float dx = ax - last_x_;
        const float dy = ay - last_y_;
        last_x_ = ax;
        last_y_ = ay;

        // 方向锁定：先看哪个轴先超过阈值，锁死后另一个轴不再响应
        if (axis_lock_ == 0) {
            const float tx = ax - two_down_x_;
            const float ty = ay - two_down_y_;
            if (std::fabs(tx) > AXIS_LOCK_PX || std::fabs(ty) > AXIS_LOCK_PX) {
                axis_lock_ = std::fabs(ty) >= std::fabs(tx) ? 1 : 2;
            }
        }
        if (axis_lock_ == 1) emit_scroll_v(dy / wheel_px_, true);
        else if (axis_lock_ == 2) emit_scroll_h(dx / wheel_px_, true);
        return;
    }

    // 多指结束后剩下的手指：不动指针，也不动 last_x_/last_y_
    if (suppress_pointer_) return;

    const float dx = x - last_x_;
    const float dy = y - last_y_;
    last_x_ = x;
    last_y_ = y;

    if (!moved_ && (std::fabs(x - down_x_) > TAP_MOVE_PX || std::fabs(y - down_y_) > TAP_MOVE_PX)) {
        moved_ = true;
        if (second_tap_ && !dragging_) {  // 双击的第二下开始移动 → 进入拖动
            second_tap_ = false;
            dragging_ = true;
            mouse_->press(BTN_LEFT);
            if (on_click) on_click();
        }
    }
    if (moved_) move_pointer(dx, dy);
}

void Touchpad::up(int id) {
    Point* p = find(id);
    if (p == nullptr) return;
    if (pts_.size() == 1) {  // 最后一根手指抬起
        pts_.clear();
        finish_gesture();
        return;
    }
    // 抬到只剩 1 根手指时，滚动结束，进入惯性
    if (pts_.size() - 1 <= 1) {
        if (scrolling_ && axis_lock_ != 0) start_inertia();
        two_down_ = false;
        scrolling_ = false;
        axis_lock_ = 0;
    }
    for (size_t i = 0; i < pts_.size(); ++i) {
        if (pts_[i].id == id) {
            pts_.erase(pts_.begin() + static_cast<long>(i));
            break;
        }
    }
}

void Touchpad::finish_gesture() {
    if (three_down_) {
        const float tdx = three_last_x_ - three_down_x_;
        const float tdy = three_last_y_ - three_down_y_;
        three_down_ = false;
        const float adx = std::fabs(tdx);
        const float ady = std::fabs(tdy);
        if (ady > SWIPE_MIN_PX && ady > adx * 1.4f) {
            // 上下滑 = Android 的任务视图 / 回桌面，Linux 没有对应动作，丢弃
        } else if (adx > SWIPE_MIN_PX && adx > ady * 1.4f) {
            // 左/右滑 = 上一个/下一个应用（和 KeyboardService 的映射一致）
            const uint8_t shift = tdx > 0 ? input::KMOD_SHIFT : 0;
            keyboard_->send_combo(EV_TAB, static_cast<uint8_t>(input::KMOD_ALT | shift));
        } else {
            mouse_->click(BTN_MIDDLE);  // 三指点按
            if (on_click) on_click();
        }
        reset();
        return;
    }

    // 双指点按（整段手势没滚动过）→ 右键
    if (had_multi_ && !did_scroll_) {
        if (!moved_) {
            mouse_->click(BTN_RIGHT);
            if (on_click) on_click();
        }
        reset();
        return;
    }

    // 滚动结束：进惯性，不发点击
    if (scrolling_ || two_down_ || did_scroll_) {
        if (axis_lock_ != 0 && did_scroll_) start_inertia();  // 必须在 reset 前，它要用 axis_lock
        reset();
        return;
    }

    if (dragging_) {  // 拖动中松开
        dragging_ = false;
        mouse_->release(BTN_LEFT);
        last_tap_up_ms_ = 0;
        reset();
        return;
    }

    // 没有移动 → 就是点击（不看时长：注入/慢速系统下抬起可能远晚于 240ms）
    const bool was_tap = !moved_;
    if (second_tap_) {  // 双击的第二下：不再拖就当第二次单击
        second_tap_ = false;
        last_tap_up_ms_ = 0;
        if (was_tap) {
            mouse_->click(BTN_LEFT);
            if (on_click) on_click();
        }
        reset();
        return;
    }
    if (was_tap) {
        mouse_->click(BTN_LEFT);
        if (on_click) on_click();
        last_tap_up_ms_ = now_ms();
    } else {
        last_tap_up_ms_ = 0;
    }
    reset();
}

void Touchpad::reset() {
    moved_ = false;
    in_wheel_ = false;
    two_down_ = false;
    scrolling_ = false;
    three_down_ = false;
    axis_lock_ = 0;
    did_scroll_ = false;
    had_multi_ = false;
    suppress_pointer_ = false;
    move_acc_x_ = 0;
    move_acc_y_ = 0;
}

void Touchpad::cancel() {
    if (dragging_) {
        dragging_ = false;
        mouse_->release(BTN_LEFT);
    }
    pts_.clear();
    stop_inertia();
    reset();
    second_tap_ = false;
}

void Touchpad::move_pointer(float dx, float dy) {
    if (mouse_ == nullptr) return;
    // 指针加速：整机系统上这活儿是 libinput 干的，uinput 注入没人管，这里补上。
    // gain = speed × min(accel_cap, 1 + 平滑速度(px/ms))；慢速就是纯 speed 倍，精细拖动不炸。
    const int64_t now = now_ms();
    const int64_t dt = last_move_ms_ == 0 ? FRAME_MS : now - last_move_ms_;
    last_move_ms_ = now;
    const float v = std::hypot(dx, dy) / static_cast<float>(dt > 0 ? dt : 1);
    vel_ema_ = 0.6f * v + 0.4f * vel_ema_;  // 平滑，单包抖动不破放大
    float gain = speed_ * (1.0f + vel_ema_);
    if (gain > speed_ * accel_cap_) gain = speed_ * accel_cap_;
    // uinput 只收整数位移：不到 1px 的攒着，否则慢速拖动会一格都不动
    move_acc_x_ += dx * gain;
    move_acc_y_ += dy * gain;
    const int ix = static_cast<int>(move_acc_x_);
    const int iy = static_cast<int>(move_acc_y_);
    if (ix == 0 && iy == 0) return;
    move_acc_x_ -= static_cast<float>(ix);
    move_acc_y_ -= static_cast<float>(iy);
    mouse_->move(ix, iy);
}

// 正 = 向上（手指下滑 = 内容跟手 = 滚轮向上）
void Touchpad::emit_scroll_v(float steps, bool track_vel) {
    did_scroll_ = true;
    if (track_vel) track_velocity(steps);
    scroll_accum_ += steps;
    const int whole = static_cast<int>(scroll_accum_);
    if (whole != 0) {
        scroll_accum_ -= static_cast<float>(whole);
        mouse_->scroll(whole);
    }
}

// 正 = 向右
void Touchpad::emit_scroll_h(float steps, bool track_vel) {
    did_scroll_ = true;
    if (track_vel) track_velocity(steps);
    scroll_accum_ += steps;
    const int whole = static_cast<int>(scroll_accum_);
    if (whole != 0) {
        scroll_accum_ -= static_cast<float>(whole);
        mouse_->scroll_h(whole);
    }
}

// 用相邻两次滚动的间隔估速度，供惯性用
void Touchpad::track_velocity(float steps) {
    const int64_t now = now_ms();
    const int64_t dt = now - last_scroll_ms_;
    last_scroll_ms_ = now;
    if (dt <= 0 || dt > 120) return;
    scroll_vel_ = steps * wheel_px_ / static_cast<float>(dt);  // px/ms
}

void Touchpad::start_inertia() {
    if (!inertia_on_) return;  // 设置页可关
    if (std::fabs(scroll_vel_) < INERTIA_MIN) return;
    inertia_axis_ = axis_lock_;
    inertia_vel_ = scroll_vel_ / wheel_px_;  // 格/ms
    inertia_next_ms_ = now_ms() + FRAME_MS;
}

void Touchpad::stop_inertia() {
    inertia_vel_ = 0;
    inertia_next_ms_ = 0;
    scroll_vel_ = 0;
}

int Touchpad::next_timeout_ms() const {
    if (inertia_vel_ == 0) return -1;  // -1 = 一直等事件
    const int64_t delay = inertia_next_ms_ - now_ms();
    return static_cast<int>(delay < 0 ? 0 : delay);
}

void Touchpad::tick() {
    if (inertia_vel_ == 0 || now_ms() < inertia_next_ms_) return;
    if (std::fabs(inertia_vel_) < 0.0008f) {
        stop_inertia();
        return;
    }
    const float steps = inertia_vel_ * static_cast<float>(FRAME_MS);
    scroll_accum_ += steps;
    const int whole = static_cast<int>(scroll_accum_);
    if (whole != 0) {
        scroll_accum_ -= static_cast<float>(whole);
        if (inertia_axis_ == 2) mouse_->scroll_h(whole);
        else mouse_->scroll(whole);
    }
    inertia_vel_ *= INERTIA_DECAY;
    inertia_next_ms_ = now_ms() + FRAME_MS;
}
