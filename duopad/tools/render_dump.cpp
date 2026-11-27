// 离屏渲染：把整块下屏（触摸板 + 键盘）画成 PPM，不开 compositor 就能看效果。
// 宿主编译（x86 也行，只用 src/font_maple.h 点阵字）：
//   clang++ -std=c++17 -O2 -Isrc tools/render_dump.cpp src/layout.cpp src/render.cpp -o /tmp/rd
//   /tmp/rd /tmp/kbd.ppm && convert /tmp/kbd.ppm /tmp/kbd.png
// 参数：out.ppm [s|k] [p]   s=符号层，k=打印键矩形，第 3 个参数 p=全屏触摸板
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

#include "layout.h"
#include "render.h"

namespace {

// 坐标都是 lroundf 出来的，允许 ±1px
bool near(int got, float want) { return std::fabs(static_cast<float>(got) - want) <= 1.0f; }

void expect(bool ok, const char* what, int got, float want) {
    if (!ok) std::fprintf(stderr, "FAIL %-28s got %d, want %.1f\n", what, got, want);
    assert(ok);
}

// 几何自检：KeyboardView.layout() 在 1280x960 下的确定值（unitW=100、keyH=113）。
// 数值来源：src/layout.cpp 的 recompute()，与 splitkey KeyboardView.java:198-265 一致。
void check_geometry(const Layout& layout) {
    const std::vector<Key>& keys = layout.keys();
    // 左列 4 键（X / PAD / ESC / TAB，浮在触摸板区左侧）+ 四行 11/10/11/8
    expect(keys.size() == 4 + 11 + 10 + 11 + 8, "键总数", static_cast<int>(keys.size()),
           4 + 11 + 10 + 11 + 8);

    // ---- 左列：x 15..155，四键垂直四等分，TAB 底边 = 键盘顶边 465 - GAP 11 = 454 ----
    const float left_top[4] = {15.0f, 127.5f, 240.0f, 352.5f};
    const float left_bottom[4] = {116.5f, 229.0f, 341.5f, 454.0f};
    for (int i = 0; i < 4; ++i) {
        const Key& k = keys[static_cast<size_t>(i)];
        expect(near(k.x, 15), "左列 x", k.x, 15);
        expect(near(k.x + k.w, 155), "左列右边缘", k.x + k.w, 155);
        expect(near(k.y, left_top[i]), "左列 y0", k.y, left_top[i]);
        expect(near(k.y + k.h, left_bottom[i]), "左列 y1", k.y + k.h, left_bottom[i]);
    }

    // ---- 四行：y 区间 / 行首 x / 右边缘 ----
    struct RowCheck {
        int first;    // 在 keys 里的起始下标
        int count;    // 键数
        float y0, y1;
        float x0, right;
    };
    const RowCheck rows[] = {
            {4, 11, 465, 578, 15, 1265},   // q..p + DEL
            {15, 10, 589, 702, 65, 1264},  // a..l + ENT（ROW_OFFSET 0.5 → x=65）
            {25, 11, 713, 826, 15, 1265},  // SHIFT + z..m + , ↑ .
            {36, 8, 837, 950, 15, 1265},   // 底行居中，rowW == fullW → x=PAD
    };
    for (const RowCheck& r : rows) {
        for (int i = 0; i < r.count; ++i) {
            const Key& k = keys[static_cast<size_t>(r.first + i)];
            expect(near(k.y, r.y0), "行顶 y", k.y, r.y0);
            expect(near(k.y + k.h, r.y1), "行底 y", k.y + k.h, r.y1);
        }
        const Key& first = keys[static_cast<size_t>(r.first)];
        const Key& last = keys[static_cast<size_t>(r.first + r.count - 1)];
        expect(near(first.x, r.x0), "行首 x", first.x, r.x0);
        expect(near(last.x + last.w, r.right), "行右边缘", last.x + last.w, r.right);
    }

    // ---- unitW=100 / keyH=113 / 12.8 单位满宽 1250 ----
    expect(near(keys[4].w, 100), "unitW(q 宽)", keys[4].w, 100);
    expect(near(keys[14].w, 140), "DEL = 1.4 单位", keys[14].w, 140);
    expect(near(keys[24].w, 200), "ENT = 2.0 单位", keys[24].w, 200);
    // ---- 底行：Ctrl 1.4 / Win / Alt / 空格 4.33 / &123 / ← ↓ →（都 1.0）----
    expect(near(keys[39].w, 433), "空格 = 4.33 单位", keys[39].w, 433);
    expect(near(keys[40].w, 100), "&123 = 1.0 单位", keys[40].w, 100);
    for (int i = 41; i < 44; ++i) {
        expect(near(keys[static_cast<size_t>(i)].w, 100), "方向键 = 1.0 单位",
               keys[static_cast<size_t>(i)].w, 100);
    }
    // 空格右边缘对齐 n 键右边缘（388+433 = 821 = 721+100）
    expect(near(keys[39].x + keys[39].w, keys[31].x + keys[31].w), "空格右边缘 = n 键右边缘",
           keys[39].x + keys[39].w, static_cast<float>(keys[31].x + keys[31].w));
    // &123 与上一行 m 对齐，三个方向键与上一行 , ↑ . 对齐
    expect(near(keys[40].x, keys[32].x), "&123 对齐 m", keys[40].x, static_cast<float>(keys[32].x));
    expect(near(keys[41].x, keys[33].x), "← 对齐 ,", keys[41].x, static_cast<float>(keys[33].x));

    // ---- 触摸板区 / 滚轮条 / 缩放按钮（下沿对齐 TAB 底边 454）----
    const Rect& pad = layout.pad();
    expect(near(pad.x, 165), "pad x", pad.x, 165);
    expect(near(pad.y, 9), "pad y", pad.y, 9);
    expect(near(pad.w, 948), "pad w", pad.w, 948);
    expect(near(pad.h, 445), "pad h", pad.h, 445);
    const Rect& wheel = layout.wheel();
    expect(near(wheel.x, 1123), "wheel x", wheel.x, 1123);
    expect(near(wheel.w, 142), "wheel w", wheel.w, 142);
    expect(near(wheel.h, 445), "wheel h", wheel.h, 445);
    const Rect zoom = layout.zoom_button();
    expect(near(zoom.x, 179), "zoom x", zoom.x, 179);
    expect(near(zoom.y, 23), "zoom y", zoom.y, 23);
    expect(near(zoom.w, 52), "zoom w", zoom.w, 52);
}

// 把实测值按「上表」的格式打出来，方便和 splitkey 截图逐行对
void print_geometry(const Layout& layout) {
    const std::vector<Key>& keys = layout.keys();
    const Key& base = keys[4];                       // q：unitW x keyH 的基准键
    const Key& last = keys.back();                   // 底行最后一个键
    std::fprintf(stderr, "unitW=%d keyH=%d keyboard_top=%d keyboard_bottom=%d fullW=%d\n", base.w,
                 base.h, base.y, last.y + last.h, keys[14].x + keys[14].w - 15);
    for (int i = 0; i < 4; ++i) {
        const Key& k = keys[static_cast<size_t>(i)];
        std::fprintf(stderr, "left[%d] %-4s x=%d..%d y=%d..%d\n", i, k.spec->label, k.x, k.x + k.w,
                     k.y, k.y + k.h);
    }
    const int starts[4] = {4, 15, 25, 36};
    const int counts[4] = {11, 10, 11, 8};
    for (int r = 0; r < 4; ++r) {
        const Key& a = keys[static_cast<size_t>(starts[r])];
        const Key& b = keys[static_cast<size_t>(starts[r] + counts[r] - 1)];
        std::fprintf(stderr, "row[%d] %d键 y=%d..%d x=%d right=%d\n", r, counts[r], a.y,
                     a.y + a.h, a.x, b.x + b.w);
    }
    std::fprintf(stderr, "pad x=%d y=%d w=%d h=%d\n", layout.pad().x, layout.pad().y,
                 layout.pad().w, layout.pad().h);
    std::fprintf(stderr, "wheel x=%d y=%d w=%d h=%d\n", layout.wheel().x, layout.wheel().y,
                 layout.wheel().w, layout.wheel().h);
}

}  // namespace

int main(int argc, char** argv) {
    const char* out = argc > 1 ? argv[1] : "/tmp/kbd.ppm";
    const int W = 1280, H = 960;

    Layout layout;
    layout.recompute(W, H);
    ModStates mods;
    std::vector<const Key*> pressed;
    // 第 2 个参数：s = 符号层，k = 打印每个键的矩形；第 3 个参数：p = 全屏触摸板
    const bool symbol = argc > 2 && argv[2][0] == 's';
    const bool printed = argc > 2 && argv[2][0] == 'k';
    const bool expanded = argc > 3 && argv[3][0] == 'p';
    if (symbol) layout.set_layer(1);
    if (expanded) layout.toggle_pad_expanded();
    if (printed) {
        for (const Key& k : layout.keys()) {
            if (!k.spec) continue;
            char buf[16];
            const char* label = k.spec->label;
            if (label == nullptr) {
                std::snprintf(buf, sizeof buf, "icon%d", static_cast<int>(k.spec->icon));
                label = buf;
            }
            std::fprintf(stderr, "%-6s x=%4d y=%4d w=%3d h=%3d\n", label, k.x, k.y, k.w, k.h);
        }
        print_geometry(layout);
    } else if (!symbol && !expanded) {
        check_geometry(layout);  // 字母层默认跑几何自检
        print_geometry(layout);
    }

    std::vector<uint32_t> px(static_cast<size_t>(W) * H, 0x00000000u);
    Canvas cv{px.data(), W, H};
    render_ui(cv, layout, mods, pressed);

    FILE* f = std::fopen(out, "wb");
    if (!f) {
        std::perror(out);
        return 1;
    }
    std::fprintf(f, "P6\n%d %d\n255\n", W, H);
    for (uint32_t p : px) {
        const unsigned char rgb[3] = {static_cast<unsigned char>(p >> 16),
                                      static_cast<unsigned char>(p >> 8),
                                      static_cast<unsigned char>(p)};
        std::fwrite(rgb, 1, 3, f);
    }
    std::fclose(f);
    std::fprintf(stderr, "wrote %s (%dx%d)\n", out, W, H);
    return 0;
}
