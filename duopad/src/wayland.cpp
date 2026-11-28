#include "wayland.h"

#include <sys/mman.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

constexpr int BUFFER_COUNT = 2;

bool create_shm_buffer(wl_shm* shm, int width, int height, ShmBuffer& out) {
    const int stride = width * 4;
    const size_t size = static_cast<size_t>(stride) * static_cast<size_t>(height);

    int fd = memfd_create("duopad-shm", MFD_CLOEXEC);
    if (fd < 0) {
        std::fprintf(stderr, "duopad: memfd_create 失败: %s\n", std::strerror(errno));
        return false;
    }
    if (ftruncate(fd, static_cast<off_t>(size)) < 0) {
        std::fprintf(stderr, "duopad: ftruncate 失败: %s\n", std::strerror(errno));
        close(fd);
        return false;
    }
    void* data = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (data == MAP_FAILED) {
        std::fprintf(stderr, "duopad: mmap 失败: %s\n", std::strerror(errno));
        close(fd);
        return false;
    }
    wl_shm_pool* pool = wl_shm_create_pool(shm, fd, static_cast<int32_t>(size));
    wl_buffer* buffer =
            wl_shm_pool_create_buffer(pool, 0, width, height, stride, WL_SHM_FORMAT_XRGB8888);
    if (!buffer) {
        wl_shm_pool_destroy(pool);
        close(fd);
        munmap(data, size);
        std::fprintf(stderr, "duopad: wl_shm_pool_create_buffer 失败\n");
        return false;
    }

    out.buffer = buffer;
    out.pool = pool;
    out.fd = fd;
    out.canvas.pixels = static_cast<uint32_t*>(data);
    out.canvas.width = width;
    out.canvas.height = height;
    out.data = data;
    out.size = size;
    return true;
}

void destroy_shm_buffer(ShmBuffer& b) {
    if (b.buffer) wl_buffer_destroy(b.buffer);
    if (b.pool) wl_shm_pool_destroy(b.pool);
    if (b.fd >= 0) close(b.fd);
    if (b.data) munmap(b.data, b.size);
    b = ShmBuffer{};
}

void output_geometry(void*, wl_output*, int32_t, int32_t, int32_t, int32_t, int32_t, const char*,
                     const char*, int32_t) {}
void output_mode(void*, wl_output*, uint32_t, int32_t, int32_t, int32_t) {}
void output_done(void*, wl_output*) {}
void output_scale(void*, wl_output*, int32_t) {}
void output_description(void*, wl_output*, const char*) {}
void output_name(void* data, wl_output*, const char* name) {
    static_cast<OutputInfo*>(data)->name = name;
}

const wl_output_listener OUTPUT_LISTENER = {output_geometry, output_mode,   output_done,
                                           output_scale,   output_name,     output_description};

}  // namespace

Wayland::~Wayland() { teardown(); }

bool Wayland::connect() {
    display_ = wl_display_connect(nullptr);
    if (!display_) {
        const char* name = std::getenv("WAYLAND_DISPLAY");
        std::fprintf(stderr, "duopad: 连不上 compositor（WAYLAND_DISPLAY=%s）\n",
                     name ? name : "(未设置)");
        return false;
    }
    registry_ = wl_display_get_registry(display_);
    static const wl_registry_listener registry_listener = {Wayland::registry_global,
                                                           Wayland::registry_remove};
    wl_registry_add_listener(registry_, &registry_listener, this);
    // 第一趟拿全局，第二趟等 wl_output 的 name（v4 才发）
    if (wl_display_roundtrip(display_) < 0 || wl_display_roundtrip(display_) < 0) {
        std::fprintf(stderr, "duopad: wl_display_roundtrip 失败\n");
        return false;
    }
    return check_globals();
}

bool Wayland::check_globals() const {
    const char* missing = nullptr;
    if (!compositor_) missing = "wl_compositor";
    else if (!shm_) missing = "wl_shm";
    else if (!seat_) missing = "wl_seat";
    if (!missing) return true;
    std::fprintf(stderr, "duopad: compositor 缺少 %s\n", missing);
    return false;
}

void Wayland::registry_global(void* data, wl_registry* registry, uint32_t name,
                              const char* interface, uint32_t version) {
    Wayland* self = static_cast<Wayland*>(data);
    if (std::strcmp(interface, wl_compositor_interface.name) == 0) {
        self->compositor_ = static_cast<wl_compositor*>(
                wl_registry_bind(registry, name, &wl_compositor_interface, std::min(version, 4u)));
    } else if (std::strcmp(interface, wl_shm_interface.name) == 0) {
        self->shm_ =
                static_cast<wl_shm*>(wl_registry_bind(registry, name, &wl_shm_interface, 1u));
    } else if (std::strcmp(interface, wl_seat_interface.name) == 0) {
        self->seat_ = static_cast<wl_seat*>(
                wl_registry_bind(registry, name, &wl_seat_interface, std::min(version, 7u)));
        static const wl_seat_listener seat_listener = {Wayland::seat_capabilities,
                                                       Wayland::seat_name};
        wl_seat_add_listener(self->seat_, &seat_listener, self);
    } else if (std::strcmp(interface, zwlr_layer_shell_v1_interface.name) == 0) {
        self->layer_shell_ = static_cast<zwlr_layer_shell_v1*>(wl_registry_bind(
                registry, name, &zwlr_layer_shell_v1_interface, std::min(version, 4u)));
    } else if (std::strcmp(interface, xdg_wm_base_interface.name) == 0) {
        self->xdg_wm_base_ = static_cast<xdg_wm_base*>(
                wl_registry_bind(registry, name, &xdg_wm_base_interface, std::min(version, 3u)));
    } else if (std::strcmp(interface, wl_output_interface.name) == 0) {
        auto info = std::make_unique<OutputInfo>();
        info->output = static_cast<wl_output*>(
                wl_registry_bind(registry, name, &wl_output_interface, std::min(version, 4u)));
        wl_output_add_listener(info->output, &OUTPUT_LISTENER, info.get());
        self->outputs_.push_back(std::move(info));
    }
}

void Wayland::registry_remove(void*, wl_registry*, uint32_t) {}

void Wayland::seat_capabilities(void* data, wl_seat* seat, uint32_t caps) {
    Wayland* self = static_cast<Wayland*>(data);
    if ((caps & WL_SEAT_CAPABILITY_TOUCH) && !self->touch_) {
        self->touch_ = wl_seat_get_touch(seat);
        static const wl_touch_listener touch_listener = {
                Wayland::touch_down,   Wayland::touch_up,        Wayland::touch_motion,
                Wayland::touch_frame,  Wayland::touch_cancel,    Wayland::touch_shape,
                Wayland::touch_orientation};
        wl_touch_add_listener(self->touch_, &touch_listener, self);
    }
}

void Wayland::seat_name(void*, wl_seat*, const char*) {}

void Wayland::layer_configure(void* data, zwlr_layer_surface_v1* surface, uint32_t serial,
                              uint32_t width, uint32_t height) {
    zwlr_layer_surface_v1_ack_configure(surface, serial);
    Wayland* self = static_cast<Wayland*>(data);
    if (width == 0) width = static_cast<uint32_t>(self->width_);
    if (height == 0) height = static_cast<uint32_t>(self->height_);
    if (self->on_configure) self->on_configure(static_cast<int>(width), static_cast<int>(height));
}

void Wayland::layer_closed(void* data, zwlr_layer_surface_v1*) {
    std::fprintf(stderr, "duopad: layer surface 被 compositor 关闭\n");
    static_cast<Wayland*>(data)->running = false;
}

void Wayland::xdg_surface_configure(void* data, xdg_surface* surface, uint32_t serial) {
    xdg_surface_ack_configure(surface, serial);
    Wayland* self = static_cast<Wayland*>(data);
    self->configured_ = true;
    // 布局写死 1280x960，这里只是告诉我们可以画了；全屏尺寸由 toplevel 请求 + compositor 决定。
    if (self->on_configure) self->on_configure(self->width_, self->height_);
}

void Wayland::xdg_toplevel_configure(void*, xdg_toplevel*, int32_t, int32_t, wl_array*) {}

void Wayland::xdg_toplevel_close(void* data, xdg_toplevel*) {
    static_cast<Wayland*>(data)->running = false;
}

void Wayland::touch_down(void* data, wl_touch*, uint32_t, uint32_t, wl_surface*, int32_t id,
                         wl_fixed_t x, wl_fixed_t y) {
    Wayland* self = static_cast<Wayland*>(data);
    if (self->on_touch_down) {
        self->on_touch_down(id, static_cast<float>(wl_fixed_to_double(x)),
                            static_cast<float>(wl_fixed_to_double(y)));
    }
}

void Wayland::touch_up(void* data, wl_touch*, uint32_t, uint32_t, int32_t id) {
    Wayland* self = static_cast<Wayland*>(data);
    if (self->on_touch_up) self->on_touch_up(id);
}

void Wayland::touch_motion(void* data, wl_touch*, uint32_t, int32_t id, wl_fixed_t x,
                           wl_fixed_t y) {
    Wayland* self = static_cast<Wayland*>(data);
    if (self->on_touch_motion) {
        self->on_touch_motion(id, static_cast<float>(wl_fixed_to_double(x)),
                              static_cast<float>(wl_fixed_to_double(y)));
    }
}

void Wayland::touch_frame(void*, wl_touch*) {}
void Wayland::touch_cancel(void* data, wl_touch*) {
    Wayland* self = static_cast<Wayland*>(data);
    if (self->on_touch_cancel) self->on_touch_cancel();
}
void Wayland::touch_shape(void*, wl_touch*, int32_t, wl_fixed_t, wl_fixed_t) {}
void Wayland::touch_orientation(void*, wl_touch*, int32_t, wl_fixed_t) {}

bool Wayland::create_surface(wl_output* output, int width, int height, bool toplevel) {
    if (!compositor_) return false;
    width_ = width;
    height_ = height;
    toplevel_mode_ = toplevel;
    surface_ = wl_compositor_create_surface(compositor_);
    if (!surface_) return false;
    if (toplevel_mode_) {
        // gamescope 不合成 layer surface（实测 3.17.0-ogc1：对上了 configure 也不画），
        // 所以给它一个普通全屏窗口；--force-windows-fullscreen 会把它铺满下屏。
        if (!xdg_wm_base_) {
            std::fprintf(stderr, "duopad: compositor 缺少 xdg_wm_base\n");
            return false;
        }
        xdg_surface_ = xdg_wm_base_get_xdg_surface(xdg_wm_base_, surface_);
        xdg_toplevel_ = xdg_surface_get_toplevel(xdg_surface_);
        xdg_toplevel_set_title(xdg_toplevel_, "duopad");
        xdg_toplevel_set_app_id(xdg_toplevel_, "duopad");
        xdg_toplevel_set_fullscreen(xdg_toplevel_, output);
        static const xdg_surface_listener xdg_surface_listener = {Wayland::xdg_surface_configure};
        xdg_surface_add_listener(xdg_surface_, &xdg_surface_listener, this);
        static xdg_toplevel_listener toplevel_listener{};
        toplevel_listener.configure = Wayland::xdg_toplevel_configure;
        toplevel_listener.close = Wayland::xdg_toplevel_close;
        xdg_toplevel_add_listener(xdg_toplevel_, &toplevel_listener, this);
    } else {
        if (!layer_shell_) {
            std::fprintf(stderr, "duopad: compositor 缺少 zwlr_layer_shell_v1（可试 --toplevel）\n");
            return false;
        }
        layer_surface_ = zwlr_layer_shell_v1_get_layer_surface(layer_shell_, surface_, output,
                                                               ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY, "duopad");  // OVERLAY：盖住 dms 的 bar，下屏只留键盘
        if (!layer_surface_) return false;
        zwlr_layer_surface_v1_set_size(layer_surface_, static_cast<uint32_t>(width),
                                       static_cast<uint32_t>(height));
        zwlr_layer_surface_v1_set_anchor(layer_surface_,
                                         ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP |
                                                 ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM |
                                                 ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT |
                                                 ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT);
        zwlr_layer_surface_v1_set_exclusive_zone(layer_surface_, -1);  // -1 = 独占整屏，不给其它 surface 留位置
        zwlr_layer_surface_v1_set_keyboard_interactivity(
                layer_surface_, ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE);
        static const zwlr_layer_surface_v1_listener listener = {Wayland::layer_configure,
                                                              Wayland::layer_closed};
        zwlr_layer_surface_v1_add_listener(layer_surface_, &listener, this);
        configured_ = true;  // layer surface 的 attach 不等 configure
    }
    // 先不带 buffer 提交，等 configure
    wl_surface_commit(surface_);
    ensure_buffers(width, height);
    return true;
}

void Wayland::ensure_buffers(int width, int height) {
    if (!buffers_.empty() && width_ == width && height_ == height) return;
    for (ShmBuffer& b : buffers_) destroy_shm_buffer(b);
    buffers_.clear();
    if (!shm_ || width <= 0 || height <= 0) return;
    width_ = width;
    height_ = height;
    for (int i = 0; i < BUFFER_COUNT; ++i) {
        ShmBuffer b;
        if (!create_shm_buffer(shm_, width, height, b)) return;
        buffers_.push_back(b);
    }
    current_ = 0;
}

Canvas* Wayland::begin_frame() {
    if (buffers_.empty()) return nullptr;
    if (current_ >= buffers_.size()) current_ = 0;
    return &buffers_[current_].canvas;
}

void Wayland::present() {
    if (!surface_ || buffers_.empty() || !configured_) return;
    ShmBuffer& b = buffers_[current_];
    // gamescope 3.17.0-ogc1 对重复 attach 的同一个 wl_buffer 不重新上传纹理
    // （实测：两块交替显示各自首帧，后面怎么画都不变）。每次 present 换一个新的
    // wl_buffer 对象，强制它当新内容处理；失败就退回原来的 buffer。
    if (b.pool) {
        if (b.buffer) wl_buffer_destroy(b.buffer);
        b.buffer = wl_shm_pool_create_buffer(b.pool, 0, b.canvas.width, b.canvas.height,
                                            b.canvas.width * 4, WL_SHM_FORMAT_XRGB8888);
    }
    if (!b.buffer) return;
    wl_surface_attach(surface_, b.buffer, 0, 0);
    wl_surface_damage(surface_, 0, 0, b.canvas.width, b.canvas.height);
    wl_surface_damage_buffer(surface_, 0, 0, b.canvas.width, b.canvas.height);
    wl_surface_commit(surface_);
    current_ = (current_ + 1) % buffers_.size();
}

int Wayland::fd() const { return display_ ? wl_display_get_fd(display_) : -1; }

bool Wayland::begin_poll() {
    if (!display_) return false;
    while (wl_display_prepare_read(display_) != 0) {
        if (wl_display_dispatch_pending(display_) < 0) return false;
    }
    wl_display_flush(display_);  // 满了是 EAGAIN，正常，下轮再发
    return true;
}

bool Wayland::end_poll(bool readable) {
    if (!display_) return false;
    if (!readable) {
        wl_display_cancel_read(display_);
        return true;
    }
    if (wl_display_read_events(display_) < 0) return false;
    return wl_display_dispatch_pending(display_) >= 0;
}

wl_output* Wayland::find_output(const std::string& name) const {
    for (const auto& info : outputs_) {
        if (info->name == name) return info->output;
    }
    // compositor 自己起输出名（gamescope 下没有 DSI-2）；只有一个输出就用它，
    // 免得换系统后还得先 --list-outputs 才能起。
    if (outputs_.size() == 1) return outputs_.front()->output;
    return nullptr;
}

void Wayland::teardown() {
    for (ShmBuffer& b : buffers_) destroy_shm_buffer(b);
    buffers_.clear();
    if (xdg_toplevel_) xdg_toplevel_destroy(xdg_toplevel_);
    if (xdg_surface_) xdg_surface_destroy(xdg_surface_);
    if (layer_surface_) zwlr_layer_surface_v1_destroy(layer_surface_);
    if (surface_) wl_surface_destroy(surface_);
    if (touch_) wl_touch_destroy(touch_);
    if (seat_) wl_seat_destroy(seat_);
    if (layer_shell_) zwlr_layer_shell_v1_destroy(layer_shell_);
    if (xdg_wm_base_) xdg_wm_base_destroy(xdg_wm_base_);
    for (auto& info : outputs_) {
        if (info->output) wl_output_destroy(info->output);
    }
    outputs_.clear();
    if (compositor_) wl_compositor_destroy(compositor_);
    if (shm_) wl_shm_destroy(shm_);
    if (registry_) wl_registry_destroy(registry_);
    if (display_) {
        wl_display_flush(display_);
        wl_display_disconnect(display_);
    }
    layer_surface_ = nullptr;
    surface_ = nullptr;
    touch_ = nullptr;
    seat_ = nullptr;
    layer_shell_ = nullptr;
    xdg_toplevel_ = nullptr;
    xdg_surface_ = nullptr;
    xdg_wm_base_ = nullptr;
    compositor_ = nullptr;
    shm_ = nullptr;
    registry_ = nullptr;
    display_ = nullptr;
}
