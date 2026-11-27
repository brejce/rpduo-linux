// 振动反馈：下屏没有物理按压，按键按下时给一次短振动。
//
// 硬件是 aw86927 LRA 马达，驱动（rpduo-linux 内核 drivers/input/misc/aw86927.c）
// 用 input_ff_create_memless 包了一层：只报 FF_RUMBLE，play 回调只在 "振幅变化"
// 时才动芯片，而 memless 的 EV_FF value=0（停止）根本不会回调驱动 —— 所以没法
// 用常规的 "播一次 → 停一次" 收尾，得再播一个 0 振幅的 effect 把 level 拉回 0。
#pragma once

#include <cstdint>
#include <string>

namespace input {

class Haptics {
public:
    ~Haptics() { close(); }

    // 按设备名找 evdev 节点（默认 aw86927-haptics），没有 FF_RUMBLE 或打不开就返回
    // false —— 调用方当"这台机器没有振动"继续跑。
    bool open(const std::string& name = "aw86927-haptics");
    void close();
    bool ok() const { return fd_ >= 0; }
    const std::string& path() const { return path_; }

    // 开始一次振动，ms 毫秒后由 tick() 收掉。已经在振就只把结束时间往后推，不重启
    // （memless 对同振幅的重复 play 不会重来，硬重启反而会顿一下）。
    void play(int64_t now_ms, int ms);
    // 到点了就停；返回 true 表示这次调用真的发了停止。
    bool tick(int64_t now_ms);
    // 距离停止还有多久（-1 = 空闲），给主循环的 poll() 算超时。
    int next_timeout_ms(int64_t now_ms) const;

private:
    void stop();

    int fd_ = -1;
    std::string path_;
    int buzz_id_ = -1;  // 满振幅 effect
    int zero_id_ = -1;  // 0 振幅 effect，只用来让驱动看到 level 0 → 停机
    int64_t stop_at_ms_ = 0;
};

}  // namespace input
