// 可行性验证：从合成器租下 DSI-2，用 KMS 直接刷成纯色。
// 跑通说明"下屏彻底不给 niri"这条路成立。
//
// 用法: lease_probe [连接器名，默认 DSI-2]
// 需要先把 niri 里该输出设成 off，否则合成器不会出租。
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include <unistd.h>
#include <fcntl.h>
#include <sys/mman.h>

#include <wayland-client.h>
#include <xf86drm.h>
#include <xf86drmMode.h>

#include "drm-lease-v1-client-protocol.h"

namespace {

struct Conn {
    wp_drm_lease_connector_v1* obj = nullptr;
    std::string name;
    std::string description;
    uint32_t id = 0;
};

struct State {
    wl_display* display = nullptr;
    wp_drm_lease_device_v1* device = nullptr;
    int drm_fd = -1;
    std::vector<Conn*> conns;
    int leased_fd = -1;
    bool lease_failed = false;
    bool done = false;
};

State g;

// ---- connector 对象的事件 ----
void conn_name(void*, wp_drm_lease_connector_v1* c, const char* name) {
    for (Conn* x : g.conns)
        if (x->obj == c) x->name = name ? name : "";
}
void conn_desc(void*, wp_drm_lease_connector_v1* c, const char* desc) {
    for (Conn* x : g.conns)
        if (x->obj == c) x->description = desc ? desc : "";
}
void conn_id(void*, wp_drm_lease_connector_v1* c, uint32_t id) {
    for (Conn* x : g.conns)
        if (x->obj == c) x->id = id;
}
void conn_done(void*, wp_drm_lease_connector_v1*) {}
void conn_withdrawn(void*, wp_drm_lease_connector_v1* c) {
    std::fprintf(stderr, "[probe] 连接器被收回（id=%u）\n", c ? 0u : 0u);
}

const wp_drm_lease_connector_v1_listener kConnListener = {
        conn_name, conn_desc, conn_id, conn_done, conn_withdrawn};

// ---- lease device 事件 ----
void dev_drm_fd(void*, wp_drm_lease_device_v1*, int32_t fd) {
    g.drm_fd = dup(fd);
    std::fprintf(stderr, "[probe] drm fd = %d\n", g.drm_fd);
}
void dev_connector(void*, wp_drm_lease_device_v1*, wp_drm_lease_connector_v1* c) {
    auto* nc = new Conn;
    nc->obj = c;
    g.conns.push_back(nc);
    wp_drm_lease_connector_v1_add_listener(c, &kConnListener, nc);
    std::fprintf(stderr, "[probe] 收到一个可租连接器对象\n");
}
void dev_done(void*, wp_drm_lease_device_v1*) {
    g.done = true;
    std::fprintf(stderr, "[probe] 连接器枚举结束\n");
}
void dev_released(void*, wp_drm_lease_device_v1*) {
    std::fprintf(stderr, "[probe] 合成器收回了 lease 设备\n");
}

const wp_drm_lease_device_v1_listener kDevListener = {
        dev_drm_fd, dev_connector, dev_done, dev_released};

// ---- lease 结果 ----
void lease_fd(void*, wp_drm_lease_v1*, int32_t fd) {
    g.leased_fd = dup(fd);
    std::fprintf(stderr, "[probe] ✅ lease 成功，fd = %d\n", g.leased_fd);
}
void lease_finished(void*, wp_drm_lease_v1*) {
    if (g.leased_fd < 0) g.lease_failed = true;
    std::fprintf(stderr, "[probe] lease 结束（%s）\n", g.leased_fd < 0 ? "失败" : "正常");
}

const wp_drm_lease_v1_listener kLeaseListener = {lease_fd, lease_finished};

// ---- registry ----
void reg_global(void*, wl_registry* reg, uint32_t name, const char* iface, uint32_t) {
    if (std::strcmp(iface, wp_drm_lease_device_v1_interface.name) != 0) return;
    g.device = static_cast<wp_drm_lease_device_v1*>(
            wl_registry_bind(reg, name, &wp_drm_lease_device_v1_interface, 1));
    wp_drm_lease_device_v1_add_listener(g.device, &kDevListener, nullptr);
    std::fprintf(stderr, "[probe] 绑定 wp_drm_lease_device_v1\n");
}
void reg_remove(void*, wl_registry*, uint32_t) {}
const wl_registry_listener kRegListener = {reg_global, reg_remove};

bool paint(int fd, uint32_t connector_id, uint32_t color) {
    drmModeRes* res = drmModeGetResources(fd);
    if (!res) { std::perror("[probe] drmModeGetResources"); return false; }
    std::fprintf(stderr, "[probe] 租到的资源: %d 连接器 / %d CRTC\n", res->count_connectors,
                 res->count_crtcs);

    drmModeConnector* conn = drmModeGetConnector(fd, connector_id);
    if (!conn) { std::perror("[probe] drmModeGetConnector"); drmModeFreeResources(res); return false; }
    if (conn->count_modes == 0) {
        std::fprintf(stderr, "[probe] 连接器无 mode\n");
        drmModeFreeConnector(conn); drmModeFreeResources(res); return false;
    }
    drmModeModeInfo mode = conn->modes[0];
    std::fprintf(stderr, "[probe] mode %dx%d@%d\n", mode.hdisplay, mode.vdisplay, mode.vrefresh);

    uint32_t crtc_id = 0;
    if (conn->encoder_id) {
        drmModeEncoder* e = drmModeGetEncoder(fd, conn->encoder_id);
        if (e) { crtc_id = e->crtc_id; drmModeFreeEncoder(e); }
    }
    if (!crtc_id) {
        for (int i = 0; i < conn->count_encoders && !crtc_id; ++i) {
            drmModeEncoder* e = drmModeGetEncoder(fd, conn->encoders[i]);
            if (!e) continue;
            for (int j = 0; j < res->count_crtcs; ++j)
                if (e->possible_crtcs & (1u << j)) { crtc_id = res->crtcs[j]; break; }
            drmModeFreeEncoder(e);
        }
    }
    std::fprintf(stderr, "[probe] crtc = %u\n", crtc_id);
    if (!crtc_id) { drmModeFreeConnector(conn); drmModeFreeResources(res); return false; }

    const uint32_t w = mode.hdisplay, h = mode.vdisplay;
    uint32_t handle = 0, pitch = 0, fb = 0;
    uint64_t size = 0, offset = 0;

    if (drmModeCreateDumbBuffer(fd, w, h, 32, 0, &handle, &pitch, &size) != 0) {
        std::perror("[probe] createDumb"); drmModeFreeConnector(conn);
        drmModeFreeResources(res); return false;
    }
    if (drmModeMapDumbBuffer(fd, handle, &offset) != 0) {
        std::perror("[probe] mapDumb"); drmModeDestroyDumbBuffer(fd, handle);
        drmModeFreeConnector(conn); drmModeFreeResources(res); return false;
    }
    void* map = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, offset);
    if (map == MAP_FAILED) {
        std::perror("[probe] mmap"); drmModeDestroyDumbBuffer(fd, handle);
        drmModeFreeConnector(conn); drmModeFreeResources(res); return false;
    }
    uint32_t* px = static_cast<uint32_t*>(map);
    for (uint64_t i = 0; i < size / 4; ++i) px[i] = color;

    if (drmModeAddFB(fd, w, h, 24, 32, pitch, handle, &fb) != 0) {
        std::perror("[probe] addFB"); munmap(map, size);
        drmModeDestroyDumbBuffer(fd, handle);
        drmModeFreeConnector(conn); drmModeFreeResources(res); return false;
    }
    if (drmModeSetCrtc(fd, crtc_id, fb, 0, 0, &connector_id, 1, &mode) != 0) {
        std::perror("[probe] setCrtc"); drmModeRmFB(fd, fb); munmap(map, size);
        drmModeDestroyDumbBuffer(fd, handle);
        drmModeFreeConnector(conn); drmModeFreeResources(res); return false;
    }
    std::fprintf(stderr, "[probe] ✅ modeset 完成，屏幕应为纯色 0x%06x\n", color & 0xffffff);
    sleep(12);
    return true;
}

}  // namespace

int main(int argc, char** argv) {
    const std::string want = argc > 1 ? argv[1] : "DSI-2";
    g.display = wl_display_connect(nullptr);
    if (!g.display) { std::fprintf(stderr, "连不上 compositor\n"); return 1; }

    wl_registry* reg = wl_display_get_registry(g.display);
    wl_registry_add_listener(reg, &kRegListener, nullptr);
    for (int i = 0; i < 4; ++i) wl_display_roundtrip(g.display);

    if (!g.device) { std::fprintf(stderr, "[probe] compositor 没有 drm-lease\n"); return 2; }
    if (g.drm_fd < 0) { std::fprintf(stderr, "[probe] 没收到 drm fd\n"); return 2; }
    if (g.conns.empty()) {
        std::fprintf(stderr, "[probe] 没有可租连接器（先把 niri 里该输出设为 off）\n");
        return 3;
    }

    Conn* target = nullptr;
    for (Conn* c : g.conns) {
        std::fprintf(stderr, "[probe] 可租: name=\"%s\" id=%u  %s\n", c->name.c_str(), c->id,
                     c->description.c_str());
        if (c->name == want) target = c;
    }
    if (!target) { std::fprintf(stderr, "[probe] 找不到 %s\n", want.c_str()); return 4; }

    wp_drm_lease_request_v1* req = wp_drm_lease_device_v1_create_lease_request(g.device);
    wp_drm_lease_request_v1_request_connector(req, target->obj);
    wp_drm_lease_v1* lease = wp_drm_lease_request_v1_submit(req);
    wp_drm_lease_v1_add_listener(lease, &kLeaseListener, nullptr);
    wp_drm_lease_request_v1_destroy(req);

    while (g.leased_fd < 0 && !g.lease_failed) {
        if (wl_display_dispatch(g.display) < 0) break;
    }
    if (g.leased_fd < 0) { std::fprintf(stderr, "[probe] 租约失败\n"); return 5; }

    paint(g.leased_fd, target->id, 0x00ff0000);
    wp_drm_lease_v1_destroy(lease);
    wl_display_disconnect(g.display);
    return 0;
}
