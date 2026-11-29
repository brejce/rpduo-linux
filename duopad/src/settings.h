// 设置页：duopad 的可调参数 + 全屏设置页的几何/命中。
// 参数持久化在 $HOME/.config/duopad.conf（键值对，缺省值见下）。
#pragma once

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "layout.h"  // Rect

// ---- 可调参数（数值范围/步长见 setting_spec）----
struct Params {
    float speed = 1.0f;     // 指针基础速度倍率（所有位移先乘它）
    float accel_cap = 4.0f;  // 指针加速上限（gain = speed * min(accel_cap, 1+v)）
    float wheel_px = 40.0f;  // 滚轮一格 = 多少像素
    int tap_ms = 320;        // 双击（双击拖动）窗口
    bool inertia = true;     // 滚动惯性
    int haptic_ms = 45;      // 按键振动时长；0 = 关
    // 超时亮度策略（下屏空闲 = 没人碰下屏）：暗屏在 dim_sec 秒后把背光降到 15%，
    // 熄屏在 dim_sec+off_sec 秒后归零。0 = 关。触摸任意处立刻唤醒（该次触摸不按键）。
    int dim_sec = 30;
    int off_sec = 60;
};

inline std::string params_path() {
    const char* home = std::getenv("HOME");
    return home != nullptr ? std::string(home) + "/.config/duopad.conf" : "duopad.conf";
}

// 读不到/坏行就用默认值，不报错（首次运行没有文件很正常）
inline void params_load(Params& p) {
    FILE* f = std::fopen(params_path().c_str(), "r");
    if (f == nullptr) return;
    char line[128];
    while (std::fgets(line, sizeof line, f) != nullptr) {
        char key[32];
        float v;
        if (std::sscanf(line, "%31s %f", key, &v) != 2) continue;
        if (std::strcmp(key, "speed") == 0) p.speed = v;
        else if (std::strcmp(key, "accel") == 0) p.accel_cap = v;
        else if (std::strcmp(key, "wheel") == 0) p.wheel_px = v;
        else if (std::strcmp(key, "tap") == 0) p.tap_ms = static_cast<int>(v);
        else if (std::strcmp(key, "inertia") == 0) p.inertia = v != 0;
        else if (std::strcmp(key, "haptic") == 0) p.haptic_ms = static_cast<int>(v);
        else if (std::strcmp(key, "dim") == 0) p.dim_sec = static_cast<int>(v);
        else if (std::strcmp(key, "off") == 0) p.off_sec = static_cast<int>(v);
    }
    std::fclose(f);
}

inline void params_save(const Params& p) {
    FILE* f = std::fopen(params_path().c_str(), "w");
    if (f == nullptr) {
        std::fprintf(stderr, "duopad: 存不了 %s\n", params_path().c_str());
        return;
    }
    std::fprintf(f, "speed %g\naccel %g\nwheel %g\ntap %d\ninertia %d\nhaptic %d\ndim %d\noff %d\n",
                p.speed, p.accel_cap, p.wheel_px, p.tap_ms, p.inertia ? 1 : 0, p.haptic_ms,
                p.dim_sec, p.off_sec);
    std::fclose(f);
}

// ---- 设置页几何（无状态，坐标全由屏幕尺寸算出）----
// 8 行参数，每行左边标签、右边 [-] [+] 两个按钮；右上角 CLOSE。
inline int setting_row_count() { return 8; }

struct SettingSpec {
    const char* label;
    bool is_bool;
    float min, max, step;
};

// 行序 = 参数在 Params 里的展示序
inline const SettingSpec& setting_spec(int i) {
    static const SettingSpec specs[] = {
            {"速度", false, 0.5f, 2.5f, 0.1f},   // 基础速度
            {"加速", false, 1.0f, 8.0f, 0.5f},    // 加速上限
            {"滚轮", false, 10.0f, 80.0f, 5.0f},  // 滚轮一格像素
            {"双击", false, 150.0f, 500.0f, 10.0f},  // 双击窗口 ms
            {"惯性", true, 0.0f, 1.0f, 1.0f},   // 滚动惯性开关
            {"振动", false, 0.0f, 120.0f, 5.0f},  // 按键振动 ms，0=关
            {"暗屏", false, 0.0f, 300.0f, 15.0f},  // 下屏空闲几秒后降亮度，0=关
            {"熄屏", false, 0.0f, 600.0f, 30.0f},  // 暗屏后再几秒背光归零，0=关
    };
    return specs[i];
}

// 读写第 i 行参数（bool/int 当 float 走，省一套模板）
inline float params_get(const Params& p, int i) {
    switch (i) {
        case 0: return p.speed;
        case 1: return p.accel_cap;
        case 2: return p.wheel_px;
        case 3: return static_cast<float>(p.tap_ms);
        case 4: return p.inertia ? 1.0f : 0.0f;
        case 5: return static_cast<float>(p.haptic_ms);
        case 6: return static_cast<float>(p.dim_sec);
        default: return static_cast<float>(p.off_sec);
    }
}
inline void params_set(Params& p, int i, float v) {
    switch (i) {
        case 0: p.speed = v; break;
        case 1: p.accel_cap = v; break;
        case 2: p.wheel_px = v; break;
        case 3: p.tap_ms = static_cast<int>(v); break;
        case 4: p.inertia = v != 0.0f; break;
        case 5: p.haptic_ms = static_cast<int>(v); break;
        case 6: p.dim_sec = static_cast<int>(v); break;
        default: p.off_sec = static_cast<int>(v); break;
    }
}

// 步进并夹回范围（用整数格点算，浮点步进不漂移）
inline float params_step(const Params& p, int i, bool inc) {
    const SettingSpec& s = setting_spec(i);
    const float v = params_get(p, i);
    if (s.is_bool) return inc ? 1.0f : 0.0f;
    const int steps = static_cast<int>(std::lround(v / s.step)) + (inc ? 1 : -1);
    float nv = steps * s.step;
    if (nv < s.min) nv = s.min;
    if (nv > s.max) nv = s.max;
    return nv;
}

// 几何：行高/按钮随屏幕算，坐标无状态
inline Rect settings_close_rect(int w) {
    return Rect{w - 240, 24, 200, 70};
}
inline Rect settings_row_rect(int i, int w, int h) {
    const int margin = 24;
    const int header = 100;
    const int gap = 12;
    // 行块收窄居中（960），不铺满整屏，否则标签和按钮之间一大段空
    const int block_w = w - margin * 2 > 960 ? 960 : w - margin * 2;
    const int rows = setting_row_count();
    const int row_h = (h - header - margin * 2 - gap * (rows - 1)) / rows;
    return Rect{(w - block_w) / 2, margin + header + i * (row_h + gap), block_w, row_h};
}
inline Rect settings_minus_rect(int i, int w, int h) {
    const Rect row = settings_row_rect(i, w, h);
    const int btn = row.h;
    const int inset = 20;
    return Rect{row.x + row.w - inset - btn * 2 - 16, row.y + row.h / 2 - btn / 2, btn, btn};
}
inline Rect settings_plus_rect(int i, int w, int h) {
    const Rect row = settings_row_rect(i, w, h);
    const int btn = row.h;
    const int inset = 20;
    return Rect{row.x + row.w - inset - btn, row.y + row.h / 2 - btn / 2, btn, btn};
}

// 命中：Dec/Inc 带行号；布尔行点 - / + 都算改值（渲染上它俩合并成一个开关钮也行）
enum class SettingHit : uint8_t { None, Close, Dec, Inc };
inline SettingHit settings_hit(float x, float y, int w, int h, int& row) {
    if (settings_close_rect(w).contains(x, y)) return SettingHit::Close;
    for (int i = 0; i < setting_row_count(); ++i) {
        if (settings_plus_rect(i, w, h).contains(x, y)) {
            row = i;
            return SettingHit::Inc;
        }
        if (settings_minus_rect(i, w, h).contains(x, y)) {
            row = i;
            return SettingHit::Dec;
        }
    }
    return SettingHit::None;
}
