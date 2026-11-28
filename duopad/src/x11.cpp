#include "x11.h"

#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

X11Backend::~X11Backend() { close(); }

bool X11Backend::connect(const char* display) {
    dpy_ = XOpenDisplay(display);
    if (!dpy_) {
        std::fprintf(stderr, "duopad: 连不上 X server（DISPLAY=%s）\n",
                     display ? display : std::getenv("DISPLAY") ? std::getenv("DISPLAY") : "(未设置)");
        return false;
    }
    screen_ = DefaultScreen(dpy_);
    return true;
}

void X11Backend::close() {
    destroy_window();
    if (dpy_) XCloseDisplay(dpy_);
    dpy_ = nullptr;
}

bool X11Backend::create_window(int width, int height) {
    if (!dpy_) return false;
    width_ = width;
    height_ = height;

    XSetWindowAttributes attrs{};
    attrs.event_mask = StructureNotifyMask | ExposureMask;
    attrs.background_pixel = BlackPixel(dpy_, screen_);
    attrs.override_redirect = False;  // 要 WM（gamescope）接管做全屏

    win_ = XCreateWindow(dpy_, RootWindow(dpy_, screen_), 0, 0, width, height, 0,
                         CopyFromParent, InputOutput, CopyFromParent,
                         CWBackPixel | CWEventMask | CWOverrideRedirect, &attrs);
    if (!win_) return false;

    //gamescope 按这个 hint 把窗口铺满它的嵌套屏幕（--force-windows-fullscreen）
    XSizeHints hints{};
    hints.flags = PPosition | PSize;
    hints.x = 0;
    hints.y = 0;
    hints.width = width;
    hints.height = height;
    XSetWMNormalHints(dpy_, win_, &hints);

    XClassHint class_hint{};
    class_hint.res_name = const_cast<char*>("duopad");
    class_hint.res_class = const_cast<char*>("duopad");
    XSetClassHint(dpy_, win_, &class_hint);

    XStoreName(dpy_, win_, "duopad");

    gc_ = XCreateGC(dpy_, win_, 0, nullptr);
    XMapWindow(dpy_, win_);
    XFlush(dpy_);
    return true;
}

void X11Backend::destroy_window() {
    if (image_) {
        XDestroyImage(image_);  // 会 free 掉它自己申请的 data
        image_ = nullptr;
    }
    if (dpy_ && gc_) {
        XFreeGC(dpy_, gc_);
        gc_ = 0;
    }
    if (dpy_ && win_) {
        XUnmapWindow(dpy_, win_);
        XDestroyWindow(dpy_, win_);
        win_ = 0;
    }
    mapped_ = false;
}

Canvas* X11Backend::begin_frame() {
    if (!dpy_ || !win_) return nullptr;
    // XImage 的 data 就是画布：render_ui 直接往里写，present 时 XPutImage 上屏。
    if (image_ == nullptr || image_->width != width_ || image_->height != height_) {
        if (image_) XDestroyImage(image_);
        Visual* visual = DefaultVisual(dpy_, screen_);
        image_ = XCreateImage(dpy_, visual, 24, ZPixmap, 0, nullptr, width_, height_, 32, 0);
        if (!image_) return nullptr;
        // data 用 malloc 分配，XDestroyImage 内部 free；两边都是 libc 的堆
        image_->data = static_cast<char*>(malloc(image_->bytes_per_line * height_));
        if (!image_->data) {
            XDestroyImage(image_);
            image_ = nullptr;
            return nullptr;
        }
    }
    static Canvas canvas;  // 只是一个指向 XImage data 的视图，没有所有权
    canvas.pixels = reinterpret_cast<uint32_t*>(image_->data);
    canvas.width = image_->width;
    canvas.height = image_->height;
    return &canvas;
}

void X11Backend::present() {
    if (!dpy_ || !win_ || !image_) return;
    XPutImage(dpy_, win_, gc_, image_, 0, 0, 0, 0, image_->width, image_->height);
    XFlush(dpy_);
}

bool X11Backend::dispatch() {
    if (!dpy_) return false;
    while (XPending(dpy_) > 0) {
        XEvent ev;
        XNextEvent(dpy_, &ev);
        if (ev.type == Expose && ev.xexpose.count == 0) {
            if (on_expose) on_expose();
        }
        if (ev.type == MapNotify && !mapped_) {
            mapped_ = true;
            if (on_expose) on_expose();
        }
    }
    return true;
}
