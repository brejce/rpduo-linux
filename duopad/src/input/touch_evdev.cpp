#include "input/touch_evdev.h"

#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstring>

namespace input {
namespace {

constexpr const char* INPUT_CLASS = "/sys/class/input";
constexpr const char* INPUT_DEV = "/dev/input";

// /sys/class/input/eventN/device/name 里的一行设备名（去掉行尾换行）
bool read_name(const std::string& event, std::string* out) {
    const std::string path = std::string(INPUT_CLASS) + "/" + event + "/device/name";
    FILE* f = std::fopen(path.c_str(), "re");
    if (f == nullptr) return false;
    char buf[256] = {0};
    const size_t n = std::fread(buf, 1, sizeof buf - 1, f);
    std::fclose(f);
    if (n == 0) return false;
    std::string name(buf, n);
    while (!name.empty() && (name.back() == '\n' || name.back() == '\r')) name.pop_back();
    *out = name;
    return true;
}

void read_abs(int fd, int code, int* min, int* max) {
    input_absinfo info;
    std::memset(&info, 0, sizeof info);
    if (::ioctl(fd, EVIOCGABS(code), &info) == 0) {
        *min = info.minimum;
        *max = info.maximum;
    }
}

}  // namespace

std::vector<TouchDeviceInfo> scan_input_devices() {
    std::vector<TouchDeviceInfo> out;
    DIR* dir = ::opendir(INPUT_CLASS);
    if (dir == nullptr) return out;
    while (dirent* entry = ::readdir(dir)) {
        const std::string event = entry->d_name;
        if (event.rfind("event", 0) != 0) continue;
        TouchDeviceInfo info;
        if (!read_name(event, &info.name)) continue;
        info.path = std::string(INPUT_DEV) + "/" + event;

        const int fd = ::open(info.path.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) {  // 没权限也照样列出来：至少能看名字
            out.push_back(info);
            continue;
        }
        info.readable = true;
        read_abs(fd, ABS_MT_POSITION_X, &info.x_min, &info.x_max);
        read_abs(fd, ABS_MT_POSITION_Y, &info.y_min, &info.y_max);
        if (info.x_max == 0 && info.y_max == 0) {  // 没有 MT 范围就退回单点 ABS
            read_abs(fd, ABS_X, &info.x_min, &info.x_max);
            read_abs(fd, ABS_Y, &info.y_min, &info.y_max);
        }
        int slot_min = 0, slot_max = 0;
        read_abs(fd, ABS_MT_SLOT, &slot_min, &slot_max);
        info.protocol_b = slot_max > 0;
        ::close(fd);
        out.push_back(info);
    }
    ::closedir(dir);
    return out;
}

std::vector<TouchDeviceInfo> find_touch_devices(const std::string& name) {
    std::vector<TouchDeviceInfo> out;
    for (const TouchDeviceInfo& info : scan_input_devices()) {
        if (info.name == name) out.push_back(info);
    }
    return out;
}

bool TouchEvdev::open(const std::string& name) {
    close();
    const std::vector<TouchDeviceInfo> found = find_touch_devices(name);
    if (found.empty()) {
        std::fprintf(stderr, "duopad: 没找到名叫 \"%s\" 的触摸设备（DUOPAD_TOUCH_NAME 可改）\n",
                     name.c_str());
        return false;
    }
    const TouchDeviceInfo& info = found.front();
    const int fd = ::open(info.path.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        std::fprintf(stderr, "duopad: 打不开 %s: %s\n", info.path.c_str(), std::strerror(errno));
        return false;
    }
    // 独占：compositor 再也收不到这块屏的触摸，也就不会把它当上屏的点击
    if (::ioctl(fd, EVIOCGRAB, 1) != 0) {
        std::fprintf(stderr, "duopad: EVIOCGRAB %s 失败: %s\n", info.path.c_str(),
                     std::strerror(errno));
        ::close(fd);
        return false;
    }

    x_min_ = info.x_min;
    x_max_ = info.x_max;
    y_min_ = info.y_min;
    y_max_ = info.y_max;
    if (x_max_ <= x_min_ || y_max_ <= y_min_) {
        std::fprintf(stderr, "duopad: %s 读不到 ABS_MT_POSITION_X/Y 范围（权限？）\n",
                     info.path.c_str());
        ::ioctl(fd, EVIOCGRAB, 0);
        ::close(fd);
        return false;
    }

    int slot_min = 0, slot_max = 0;
    read_abs(fd, ABS_MT_SLOT, &slot_min, &slot_max);
    slots_.assign(slot_max > 0 ? static_cast<size_t>(slot_max) + 1 : 10, Slot{});
    current_slot_ = 0;
    fd_ = fd;
    path_ = info.path;
    return true;
}

bool TouchEvdev::adopt_fd(int fd, int x_min, int x_max, int y_min, int y_max) {
    close();
    if (fd < 0 || x_max <= x_min || y_max <= y_min) return false;
    fd_ = fd;
    x_min_ = x_min;
    x_max_ = x_max;
    y_min_ = y_min;
    y_max_ = y_max;
    slots_.assign(10, Slot{});
    current_slot_ = 0;
    return true;
}

void TouchEvdev::close() {
    if (fd_ < 0) return;
    ::ioctl(fd_, EVIOCGRAB, 0);
    ::close(fd_);
    fd_ = -1;
    slots_.clear();
}

void TouchEvdev::set_surface_size(int width, int height) {
    width_ = width;
    height_ = height;
}

// 原始坐标 → surface 像素。用 (size-1) 做满量程：absinfo 的 max 那一端正好落在最后一列/行
float TouchEvdev::to_px_x(int raw) const {
    if (x_max_ <= x_min_ || width_ <= 0) return 0.0f;
    const float t = static_cast<float>(raw - x_min_) / static_cast<float>(x_max_ - x_min_);
    return t * static_cast<float>(width_ - 1);
}

float TouchEvdev::to_px_y(int raw) const {
    if (y_max_ <= y_min_ || height_ <= 0) return 0.0f;
    const float t = static_cast<float>(raw - y_min_) / static_cast<float>(y_max_ - y_min_);
    return t * static_cast<float>(height_ - 1);
}

void TouchEvdev::release_all() {
    for (Slot& s : slots_) {
        if (s.id >= 0 && on_up) on_up(s.id);
        s = Slot{};
    }
    current_slot_ = 0;
}

// 一帧（SYN_REPORT）结束：先发抬起、再发按下、最后发移动，
// 这样多指之间不会瞬时多出一根手指干扰手势判定。
void TouchEvdev::handle_frame() {
    for (Slot& s : slots_) {
        if (!s.pending_up) continue;
        s.pending_up = false;
        const int id = s.id;
        s.id = -1;
        s.moved = false;
        if (id >= 0 && on_up) on_up(id);
    }
    for (Slot& s : slots_) {
        if (!s.pending_down) continue;
        s.pending_down = false;
        s.moved = false;
        if (s.id >= 0 && on_down) on_down(s.id, to_px_x(s.raw_x), to_px_y(s.raw_y));
    }
    for (Slot& s : slots_) {
        if (s.id < 0 || !s.moved) continue;
        s.moved = false;
        if (on_move) on_move(s.id, to_px_x(s.raw_x), to_px_y(s.raw_y));
    }
}

void TouchEvdev::drain() {
    if (fd_ < 0) return;
    input_event ev;
    while (true) {
        const ssize_t n = ::read(fd_, &ev, sizeof ev);
        if (n == static_cast<ssize_t>(sizeof ev)) {
            if (ev.type == EV_SYN) {
                if (ev.code == SYN_REPORT) {
                    handle_frame();
                } else if (ev.code == SYN_DROPPED) {
                    // 内核丢事件了：手上的触点状态全部作废，当成一次 cancel 重来
                    release_all();
                    if (on_cancel) on_cancel();
                }
                continue;
            }
            if (ev.type == EV_ABS) {
                switch (ev.code) {
                    case ABS_MT_SLOT:
                        if (ev.value >= 0 && ev.value < static_cast<int>(slots_.size())) {
                            current_slot_ = ev.value;
                        }
                        break;
                    case ABS_MT_TRACKING_ID:
                        if (current_slot_ >= static_cast<int>(slots_.size())) break;
                        if (ev.value < 0) {
                            slots_[current_slot_].pending_up = true;
                        } else {
                            slots_[current_slot_].id = ev.value;
                            slots_[current_slot_].pending_down = true;
                        }
                        break;
                    case ABS_MT_POSITION_X:
                        if (current_slot_ < static_cast<int>(slots_.size())) {
                            slots_[current_slot_].raw_x = ev.value;
                            slots_[current_slot_].moved = true;
                        }
                        break;
                    case ABS_MT_POSITION_Y:
                        if (current_slot_ < static_cast<int>(slots_.size())) {
                            slots_[current_slot_].raw_y = ev.value;
                            slots_[current_slot_].moved = true;
                        }
                        break;
                    default:
                        break;
                }
                continue;
            }
            // BTN_TOUCH 抬起 = 手上什么都没有了；tracking id 为主，这只是兜底
            if (ev.type == EV_KEY && ev.code == BTN_TOUCH && ev.value == 0) {
                for (Slot& s : slots_) {
                    if (s.id >= 0 && !s.pending_up) s.pending_up = true;
                }
            }
            continue;
        }
        if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;  // 读空了
        // 0 或真错误：设备没了
        std::fprintf(stderr, "duopad: 触摸设备 %s 读取结束，停止使用（键盘/触摸板手势失效）\n",
                     path_.c_str());
        close();
        if (on_cancel) on_cancel();
        return;
    }
}

}  // namespace input
