// X11（XWayland）显示后端：gamescope 3.17.0-ogc1 不重画 shm wayland 客户端的
// 后续帧，但对 XWayland 窗口正常重绘（Steam 走的就是这条路）。duopad 的触摸
// 自己读 evdev，跟显示后端无关，所以只需要把"画布 → 屏幕"这一段换成 X11。
#pragma once

#include <cstdint>
#include <functional>

// X.h 会 #define None/Status，把后面 layout.h 等头的枚举器炸掉；先去宏。
// duopad 不用任何 X 资源常量，去掊无副作用。
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#ifdef None
#undef None
#endif
#ifdef Status
#undef Status
#endif
#include <sys/poll.h>

#include "render.h"

class X11Backend {
public:
    ~X11Backend();

    // 连接 :<display>；成功后 fd() 可用于 poll。
    bool connect(const char* display);
    void close();

    // 创建全屏窗口并显示键盘首帧。resize 回调在 ConfigureNotify 时触发。
    bool create_window(int width, int height);
    Canvas* begin_frame();
    void present();

    int fd() const { return dpy_ ? ConnectionNumber(dpy_) : -1; }
    bool ok() const { return dpy_ != nullptr; }

    // 处理积压的 X 事件（poll 返回可读后调用）。返回 false = 显示连接坏了。
    bool dispatch();

    // Expose/首次 map 时需要重画。App 挂接。
    std::function<void()> on_expose;

    bool running = true;

private:
    void destroy_window();

    Display* dpy_ = nullptr;
    Window win_ = 0;
    XImage* image_ = nullptr;
    GC gc_ = 0;
    int screen_ = 0;
    int width_ = 0;
    int height_ = 0;
    bool mapped_ = false;
};
