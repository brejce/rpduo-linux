// 键盘布局：数据来自 splitkey 的 KeyboardLayout.java，几何算法来自 KeyboardView.layout()，
// 触摸板 / 滚轮条 / 缩放按钮的划分来自 TouchpadView.java。
#pragma once

#include <cstdint>
#include <vector>

// 粘滞修饰键的位。三态 0=off / 1=armed / 2=locked 由 Keyboard 维护。
enum : uint8_t { MOD_SHIFT = 1, MOD_CTRL = 2, MOD_ALT = 4, MOD_WIN = 8 };

// 键面图标（点阵字没有箭头，用 icons.h 里的 chevron 掩码）；无图标 = 画 label
enum class Icon : uint8_t { None, Up, Down, Left, Right, Backspace, Settings };

enum class ActionKind : uint8_t {
    None,
    Char,
    Key,
    Mod,
    Layer,
    Exit,
    PadToggle,  // ⚙（Android 打开设置页）：这里切「全屏触摸板」，本移植版的语义替代
    Settings,   // 打开设置页（可调参数都在那）
};

// 一个键的行为，只用到一个字段的几个变体。
struct Action {
    ActionKind kind = ActionKind::None;
    char ch = 0;        // Char：要打的字符
    uint16_t code = 0;  // Key：evdev 键码
    uint8_t mod = 0;    // Mod：MOD_*
    uint8_t layer = 0;  // Layer：目标层（0=字母 1=符号）
};

struct KeySpec {
    const char* label;  // ASCII 标签（点阵字只有 0x20-0x7E）；nullptr = 空位，不画不可点
    const char* sub;    // 副标签：字母键顶上的数字，或 shift 出来的字符
    float weight;       // 宽度，单位 1 = 基准键宽
    Action action;
    bool funcLook;  // 纯视觉：画成功能键浅底（, . / 那三键）
    bool subShift;  // 副标签是 shift 字符，随 shift 变色
    Icon icon = Icon::None;  // 有图标时画图标，label 可以不填
};

// 布局算完的键：屏幕像素矩形
struct Key {
    const KeySpec* spec;
    int x, y, w, h;
};

struct Rect {
    int x = 0, y = 0, w = 0, h = 0;
    bool contains(float px, float py) const {
        return px >= x && px < x + w && py >= y && py < y + h;
    }
};

class Layout {
public:
    void set_layer(int layer);
    int layer() const { return layer_; }
    void recompute(int width, int height);
    const std::vector<Key>& keys() const { return keys_; }
    // 命中测试，未命中返回 nullptr
    const Key* hit(float x, float y) const;

    // ---- 触摸板区 ----
    bool pad_expanded() const { return pad_expanded_; }
    void toggle_pad_expanded();
    const Rect& pad() const { return pad_; }      // 板面（手指在上面才走手势）
    const Rect& wheel() const { return wheel_; }  // 右侧滚轮条
    Rect zoom_button() const;                     // 左上角放大/缩小按钮
    bool in_zoom_button(float x, float y) const { return zoom_button().contains(x, y); }
    bool in_wheel(float x, float y) const { return !pad_expanded_ && wheel_.contains(x, y); }

private:
    int layer_ = 0;
    bool pad_expanded_ = false;
    int width_ = 0;
    int height_ = 0;
    std::vector<Key> keys_;
    Rect pad_;
    Rect wheel_;
};
