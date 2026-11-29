#include "render.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>

#include "font_cjk.h"
#include "font_maple.h"
#include "icons.h"

namespace {

// 配色 = splitkey Theme.DARK（掌机下屏常用暗色）
constexpr uint32_t rgb(uint32_t argb) { return argb & 0xFFFFFFu; }
constexpr uint32_t C_BG = rgb(0xFF1B1B1E);          // 屏幕底色（键缝）
constexpr uint32_t C_KEY = rgb(0xFF2C2C31);         // 普通键
constexpr uint32_t C_FUNC = rgb(0xFF3A3A40);        // 功能键
constexpr uint32_t C_DOWN = rgb(0xFF4A4A52);        // 按下
constexpr uint32_t C_TEXT = rgb(0xFFEDEDED);        // 主标签
constexpr uint32_t C_SUB = rgb(0xFF9A9AA2);         // 副标签
constexpr uint32_t C_ARMED = rgb(0xFF7FB3E8);       // armed
constexpr uint32_t C_LOCKED = rgb(0xFF2F8FE0);      // locked
constexpr uint32_t C_FAINT = rgb(0xFF6A6A72);       // 未生效的副标签
constexpr uint32_t C_TEXT_FAINT = rgb(0xFF7A7A82);  // 未生效的主标签
constexpr uint32_t C_PAD = rgb(0xFF232327);         // 触摸板板面
constexpr uint32_t C_WHEEL = rgb(0xFF2E2E34);       // 滚轮条
// 全屏触摸板：OLED 上大面积纯黑不发光，只有按钮和刻度留色
constexpr uint32_t C_BLACK = 0x000000;
constexpr uint32_t C_EXPAND_HINT = rgb(0xFF9A9AA6);
constexpr uint32_t C_EXPAND_TICK = rgb(0xFF5A5A66);
constexpr uint32_t C_WHITE = 0xFFFFFF;
constexpr uint32_t C_DIM_WHITE = 0xAAAAAA;

constexpr int RADIUS = 10;   // 键帽圆角（安卓截图同款约 10px）
constexpr int BORDER = 1;    // 键帽 1px 更亮的描边
constexpr int PAD_RADIUS = 10;
constexpr int ZOOM_BG_RADIUS = 8;

// 字号直接取 KeyboardView.onDraw 的比例：textPaint=keyH*0.34、subPaint=keyH*0.19。
// 点阵字只能整数倍放大，113px 高的键 → 38/21px 的目标实际落到 32/16px 字形（scale=1）。
constexpr float MAIN_TEXT_RATIO = 0.34f;
constexpr float SUB_TEXT_RATIO = 0.19f;

struct Font {
    const unsigned char* data;
    int w, h;
};
const Font FONT_BIG = {&FONT16X32[0][0], 16, 32};
const Font FONT_SMALL = {&FONT8X16[0][0], 8, 16};
// 汉字字形（font_cjk.h，32x32）：blit_glyph 只用 w/h，data 直接传字形指针
const Font FONT_CJK_F = {nullptr, 32, 32};

// UTF-8 解码：返回吃掉的字节数；非法/截断当 1 字节兑底（cp 是原始字节）
int utf8_decode(const char* s, uint32_t& cp) {
    const unsigned char* p = reinterpret_cast<const unsigned char*>(s);
    if ((*p & 0xE0) == 0xC0 && (p[1] & 0xC0) == 0x80) {
        cp = ((*p & 0x1F) << 6) | (p[1] & 0x3F);
        return 2;
    }
    if ((*p & 0xF0) == 0xE0 && (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80) {
        cp = ((*p & 0x0F) << 12) | ((p[1] & 0x3F) << 6) | (p[2] & 0x3F);
        return 3;
    }
    if ((*p & 0xF8) == 0xF0 && (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80 &&
        (p[3] & 0xC0) == 0x80) {
        cp = ((*p & 0x07) << 18) | ((p[1] & 0x3F) << 12) | ((p[2] & 0x3F) << 6) | (p[3] & 0x3F);
        return 4;
    }
    cp = *p;
    return 1;
}

void hline(Canvas& cv, int x0, int x1, int y, uint32_t color) {
    if (y < 0 || y >= cv.height || x1 <= x0) return;
    if (x0 < 0) x0 = 0;
    if (x1 > cv.width) x1 = cv.width;
    if (x1 <= x0) return;
    uint32_t* row = cv.pixels + static_cast<size_t>(y) * cv.width;
    for (int x = x0; x < x1; ++x) row[x] = color;
}

// 无抗锯齿的圆角矩形（键帽只有 8px 圆角，够用了）
void fill_round(Canvas& cv, int x0, int y0, int x1, int y1, int r, uint32_t color) {
    if (x1 <= x0 || y1 <= y0) return;
    if (r * 2 > x1 - x0) r = (x1 - x0) / 2;
    if (r * 2 > y1 - y0) r = (y1 - y0) / 2;
    if (r < 2) {
        for (int y = y0; y < y1; ++y) hline(cv, x0, x1, y, color);
        return;
    }
    const int top_cy = y0 + r;
    const int bottom_cy = y1 - r;
    for (int y = y0; y < y1; ++y) {
        int dy = 0;
        if (y < top_cy) dy = top_cy - y;
        else if (y >= bottom_cy) dy = y - bottom_cy + 1;
        int inset = 0;
        if (dy > 0) {
            inset = r - static_cast<int>(std::lround(std::sqrt(static_cast<double>(r * r - dy * dy))));
        }
        hline(cv, x0 + inset, x1 - inset, y, color);
    }
}

uint32_t lighten(uint32_t c, float k) {
    uint32_t r = static_cast<uint32_t>(((c >> 16) & 0xFF) * (1.0f + k));
    uint32_t g = static_cast<uint32_t>(((c >> 8) & 0xFF) * (1.0f + k));
    uint32_t b = static_cast<uint32_t>((c & 0xFF) * (1.0f + k));
    if (r > 255) r = 255;
    if (g > 255) g = 255;
    if (b > 255) b = 255;
    return (r << 16) | (g << 8) | b;
}

// 点阵字形放大 scale 倍画到 (x, y)（左上角）
void blit_glyph(Canvas& cv, const Font& f, const unsigned char* glyph, int x, int y, int scale,
                uint32_t color) {
    const int bytes_per_row = f.w / 8;
    for (int gy = 0; gy < f.h; ++gy) {
        for (int gx = 0; gx < f.w; ++gx) {
            if ((glyph[gy * bytes_per_row + (gx >> 3)] & (0x80 >> (gx & 7))) == 0) continue;
            for (int sy = 0; sy < scale; ++sy) {
                const int py = y + gy * scale + sy;
                if (py < 0 || py >= cv.height) continue;
                uint32_t* row = cv.pixels + static_cast<size_t>(py) * cv.width;
                for (int sx = 0; sx < scale; ++sx) {
                    const int px = x + gx * scale + sx;
                    if (px >= 0 && px < cv.width) row[px] = color;
                }
            }
        }
    }
}

// 1-bit 掩码（每行 stride 字节、MSB 先行）画到 (x, y)：图标宽度不一定是 8 的倍数
void blit_mask(Canvas& cv, const unsigned char* bits, int w, int h, int stride, int x, int y,
               uint32_t color) {
    for (int gy = 0; gy < h; ++gy) {
        const int py = y + gy;
        if (py < 0 || py >= cv.height) continue;
        uint32_t* row = cv.pixels + static_cast<size_t>(py) * cv.width;
        for (int gx = 0; gx < w; ++gx) {
            if ((bits[gy * stride + (gx >> 3)] & (0x80 >> (gx & 7))) == 0) continue;
            const int px = x + gx;
            if (px >= 0 && px < cv.width) row[px] = color;
        }
    }
}

int text_width(const Font& f, const char* s, int scale) {
    // 一个汉字占两个 ASCII 格（和终端 CJK 同惯例）
    int cells = 0;
    for (const char* p = s; *p;) {
        uint32_t cp;
        const int adv = utf8_decode(p, cp);
        cells += adv > 1 && cjk_glyph(cp) != nullptr ? 2 : 1;
        p += adv;
    }
    return cells * f.w * scale;
}

// 横向居中画一行字，y 是字形块顶边。UTF-8：汉字用 font_cjk.h 的 32x32 掩码
void draw_text(Canvas& cv, const Font& f, const char* s, int center_x, int y, int scale,
               uint32_t color) {
    int x = center_x - text_width(f, s, scale) / 2;
    for (const char* p = s; *p;) {
        uint32_t cp;
        const int adv = utf8_decode(p, cp);
        if (adv > 1) {
            const unsigned char* g = cjk_glyph(cp);
            if (g != nullptr) {
                blit_glyph(cv, FONT_CJK_F, g, x, y, scale, color);
                x += f.w * 2 * scale;
            }
            p += adv;  // 没收录的字直接跳，不乱画
            continue;
        }
        const int code = static_cast<unsigned char>(*p);
        if (code >= 0x20 && code <= 0x7E) {
            const int bytes_per_glyph = f.w / 8 * f.h;
            blit_glyph(cv, f, f.data + (code - 0x20) * bytes_per_glyph, x, y, scale, color);
        }
        x += f.w * scale;
        ++p;
    }
}

// 在给定的宽高里能放几倍字（只在字够短时够用）
int pick_scale(const Font& f, const char* s, int max_w, int max_h) {
    int scale = max_h / f.h;
    if (scale < 1) scale = 1;
    while (scale > 1 && text_width(f, s, scale) > max_w) --scale;
    return scale;
}

// 主标签兜底：先降 scale，仍超宽就换 8x16 字，还超宽就按宽度截断并补 ".."
// （点阵字里没有 '…'，用两个点代替）。
std::string fit_label(const char* label, int& scale, const Font*& font, int max_w, int max_h) {
    std::string s = label;
    const Font* candidates[] = {&FONT_BIG, &FONT_SMALL};
    for (const Font* f : candidates) {
        const int sc = pick_scale(*f, s.c_str(), max_w, max_h);
        if (text_width(*f, s.c_str(), sc) <= max_w) {
            font = f;
            scale = sc;
            return s;
        }
    }
    // 8x16 已经是最小可用字形，只能截断
    font = &FONT_SMALL;
    scale = pick_scale(FONT_SMALL, s.c_str(), max_w, max_h);
    const int fit = max_w / (FONT_SMALL.w * scale);
    if (fit >= 3) {
        s = s.substr(0, static_cast<size_t>(fit - 2)) + "..";
    } else {
        s = s.substr(0, static_cast<size_t>(fit > 0 ? fit : 1));
    }
    return s;
}

// 单字母键帽印大写（和 splitkey 一致）
std::string display_label(const char* label) {
    std::string s = label ? label : "";
    if (s.size() == 1 && s[0] >= 'a' && s[0] <= 'z') s[0] = static_cast<char>(s[0] - 'a' + 'A');
    return s;
}

int mod_state_of(const KeySpec& spec, const ModStates& mods) {
    if (spec.action.kind != ActionKind::Mod) return 0;
    if (spec.action.mod == MOD_SHIFT) return mods.shift;
    if (spec.action.mod == MOD_CTRL) return mods.ctrl;
    if (spec.action.mod == MOD_ALT) return mods.alt;
    if (spec.action.mod == MOD_WIN) return mods.win;
    return 0;
}

bool is_pressed(const std::vector<const Key*>& pressed, const Key& key) {
    for (const Key* p : pressed) {
        if (p == &key) return true;
    }
    return false;
}

// 键面图标：icons.h 里的 45x45 掩码。SVG 里 chevron 的墨迹偏向它指的方向，
// 这里反向挪几个像素，让视觉重心落在键中心；回退/设置图标本身居中，不用挪。
void draw_arrow_icon(Canvas& cv, Icon icon, int cx, int cy, uint32_t color) {
    static const int offset[6][2] = {
            {0, 3}, {0, -3}, {3, 0}, {-3, 0}, {0, 0}, {0, 0}};  // 上下左右/回退/设置
    const int i = static_cast<int>(icon) - 1;
    if (i < 0 || i > 5) return;
    blit_mask(cv, &ICON_BITS[i][0], ICON_PX, ICON_PX, ICON_STRIDE,
              cx - ICON_PX / 2 + offset[i][0], cy - ICON_PX / 2 + offset[i][1], color);
}

// 实心三角：apex_y 是尖、base_y 是底边，宽 2*half（滚轮条两端的箭头）
void fill_triangle(Canvas& cv, int cx, int apex_y, int base_y, int half, uint32_t color) {
    if (apex_y == base_y) return;
    const int step = base_y > apex_y ? 1 : -1;
    for (int y = apex_y; y != base_y; y += step) {
        const int h = half * std::abs(y - apex_y) / std::abs(base_y - apex_y);
        hline(cv, cx - h, cx + h + 1, y, color);
    }
}

// thick 像素粗的直线，只用在缩放按钮的图标上
void draw_line(Canvas& cv, int x0, int y0, int x1, int y1, int thick, uint32_t color) {
    const int dx = x1 - x0;
    const int dy = y1 - y0;
    const int steps = std::max(std::abs(dx), std::abs(dy));
    for (int i = 0; i <= steps; ++i) {
        const int x = x0 + (steps ? dx * i / steps : 0);
        const int y = y0 + (steps ? dy * i / steps : 0);
        for (int oy = 0; oy < thick; ++oy) hline(cv, x, x + thick, y + oy, color);
    }
}

// 触摸板：板面 + 滚轮条（箭头、刻度）+ 左上角放大/缩小按钮，照 TouchpadView.onDraw()
void render_touchpad(Canvas& cv, const Layout& layout) {
    const bool expanded = layout.pad_expanded();
    const Rect& pad = layout.pad();
    const uint32_t pad_color = expanded ? C_BLACK : C_PAD;
    const uint32_t hint = expanded ? C_EXPAND_HINT : C_TEXT;
    const uint32_t tick = expanded ? C_EXPAND_TICK : C_SUB;

    if (expanded) {  // 全屏板面必须画直角矩形：圆角会漏出四个角
        fill_round(cv, pad.x, pad.y, pad.x + pad.w, pad.y + pad.h, 0, pad_color);
    } else {
        fill_round(cv, pad.x, pad.y, pad.x + pad.w, pad.y + pad.h, PAD_RADIUS, pad_color);

        const Rect& wheel = layout.wheel();
        fill_round(cv, wheel.x, wheel.y, wheel.x + wheel.w, wheel.y + wheel.h, PAD_RADIUS,
                   C_WHEEL);
        const int cx = wheel.x + wheel.w / 2;
        const int bottom = wheel.y + wheel.h;
        fill_triangle(cv, cx, 24, 46, 13, hint);                    // 上箭头
        fill_triangle(cv, cx, bottom - 24, bottom - 46, 13, hint);  // 下箭头
        for (int y = static_cast<int>(bottom * 0.30f); y < static_cast<int>(bottom * 0.66f);
             y += 24) {
            hline(cv, cx - 15, cx + 15, y, tick);
            hline(cv, cx - 15, cx + 15, y + 1, tick);
            hline(cv, cx - 15, cx + 15, y + 2, tick);
        }
    }

    // 放大/缩小按钮：全屏态四角朝内（缩小回去），常态右下角朝外（放大）
    const Rect zb = layout.zoom_button();
    fill_round(cv, zb.x, zb.y, zb.x + zb.w, zb.y + zb.h, ZOOM_BG_RADIUS, C_FUNC);
    const int cx = zb.x + zb.w / 2;
    const int cy = zb.y + zb.h / 2;
    constexpr int T = 3;
    if (expanded) {
        draw_line(cv, cx - 11, cy - 11, cx - 4, cy - 4, T, hint);
        draw_line(cv, cx + 11, cy - 11, cx + 4, cy - 4, T, hint);
        draw_line(cv, cx - 11, cy + 11, cx - 4, cy + 4, T, hint);
        draw_line(cv, cx + 11, cy + 11, cx + 4, cy + 4, T, hint);
    } else {
        draw_line(cv, cx - 11, cy - 11, cx - 3, cy - 3, T, hint);
        draw_line(cv, cx - 11, cy - 11, cx - 11, cy - 5, T, hint);
        draw_line(cv, cx - 11, cy - 11, cx - 5, cy - 11, T, hint);
        draw_line(cv, cx + 11, cy + 11, cx + 3, cy + 3, T, hint);
        draw_line(cv, cx + 11, cy + 11, cx + 11, cy + 5, T, hint);
        draw_line(cv, cx + 11, cy + 11, cx + 5, cy + 11, T, hint);
    }
}

}  // namespace

void render_ui(Canvas& cv, const Layout& layout, const ModStates& mods,
               const std::vector<const Key*>& pressed) {
    const size_t pixels = static_cast<size_t>(cv.width) * cv.height;
    for (size_t i = 0; i < pixels; ++i) cv.pixels[i] = C_BG;

    render_touchpad(cv, layout);

    const bool shift_on = mods.shift > 0;

    for (const Key& k : layout.keys()) {
        const KeySpec& spec = *k.spec;
        if (spec.action.kind == ActionKind::None) continue;
        if (spec.label == nullptr && spec.icon == Icon::None) continue;

        const int state = mod_state_of(spec, mods);
        const bool down = is_pressed(pressed, k);
        const bool is_space = spec.action.kind == ActionKind::Char && spec.action.ch == ' ';
        const bool is_func = spec.funcLook || spec.action.kind == ActionKind::Key ||
                             spec.action.kind == ActionKind::Mod ||
                             spec.action.kind == ActionKind::Layer ||
                             spec.action.kind == ActionKind::Exit ||
                             spec.action.kind == ActionKind::PadToggle;

        uint32_t fill = C_KEY;
        if (state == 2) fill = C_LOCKED;
        else if (state == 1) fill = C_ARMED;
        else if (down) fill = C_DOWN;
        else if (is_func || is_space) fill = C_FUNC;

        fill_round(cv, k.x, k.y, k.x + k.w, k.y + k.h, RADIUS, lighten(fill, 0.22f));
        fill_round(cv, k.x + BORDER, k.y + BORDER, k.x + k.w - BORDER, k.y + k.h - BORDER,
                   RADIUS - BORDER, fill);

        const bool white = state > 0;
        uint32_t text_color = white ? C_WHITE : C_TEXT;

        if (is_space) {  // 空格键：中间一道横杠
            const int half = k.w * 12 / 100;
            const int bar_h = k.h * 6 / 100 > 4 ? k.h * 6 / 100 : 4;
            fill_round(cv, k.x + k.w / 2 - half, k.y + k.h / 2 - bar_h,
                       k.x + k.w / 2 + half, k.y + k.h / 2 + bar_h, bar_h / 2,
                       white ? C_WHITE : C_SUB);
            continue;
        }

        if (spec.icon != Icon::None) {  // 方向键：图标代替文字
            draw_arrow_icon(cv, spec.icon, k.x + k.w / 2, k.y + k.h / 2, text_color);
            continue;
        }

        const std::string label = display_label(spec.label);
        const int inner_w = k.w - 2 * BORDER - 6;

        if (spec.sub != nullptr) {
            // 副标签在上、主标签居中
            const std::string sub = spec.sub;
            const int sub_scale = pick_scale(FONT_SMALL, sub.c_str(), inner_w, k.h * SUB_TEXT_RATIO);
            const int main_h = static_cast<int>(k.h * MAIN_TEXT_RATIO);

            uint32_t sub_color;
            if (spec.subShift) {
                // 两个字符都印在键面上，谁生效谁亮
                sub_color = shift_on ? (white ? C_WHITE : C_TEXT) : (white ? C_DIM_WHITE : C_FAINT);
                text_color = shift_on ? (white ? C_DIM_WHITE : C_TEXT_FAINT)
                                      : (white ? C_WHITE : C_TEXT);
            } else {
                sub_color = white ? C_DIM_WHITE : C_SUB;
            }

            int main_scale = 0;
            const Font* main_font = &FONT_BIG;
            const std::string main = fit_label(label.c_str(), main_scale, main_font, inner_w, main_h);
            draw_text(cv, FONT_SMALL, sub.c_str(), k.x + k.w / 2, k.y + k.h * 8 / 100, sub_scale,
                      sub_color);
            draw_text(cv, *main_font, main.c_str(), k.x + k.w / 2,
                      k.y + k.h / 2 - main_font->h * main_scale / 2, main_scale, text_color);
        } else {
            int scale = 0;
            const Font* font = &FONT_BIG;
            const std::string text =
                    fit_label(label.c_str(), scale, font, inner_w,
                              static_cast<int>(k.h * MAIN_TEXT_RATIO));
            draw_text(cv, *font, text.c_str(), k.x + k.w / 2,
                      k.y + k.h / 2 - font->h * scale / 2, scale, text_color);
        }
    }
}

// 设置页：底色 + 标题 + 6 行参数（标签左、[-] 值 [+] 右）+ CLOSE。几何全在 settings.h。
void render_settings(Canvas& cv, const Params& params) {
    const size_t pixels = static_cast<size_t>(cv.width) * cv.height;
    for (size_t i = 0; i < pixels; ++i) cv.pixels[i] = C_BG;

    draw_text(cv, FONT_BIG, "设置", 24 + text_width(FONT_BIG, "设置", 2) / 2, 48, 2, C_TEXT);

    const Rect close = settings_close_rect(cv.width);
    fill_round(cv, close.x, close.y, close.x + close.w, close.y + close.h, RADIUS,
               lighten(C_FUNC, 0.22f));
    fill_round(cv, close.x + BORDER, close.y + BORDER, close.x + close.w - BORDER,
               close.y + close.h - BORDER, RADIUS - BORDER, C_FUNC);
    {
        int scale = 0;
        const Font* font = &FONT_BIG;
        const std::string t = fit_label("关闭", scale, font, close.w - 2 * BORDER - 6,
                                        close.h * 3 / 5);
        draw_text(cv, *font, t.c_str(), close.x + close.w / 2,
                  close.y + close.h / 2 - font->h * scale / 2, scale, C_TEXT);
    }

    for (int i = 0; i < setting_row_count(); ++i) {
        const SettingSpec& spec = setting_spec(i);
        const Rect row = settings_row_rect(i, cv.width, cv.height);
        fill_round(cv, row.x, row.y, row.x + row.w, row.y + row.h, RADIUS, lighten(C_KEY, 0.22f));
        fill_round(cv, row.x + BORDER, row.y + BORDER, row.x + row.w - BORDER,
                   row.y + row.h - BORDER, RADIUS - BORDER, C_KEY);

        // 标签左对齐（draw_text 是居中接口，先把中心算出来）
        {
            int scale = 0;
            const Font* font = &FONT_BIG;
            const std::string t = fit_label(spec.label, scale, font, row.w / 2, row.h * 3 / 5);
            draw_text(cv, *font, t.c_str(), row.x + 40 + text_width(*font, t.c_str(), scale) / 2,
                      row.y + row.h / 2 - font->h * scale / 2, scale, C_TEXT);
        }

        // 值居中画在 [-] 和 [+] 中间的空隙里（按钮 16px 间距，值区再往左留 200px）
        char buf[24];
        if (spec.is_bool) {
            std::snprintf(buf, sizeof buf, "%s", params_get(params, i) > 0.5f ? "开" : "关");
        } else if (i == 6 || i == 7) {  // 暗屏/熄屏：0 = 关，否则秒数
            const int sec = static_cast<int>(params_get(params, i));
            if (sec == 0) std::snprintf(buf, sizeof buf, "%s", "关");
            else std::snprintf(buf, sizeof buf, "%d秒", sec);
        } else if (i == 3 || i == 5) {
            std::snprintf(buf, sizeof buf, "%dms", static_cast<int>(params_get(params, i)));
        } else if (i == 2) {
            std::snprintf(buf, sizeof buf, "%gpx", params_get(params, i));
        } else {
            std::snprintf(buf, sizeof buf, "%.1fx", params_get(params, i));  // 1.0x 不是 1x
        }
        const Rect minus = settings_minus_rect(i, cv.width, cv.height);
        // 值右对齐贴着 [-] 左边留 24px，不要悬在大空档中间
        {
            int scale = 0;
            const Font* font = &FONT_BIG;
            const std::string t = fit_label(buf, scale, font, minus.x - 24 - 40, row.h * 3 / 5);
            draw_text(cv, *font, t.c_str(), minus.x - 24 - text_width(*font, t.c_str(), scale) / 2,
                      row.y + row.h / 2 - font->h * scale / 2, scale,
                      spec.is_bool && params_get(params, i) < 0.5f ? C_TEXT_FAINT : C_TEXT);
        }

        // [-] / [+]：功能键配色；字形放大到按钮的六成高并真正居中，
        // 否则 125px 的方钮里填个 12px 的小符号很难看
        const Rect plus = settings_plus_rect(i, cv.width, cv.height);
        for (int b = 0; b < 2; ++b) {
            const Rect& r = b == 0 ? minus : plus;
            fill_round(cv, r.x, r.y, r.x + r.w, r.y + r.h, RADIUS, lighten(C_FUNC, 0.22f));
            fill_round(cv, r.x + BORDER, r.y + BORDER, r.x + r.w - BORDER, r.y + r.h - BORDER,
                       RADIUS - BORDER, C_FUNC);
            const char* sym = b == 0 ? "-" : "+";
            int sym_scale = r.h / FONT_BIG.h;
            if (sym_scale > 3) sym_scale = 3;
            if (sym_scale < 1) sym_scale = 1;
            draw_text(cv, FONT_BIG, sym, r.x + r.w / 2,
                      r.y + (r.h - FONT_BIG.h * sym_scale) / 2, sym_scale, C_TEXT);
        }
    }
}
