// 下屏触摸屏：自己开 evdev 节点 + EVIOCGRAB 独占，自己解析多点触控协议 B。
//
// 为什么不走 compositor 的 wl_touch：niri 把所有触摸设备统一映射到第一个输出
// （上游限制，PR #1856 未合入），下屏的触摸被当成对上屏的点击，duopad 的
// layer surface 根本收不到；EVIOCGRAB 独占还顺带消掉了"点下屏却点到上屏"的鬼点击。
#pragma once

#include <functional>
#include <string>
#include <vector>

namespace input {

// 一个 evdev 节点 + 它的 ABS 范围（探测用）
struct TouchDeviceInfo {
    std::string path;
    std::string name;
    int x_min = 0, x_max = 0;  // ABS_MT_POSITION_X/Y 的 absinfo（没有 MT 时退回 ABS_X/Y）
    int y_min = 0, y_max = 0;
    bool protocol_b = false;   // 有 ABS_MT_SLOT = 协议 B
    bool readable = false;     // 节点打的开（/dev/input/event* 通常是 root:input 0660）
};

// 扫 /sys/class/input/event*/device/name，列出所有输入设备
std::vector<TouchDeviceInfo> scan_input_devices();
// 同上但只留名字完全相同的（通常正好 1 个）
std::vector<TouchDeviceInfo> find_touch_devices(const std::string& name);

class TouchEvdev {
public:
    ~TouchEvdev() { close(); }

    // 打开并 EVIOCGRAB 独占。找不到设备 / 没权限 / grab 失败都返回 false，
    // 调用方这时退回 compositor 的 wl_touch 路径。
    bool open(const std::string& name);
    void close();
    bool ok() const { return fd_ >= 0; }
    int fd() const { return fd_; }
    const std::string& path() const { return path_; }

    // 自检用：不经 sysfs/ioctl，直接用调用方给的 fd + 坐标范围（tools/mt_selftest.cpp 拿 pipe 喂事件）
    bool adopt_fd(int fd, int x_min, int x_max, int y_min, int y_max);

    // 归一化目标：evdev 的原始坐标按 absinfo 线性映射到这个尺寸（= surface 像素）
    void set_surface_size(int width, int height);

    // 非阻塞读一批事件，按 SYN_REPORT 成帧派发回调
    void drain();

    // 和 wl_touch 的四个回调一一对应（id 用 evdev 的 tracking id）
    std::function<void(int id, float x, float y)> on_down;
    std::function<void(int id, float x, float y)> on_move;
    std::function<void(int id)> on_up;
    std::function<void()> on_cancel;

private:
    struct Slot {
        int id = -1;  // -1 = 这个 slot 现在没有手指
        int raw_x = 0, raw_y = 0;
        bool moved = false;
        bool pending_down = false;
        bool pending_up = false;
    };

    void handle_frame();
    void release_all();
    float to_px_x(int raw) const;
    float to_px_y(int raw) const;

    int fd_ = -1;
    std::string path_;
    int x_min_ = 0, x_max_ = 0;
    int y_min_ = 0, y_max_ = 0;
    int width_ = 0, height_ = 0;
    int current_slot_ = 0;
    std::vector<Slot> slots_;
};

}  // namespace input
