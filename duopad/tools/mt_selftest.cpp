// 多点触控协议 B 解析自检：用 pipe 喂合成事件，核对 down/move/up 与坐标归一化。
// 不需要硬件、不需要 compositor：
//   clang++ -std=c++17 -O2 -Isrc tools/mt_selftest.cpp src/input/touch_evdev.cpp -o /tmp/mt
//   /tmp/mt
#include <fcntl.h>
#include <linux/input.h>
#include <unistd.h>

#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "input/touch_evdev.h"

namespace {

input_event ev_abs(int code, int value) {
    input_event ev;
    std::memset(&ev, 0, sizeof ev);
    ev.type = EV_ABS;
    ev.code = static_cast<uint16_t>(code);
    ev.value = value;
    return ev;
}

input_event ev_syn() {
    input_event ev;
    std::memset(&ev, 0, sizeof ev);
    ev.type = EV_SYN;
    ev.code = SYN_REPORT;
    return ev;
}

}  // namespace

int main() {
    int fds[2];
    assert(::pipe(fds) == 0);
    ::fcntl(fds[0], F_SETFL, ::fcntl(fds[0], F_GETFL) | O_NONBLOCK);

    input::TouchEvdev touch;
    // 设备上是 0..1279 / 0..959，surface 也是 1280x960 → 坐标应原样对应
    assert(touch.adopt_fd(fds[0], 0, 1279, 0, 959));
    touch.set_surface_size(1280, 960);

    std::vector<std::string> log;
    touch.on_down = [&log](int id, float x, float y) {
        char buf[64];
        std::snprintf(buf, sizeof buf, "down %d %.0f %.0f", id, x, y);
        log.push_back(buf);
    };
    touch.on_move = [&log](int id, float x, float y) {
        char buf[64];
        std::snprintf(buf, sizeof buf, "move %d %.0f %.0f", id, x, y);
        log.push_back(buf);
    };
    touch.on_up = [&log](int id) { log.push_back("up " + std::to_string(id)); };
    touch.on_cancel = [&log] { log.push_back("cancel"); };

    std::vector<input_event> script = {
        // 第 1 根手指落下（slot 0）
        ev_abs(ABS_MT_SLOT, 0), ev_abs(ABS_MT_TRACKING_ID, 100),
        ev_abs(ABS_MT_POSITION_X, 100), ev_abs(ABS_MT_POSITION_Y, 200), ev_syn(),
        // 第 2 根手指落下（slot 1）
        ev_abs(ABS_MT_SLOT, 1), ev_abs(ABS_MT_TRACKING_ID, 101),
        ev_abs(ABS_MT_POSITION_X, 500), ev_abs(ABS_MT_POSITION_Y, 600), ev_syn(),
        // 第 1 根手指移动（只有位置，没有 tracking id）
        ev_abs(ABS_MT_SLOT, 0), ev_abs(ABS_MT_POSITION_X, 1279),
        ev_abs(ABS_MT_POSITION_Y, 959), ev_syn(),
        // 第 1 根手指抬起
        ev_abs(ABS_MT_SLOT, 0), ev_abs(ABS_MT_TRACKING_ID, -1), ev_syn(),
        // 第 2 根手指抬起
        ev_abs(ABS_MT_SLOT, 1), ev_abs(ABS_MT_TRACKING_ID, -1), ev_syn(),
    };
    const ssize_t wrote = ::write(fds[1], script.data(), script.size() * sizeof(input_event));
    assert(wrote == static_cast<ssize_t>(script.size() * sizeof(input_event)));

    touch.drain();

    const std::vector<std::string> want = {
            "down 100 100 200", "down 101 500 600", "move 100 1279 959", "up 100", "up 101",
    };
    for (size_t i = 0; i < want.size() && i < log.size(); ++i) {
        std::printf("%-18s (want %s)%s\n", log[i].c_str(), want[i].c_str(),
                    log[i] == want[i] ? "" : "  ← 不符");
    }
    assert(log == want);  // 顺序固定：一帧内先抬起、再按下、最后移动

    assert(touch.ok());
    touch.close();
    ::close(fds[1]);

    // 第二趟：设备 abs 范围与 surface 尺寸不同时，坐标要按 absinfo 线性缩放
    int fds2[2];
    assert(::pipe(fds2) == 0);
    ::fcntl(fds2[0], F_SETFL, ::fcntl(fds2[0], F_GETFL) | O_NONBLOCK);
    input::TouchEvdev scaled;
    assert(scaled.adopt_fd(fds2[0], 0, 4095, 0, 4095));
    scaled.set_surface_size(1280, 960);
    std::vector<std::string> scaled_log;
    scaled.on_down = [&scaled_log](int id, float x, float y) {
        char buf[64];
        std::snprintf(buf, sizeof buf, "down %d %.0f %.0f", id, x, y);
        scaled_log.push_back(buf);
    };
    std::vector<input_event> script2 = {
        ev_abs(ABS_MT_SLOT, 0), ev_abs(ABS_MT_TRACKING_ID, 7),
        ev_abs(ABS_MT_POSITION_X, 4095), ev_abs(ABS_MT_POSITION_Y, 4095), ev_syn(),
        ev_abs(ABS_MT_TRACKING_ID, -1), ev_syn(),
    };
    assert(::write(fds2[1], script2.data(), script2.size() * sizeof(input_event)) ==
           static_cast<ssize_t>(script2.size() * sizeof(input_event)));
    scaled.drain();
    assert(scaled_log.size() == 1);
    std::printf("%s (want down 7 1279 959)\n", scaled_log[0].c_str());
    assert(scaled_log[0] == "down 7 1279 959");  // 满量程落在最后一列/行
    scaled.close();
    ::close(fds2[1]);

    std::printf("mt_selftest ok\n");
    return 0;
}
