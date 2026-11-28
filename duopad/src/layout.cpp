#include "layout.h"

#include <cmath>
#include <initializer_list>

#include "evdev.h"

namespace {

// ---- 视觉常量，与 splitkey KeyboardView 一致 ----
constexpr float PAD = 15.0f;        // 屏幕四周边距
constexpr float GAP = 11.0f;        // 键间距
constexpr float ROW_H = 1.13f;      // 键高 / 键宽
constexpr float BOTTOM = 10.0f;     // 键盘底边距
constexpr float LEFT_WIDTH = 1.4f;  // 左竖列宽（单位）

// 每行相对左边距的额外偏移（单位），只用来形成错列，别改算法
constexpr float ROW_OFFSET[] = {0.0f, 0.5f, 0.0f, 0.0f};

// ---- 触摸板常量，与 splitkey TouchpadView 一致（实测自 1280x960 的下屏）----
constexpr float PAD_LEFT = 165.0f;      // leftInset：左竖列右侧
constexpr float PAD_RIGHT = 1113.0f;    // padRight
constexpr float WHEEL_LEFT = 1123.0f;   // 滚轮条左/右
constexpr float WHEEL_RIGHT = 1265.0f;
constexpr float PAD_MARGIN = 9.0f;      // 板面上下边距
constexpr float ZOOM_SIZE = 52.0f;      // 左上角放大/缩小按钮
constexpr float ZOOM_PAD = 14.0f;       // 按钮距板面左上角的内边距

int px(float v) { return static_cast<int>(lroundf(v)); }

KeySpec ch(const char* label, const char* sub = nullptr, bool sub_shift = false,
           bool func_look = false) {
    return KeySpec{label, sub, 1.0f, Action{ActionKind::Char, label[0], 0, 0, 0}, func_look,
                   sub_shift};
}

KeySpec chw(const char* label, float weight) {
    return KeySpec{label, nullptr, weight, Action{ActionKind::Char, label[0], 0, 0, 0}, false,
                   false};
}

KeySpec key(const char* label, uint16_t code, float weight = 1.0f) {
    return KeySpec{label, nullptr, weight, Action{ActionKind::Key, 0, code, 0, 0}, true, false};
}

// 图标键：键面画 icons.h 里的掩码（点阵字没有箭头/回退符号），action 仍是普通键码
KeySpec arrow(Icon icon, uint16_t code, float weight = 1.0f) {
    KeySpec spec{nullptr, nullptr, weight, Action{ActionKind::Key, 0, code, 0, 0}, true, false};
    spec.icon = icon;
    return spec;
}

KeySpec mod(const char* label, uint8_t bit, float weight = 1.0f) {
    return KeySpec{label, nullptr, weight, Action{ActionKind::Mod, 0, 0, bit, 0}, true, false};
}

KeySpec layer(const char* label, uint8_t to, float weight) {
    return KeySpec{label, nullptr, weight, Action{ActionKind::Layer, 0, 0, 0, to}, true, false};
}

// 左竖列：splitkey 的 ✕ / ⚙ / ESC / TAB。点阵字只有 ASCII，标签用 X / PAD：
// ⚙ 在 Android 打开设置页，这里切「全屏触摸板」（本移植版的语义替代）。
const std::vector<KeySpec>& left_column() {
    static const std::vector<KeySpec> column = {
            // X 原本是“退出键盘”。启用后被误触就整块黑屏（游戏里没地方重现），先禁用。
            KeySpec{"X", nullptr, 1.0f, Action{ActionKind::None, 0, 0, 0, 0}, true, false},
            // PAD 原本切「全屏触摸板」。在 gamescope 下切换后两块 shm buffer 不同步，
            // 下屏会在「键盘 / 全屏触摸板」两张画面之间闪，先禁用动作，键留着（以后加长按再开）。
            KeySpec{"PAD", nullptr, 1.0f, Action{ActionKind::None, 0, 0, 0, 0}, true, false},
            key("ESC", EV_ESC), key("TAB", EV_TAB)};
    return column;
}

const std::vector<std::vector<KeySpec>>& rows_for(int layer_id) {
    // 字母层。字母行上方带数字副标签（subShift=false：那是长按直出，不随 shift 变）。
    static const std::vector<std::vector<KeySpec>> alpha = {
        {ch("q", "1"), ch("w", "2"), ch("e", "3"), ch("r", "4"), ch("t", "5"),
         ch("y", "6"), ch("u", "7"), ch("i", "8"), ch("o", "9"), ch("p", "0"),
         arrow(Icon::Backspace, EV_BACKSPACE, 1.4f)},

        {ch("a"), ch("s"), ch("d"), ch("f"), ch("g"), ch("h"), ch("j"), ch("k"), ch("l"),
         key("Enter", EV_ENTER, 2.0f)},

        {mod("Shift", MOD_SHIFT, 1.4f), ch("z"), ch("x"), ch("c"), ch("v"), ch("b"),
         ch("n"), ch("m"), ch(",", "<", true, true), arrow(Icon::Up, EV_UP),
         ch(".", ">", true, true)},

        {mod("Ctrl", MOD_CTRL, 1.4f), mod("Mod", MOD_WIN), mod("Alt", MOD_ALT),
         chw(" ", 4.33f), layer("&123", 1, 1.0f), arrow(Icon::Left, EV_LEFT),
         arrow(Icon::Down, EV_DOWN), arrow(Icon::Right, EV_RIGHT)},
    };

    // 符号层。Android 第三行末尾还有 ¥ … — • ° × ÷ 7 个键，uinput 只能发 keycode、
    // 点阵字也只有 ASCII，所以这 7 键没有移植，第三行只剩 SHIFT / ' / ~（3.4 单位）。
    static const std::vector<std::vector<KeySpec>> symbol = {
        {ch("1", "!", true), ch("2", "@", true), ch("3", "#", true), ch("4", "$", true),
         ch("5", "%", true), ch("6", "^", true), ch("7", "&", true), ch("8", "*", true),
         ch("9", "(", true), ch("0", ")", true), arrow(Icon::Backspace, EV_BACKSPACE, 1.4f)},

        {ch("-", "_", true), ch("=", "+", true), ch("[", "{", true), ch("]", "}", true),
         ch("\\", "|", true), ch(";", ":", true), ch(",", "<", true), ch(".", ">", true),
         ch("/", "?", true), key("Enter", EV_ENTER, 2.0f)},

        // 第三行与字母层一样把 ↑ 放在第 10 列（上面是 ↓）。Android 原本这里是
        // ¥ … — • ° × ÷ 7 个 Unicode 键，本移植只发 ASCII keycode，所以换成 ASCII 标点；
        // 中文模式下 fcitx 会把它们转成 ？！“”：（）——对应关系交给输入法。
        {mod("Shift", MOD_SHIFT, 1.4f), ch("'", "\"", true), ch("~", "`", true), ch("?"),
         ch("!"), ch("\""), ch(":"), ch("("), ch(")"), arrow(Icon::Up, EV_UP)},

        {mod("Ctrl", MOD_CTRL, 1.4f), mod("Mod", MOD_WIN), mod("Alt", MOD_ALT),
         chw(" ", 4.33f), layer("ABC", 0, 1.0f), arrow(Icon::Left, EV_LEFT),
         arrow(Icon::Down, EV_DOWN), arrow(Icon::Right, EV_RIGHT)},
    };

    return layer_id == 1 ? symbol : alpha;
}

}  // namespace

void Layout::set_layer(int layer_id) {
    layer_ = layer_id == 1 ? 1 : 0;
    if (width_ > 0 && height_ > 0) recompute(width_, height_);
}

void Layout::toggle_pad_expanded() {
    pad_expanded_ = !pad_expanded_;
    if (width_ > 0 && height_ > 0) recompute(width_, height_);
}

void Layout::recompute(int width, int height) {
    width_ = width;
    height_ = height;
    keys_.clear();
    if (width <= 0 || height <= 0) return;

    const std::vector<std::vector<KeySpec>>& rows = rows_for(layer_);
    const int row_count = static_cast<int>(rows.size());

    // 单位宽基准只取「铺满行」的最大权重，底行松动，不能反压其它行的键宽
    float max_units = 0.0f;
    int max_cols = 0;
    for (int ri = 0; ri < row_count; ++ri) {
        if (ri == row_count - 1) continue;
        float sum = 0.0f;
        for (const KeySpec& k : rows[ri]) sum += k.weight;
        if (sum > max_units) max_units = sum;
        if (static_cast<int>(rows[ri].size()) > max_cols) max_cols = static_cast<int>(rows[ri].size());
    }
    if (max_units <= 0.0f) {
        for (const KeySpec& k : rows[0]) max_units += k.weight;
        max_cols = static_cast<int>(rows[0].size());
    }
    // 主区最大行 11.4 单位 + 左列 1.4 = 总 12.8 单位，中间 10 个 GAP
    float unit_w = (width - PAD * 2 - GAP * (max_cols - 1)) / max_units;
    float key_h = unit_w * ROW_H;

    float total_h = row_count * key_h + (row_count - 1) * GAP;
    if (total_h > height) {  // 放不下就整体缩，不改比例
        key_h = (height - (row_count - 1) * GAP) / row_count;
        unit_w = key_h / ROW_H;
        total_h = static_cast<float>(row_count) * key_h + (row_count - 1) * GAP;
    }

    const float keyboard_top = height - BOTTOM - total_h;
    // 左竖列最下键（TAB）的底边：触摸板下沿、滚轮条下沿都对齐它
    const float left_bottom = keyboard_top - GAP;

    // ---- 触摸板：板面 + 右侧滚轮条（全屏态铺满整屏，键盘不画）----
    if (pad_expanded_) {
        pad_ = Rect{0, 0, width, height};
        wheel_ = Rect{};
        return;
    }
    pad_ = Rect{px(PAD_LEFT), px(PAD_MARGIN), px(PAD_RIGHT - PAD_LEFT),
                px(left_bottom - PAD_MARGIN)};
    wheel_ = Rect{px(WHEEL_LEFT), px(PAD_MARGIN), px(WHEEL_RIGHT - WHEEL_LEFT),
                  px(left_bottom - PAD_MARGIN)};

    // ---- 左竖列：X / SET / ESC / TAB，X 贴顶、TAB 底对齐 left_bottom，中间等分 ----
    const std::vector<KeySpec>& left = left_column();
    const int left_x0 = lroundf(PAD);
    const int left_x1 = lroundf(PAD + LEFT_WIDTH * unit_w);
    const float left_top = PAD;
    const float left_key_h =
            (left_bottom - left_top - GAP * (static_cast<float>(left.size()) - 1)) /
            static_cast<float>(left.size());
    for (size_t i = 0; i < left.size(); ++i) {
        const int y0 = lroundf(left_top + static_cast<float>(i) * (left_key_h + GAP));
        const int y1 = lroundf(left_top + static_cast<float>(i) * (left_key_h + GAP) + left_key_h);
        keys_.push_back(Key{&left[i], left_x0, y0, left_x1 - left_x0, y1 - y0});
    }

    // ---- 主区：四行，前几行左对齐铺满（带 ROW_OFFSET 错列），底行居中 ----
    const float full_w = max_units * unit_w + GAP * (max_cols - 1);
    float y = keyboard_top;
    for (int ri = 0; ri < row_count; ++ri) {
        const std::vector<KeySpec>& row = rows[ri];
        float row_units = 0.0f;
        for (const KeySpec& k : row) row_units += k.weight;
        const float row_w = row_units * unit_w + GAP * (static_cast<float>(row.size()) - 1);
        const bool last_row = (ri == row_count - 1);
        float x = last_row ? PAD + (full_w - row_w) / 2.0f : PAD;
        if (ri < static_cast<int>(sizeof(ROW_OFFSET) / sizeof(ROW_OFFSET[0]))) {
            x += ROW_OFFSET[ri] * unit_w;
        }
        const int y0 = lroundf(y);
        const int y1 = lroundf(y + key_h);
        for (const KeySpec& spec : row) {
            const int x0 = lroundf(x);
            const int x1 = lroundf(x + spec.weight * unit_w);
            keys_.push_back(Key{&spec, x0, y0, x1 - x0, y1 - y0});
            x += spec.weight * unit_w + GAP;
        }
        y += key_h + GAP;
    }
}

Rect Layout::zoom_button() const {
    // 全屏态板面贴屏幕左/上，按钮仍贴着板面左上角
    const int base_x = pad_expanded_ ? 0 : lroundf(PAD_LEFT);
    const int base_y = pad_expanded_ ? 0 : lroundf(PAD_MARGIN);
    return Rect{base_x + static_cast<int>(ZOOM_PAD), base_y + static_cast<int>(ZOOM_PAD),
                static_cast<int>(ZOOM_SIZE), static_cast<int>(ZOOM_SIZE)};
}

const Key* Layout::hit(float x, float y) const {
    for (const Key& k : keys_) {
        if (k.spec->action.kind == ActionKind::None) continue;
        if (x >= k.x && x < k.x + k.w && y >= k.y && y < k.y + k.h) return &k;
    }
    return nullptr;
}
