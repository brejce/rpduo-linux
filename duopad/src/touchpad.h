// 触摸板手势：语义照 splitkey TouchpadView ——
//   1 指滑动=移动指针，1 指点按=左键，双击不松=拖动
//   2 指滑动=滚动（方向锁定 + 惯性），2 指点按=右键
//   3 指滑动左/右=Alt+Tab / Alt+Shift+Tab，3 指点按=中键
//   右侧滚轮条=垂直滚动（辅助）
// 多指手势结束后留在板上的手指不再移动指针，直到全部抬起（否则抬指瞬间指针会跳）。
#pragma once

#include <cstdint>
#include <functional>
#include <vector>

#include "input/uinput_mouse.h"
#include "keys.h"
#include "layout.h"

class Touchpad {
public:
    void attach(const Layout* layout, input::UinputMouse* mouse, Keyboard* keyboard) {
        layout_ = layout;
        mouse_ = mouse;
        keyboard_ = keyboard;
    }

    // 这次触摸归触摸板还是键盘（左竖列之外的部分都归触摸板）
    bool accepts(float x, float y) const;

    // 每发一次点击（左/右/中键）回调一次，用来做振动反馈（照 splitkey TouchpadView.haptic）
    std::function<void()> on_click;

    // 设置页可调的参数（settings.h 的 Params 里同步过来的副本）
    void set_params(float speed, float accel_cap, float wheel_px, int tap_ms, bool inertia) {
        speed_ = speed;
        accel_cap_ = accel_cap;
        wheel_px_ = wheel_px;
        tap_ms_ = tap_ms;
        inertia_on_ = inertia;
    }

    void down(int id, float x, float y);
    void move(int id, float x, float y);
    void up(int id);
    void cancel();

    // 惯性滚动要自己的帧定时器
    int next_timeout_ms() const;
    void tick();

private:
    struct Point {
        int id;
        float x, y;
    };

    void pointer_down();
    void pointer_up();
    void finish_gesture();
    void reset();
    void move_pointer(float dx, float dy);
    void emit_scroll_v(float steps, bool track_vel);
    void emit_scroll_h(float steps, bool track_vel);
    void track_velocity(float steps);
    void start_inertia();
    void stop_inertia();
    float avg_x() const;
    float avg_y() const;
    Point* find(int id);

    const Layout* layout_ = nullptr;
    input::UinputMouse* mouse_ = nullptr;
    Keyboard* keyboard_ = nullptr;

    // 可调参数（默认值同 Params）
    float speed_ = 1.0f;      // 基础速度倍率
    float accel_cap_ = 4.0f;   // 加速上限：gain = speed * min(accel_cap, 1 + v)
    float wheel_px_ = 40.0f;  // 滚轮一格像素
    int tap_ms_ = 320;        // 双击窗口
    bool inertia_on_ = true;  // 滚动惯性开关

    std::vector<Point> pts_;

    // 单指
    float last_x_ = 0, last_y_ = 0;  // 上一次指针位置（单指=手指，双指=重心）
    float down_x_ = 0, down_y_ = 0;
    float move_acc_x_ = 0, move_acc_y_ = 0;  // 小于 1px 的位移攒着，别丢
    int64_t last_move_ms_ = 0;               // 指针加速用：上一帧时间
    float vel_ema_ = 0;                       // 指针加速用：平滑后速度 px/ms
    bool moved_ = false;

    // 双击拖动
    int64_t last_tap_up_ms_ = 0;
    bool second_tap_ = false;
    bool dragging_ = false;

    // 双指滚动
    bool two_down_ = false;
    bool had_multi_ = false;
    bool suppress_pointer_ = false;
    bool did_scroll_ = false;
    bool scrolling_ = false;
    int axis_lock_ = 0;  // 0=未锁定 1=垂直 2=水平
    float two_down_x_ = 0, two_down_y_ = 0;
    float scroll_accum_ = 0;
    int64_t last_scroll_ms_ = 0;
    float scroll_vel_ = 0;  // px/ms

    // 三指
    bool three_down_ = false;
    float three_down_x_ = 0, three_down_y_ = 0;
    float three_last_x_ = 0, three_last_y_ = 0;

    // 滚轮条
    bool in_wheel_ = false;

    // 惯性
    int inertia_axis_ = 0;
    float inertia_vel_ = 0;  // 格/ms
    int64_t inertia_next_ms_ = 0;
};
