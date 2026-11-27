// Wayland 侧：连接、全局绑定、layer surface、shm 缓冲、触摸事件转发。
#pragma once

#include <cstddef>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include <wayland-client.h>

#include "render.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"

struct OutputInfo {
    std::string name;
    wl_output* output = nullptr;
};

// 一块 wl_shm 缓冲（XRGB8888），双缓冲交替用
struct ShmBuffer {
    wl_buffer* buffer = nullptr;
    Canvas canvas;
    void* data = nullptr;
    size_t size = 0;
};

class Wayland {
public:
    ~Wayland();

    bool connect();
    bool create_surface(wl_output* output, int width, int height);
    // 取下一块可画的缓冲；尺寸不对会重建。缓冲还没就绪时返回 nullptr。
    Canvas* begin_frame();
    void present();
    // 事件循环要和 evdev 一起 poll，所以把 wl 的读写周期拆成三步：
    //   begin_poll() → poll(自己的 fd) → end_poll(这个 fd 可读吗)
    // 返回 false = 连接坏了。没可读事件时必须走 end_poll(false)，否则下次 prepare 会卡住。
    int fd() const;
    bool begin_poll();
    bool end_poll(bool readable);

    const std::vector<std::unique_ptr<OutputInfo>>& outputs() const { return outputs_; }
    wl_output* find_output(const std::string& name) const;
    wl_seat* seat() const { return seat_; }

    bool running = true;

    std::function<void(int width, int height)> on_configure;
    std::function<void(int id, float x, float y)> on_touch_down;
    std::function<void(int id, float x, float y)> on_touch_motion;
    std::function<void(int id)> on_touch_up;
    std::function<void()> on_touch_cancel;

private:
    void teardown();
    void ensure_buffers(int width, int height);
    bool check_globals() const;

    static void registry_global(void* data, wl_registry* registry, uint32_t name,
                                const char* interface, uint32_t version);
    static void registry_remove(void* data, wl_registry* registry, uint32_t name);
    static void seat_capabilities(void* data, wl_seat* seat, uint32_t caps);
    static void seat_name(void* data, wl_seat* seat, const char* name);
    static void layer_configure(void* data, zwlr_layer_surface_v1* surface, uint32_t serial,
                                uint32_t width, uint32_t height);
    static void layer_closed(void* data, zwlr_layer_surface_v1* surface);
    static void touch_down(void* data, wl_touch* touch, uint32_t serial, uint32_t time,
                           wl_surface* surface, int32_t id, wl_fixed_t x, wl_fixed_t y);
    static void touch_up(void* data, wl_touch* touch, uint32_t serial, uint32_t time, int32_t id);
    static void touch_motion(void* data, wl_touch* touch, uint32_t time, int32_t id, wl_fixed_t x,
                             wl_fixed_t y);
    static void touch_frame(void* data, wl_touch* touch);
    static void touch_cancel(void* data, wl_touch* touch);
    static void touch_shape(void* data, wl_touch* touch, int32_t id, wl_fixed_t major,
                            wl_fixed_t minor);
    static void touch_orientation(void* data, wl_touch* touch, int32_t id, wl_fixed_t orientation);

    wl_display* display_ = nullptr;
    wl_registry* registry_ = nullptr;
    wl_compositor* compositor_ = nullptr;
    wl_shm* shm_ = nullptr;
    wl_seat* seat_ = nullptr;
    wl_touch* touch_ = nullptr;
    zwlr_layer_shell_v1* layer_shell_ = nullptr;
    wl_surface* surface_ = nullptr;
    zwlr_layer_surface_v1* layer_surface_ = nullptr;

    std::vector<std::unique_ptr<OutputInfo>> outputs_;
    std::vector<ShmBuffer> buffers_;
    size_t current_ = 0;
    int width_ = 0;
    int height_ = 0;
};
