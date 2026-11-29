// 软件渲染：点阵字 + 圆角矩形，只写 XRGB8888。画整块下屏（触摸板 + 键盘）。
#pragma once

#include <cstdint>
#include <vector>

#include "keys.h"
#include "layout.h"
#include "settings.h"

// 一块可画的像素区（wl_shm 映射，XRGB8888）
struct Canvas {
    uint32_t* pixels = nullptr;
    int width = 0;
    int height = 0;
};

// 按 splitkey 的布局与配色画触摸板 + 键盘。pressed 里的键画成按下态。
void render_ui(Canvas& canvas, const Layout& layout, const ModStates& mods,
               const std::vector<const Key*>& pressed);

// 全屏设置页：6 行参数 + 右上角 CLOSE（几何在 settings.h）。
void render_settings(Canvas& canvas, const Params& params);
