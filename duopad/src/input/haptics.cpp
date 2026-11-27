#include "input/haptics.h"

#include <fcntl.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>

#include "input/touch_evdev.h"

namespace input {
namespace {

// 振幅 50%：驱动按 level * 0x80 / 0xffff 写进芯片（0xffff = 满，0x8000 ≈ 一半）。
// 满振幅偏吵，手感先减半；时长仍默认 45ms（安卓版就是固定 amplitude、只调 duration）。
constexpr uint16_t BUZZ_STRONG = 0x8000;

input_event make_event(uint16_t type, uint16_t code, int32_t value) {
    input_event ev{};
    ev.type = type;
    ev.code = code;
    ev.value = value;
    return ev;
}

bool write_events(int fd, const input_event* evs, int n) {
    for (int i = 0; i < n; ++i) {
        const ssize_t w = ::write(fd, &evs[i], sizeof evs[i]);
        if (w != static_cast<ssize_t>(sizeof evs[i])) return false;
    }
    return true;
}

bool test_bit(const unsigned long* bits, int bit) {
    const int per = static_cast<int>(8 * sizeof(unsigned long));
    return ((bits[bit / per] >> (bit % per)) & 1UL) != 0;
}

bool upload_rumble(int fd, uint16_t strong, uint16_t weak, int* id) {
    ff_effect effect{};
    effect.type = FF_RUMBLE;
    effect.id = -1;
    effect.direction = 0;
    effect.u.rumble.strong_magnitude = strong;
    effect.u.rumble.weak_magnitude = weak;
    effect.replay.length = 0;  // 0 = 不自动结束，收尾由 stop() 显式做
    effect.replay.delay = 0;
    if (::ioctl(fd, EVIOCSFF, &effect) < 0) return false;
    *id = effect.id;
    return true;
}

}  // namespace

bool Haptics::open(const std::string& name) {
    close();
    for (const TouchDeviceInfo& info : find_touch_devices(name)) {
        const int fd = ::open(info.path.c_str(), O_RDWR | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;

        unsigned long ffbit[4] = {};  // 256 bit，够放 FF_MAX(0x7f)
        if (::ioctl(fd, EVIOCGBIT(EV_FF, sizeof ffbit), ffbit) < 0 ||
            !test_bit(ffbit, FF_RUMBLE)) {
            std::fprintf(stderr, "duopad: %s 没有 FF_RUMBLE，振动不可用\n", info.path.c_str());
            ::close(fd);
            continue;
        }
        if (!upload_rumble(fd, BUZZ_STRONG, 0, &buzz_id_) ||
            !upload_rumble(fd, 0, 0, &zero_id_)) {
            std::fprintf(stderr, "duopad: %s 上传 FF effect 失败（%s）\n", info.path.c_str(),
                         std::strerror(errno));
            ::close(fd);
            buzz_id_ = zero_id_ = -1;
            continue;
        }
        fd_ = fd;
        path_ = info.path;
        return true;
    }
    return false;
}

void Haptics::close() {
    if (fd_ < 0) return;
    stop();
    if (buzz_id_ >= 0) ::ioctl(fd_, EVIOCRMFF, buzz_id_);
    if (zero_id_ >= 0) ::ioctl(fd_, EVIOCRMFF, zero_id_);
    ::close(fd_);
    fd_ = -1;
    path_.clear();
    buzz_id_ = zero_id_ = -1;
    stop_at_ms_ = 0;
}

void Haptics::play(int64_t now_ms, int ms) {
    if (fd_ < 0 || ms <= 0) return;
    if (stop_at_ms_ == 0) {  // 空闲才起振；正在振只延长时间
        const input_event evs[] = {make_event(EV_FF, static_cast<uint16_t>(buzz_id_), 1),
                                   make_event(EV_SYN, SYN_REPORT, 0)};
        write_events(fd_, evs, 2);
    }
    stop_at_ms_ = now_ms + ms;
}

bool Haptics::tick(int64_t now_ms) {
    if (stop_at_ms_ == 0 || now_ms < stop_at_ms_) return false;
    stop();
    return true;
}

int Haptics::next_timeout_ms(int64_t now_ms) const {
    if (stop_at_ms_ == 0) return -1;
    const int64_t left = stop_at_ms_ - now_ms;
    return left <= 0 ? 0 : static_cast<int>(left);
}

void Haptics::stop() {
    stop_at_ms_ = 0;
    if (fd_ < 0) return;
    // 顺序有意义（见头文件注释）：先 abort 正在播的 buzz —— memless 里这只是清它
    // 自己的状态、不会回调驱动 —— 再播 0 振幅 effect，驱动这时才看到 level 0 →
    // 进 stop 分支停机。最后把 zero effect 也 abort，别让它一直挂着占 memless 定时器。
    const input_event evs[] = {
            make_event(EV_FF, static_cast<uint16_t>(buzz_id_), 0),
            make_event(EV_FF, static_cast<uint16_t>(zero_id_), 1),
            make_event(EV_FF, static_cast<uint16_t>(zero_id_), 0),
            make_event(EV_SYN, SYN_REPORT, 0),
    };
    write_events(fd_, evs, 4);
}

}  // namespace input
