#include "input/uinput_kbd.h"

#include <linux/input-event-codes.h>

namespace input {
namespace {

// ASCII → Linux 键码（US 布局）。0 = 打不出来。原样保留 switch-ime-term 的表。
AsciiKey asciiToKey(char ch) {
    // 字母键码是 QWERTY 扫描码顺序，不是字母顺序（KEY_A=30, KEY_B=48, ...），
    // 所以必须查表，不能用 KEY_A + (ch - 'a')。
    static const uint16_t kAlpha[26] = {
            KEY_A, KEY_B, KEY_C, KEY_D, KEY_E, KEY_F, KEY_G, KEY_H, KEY_I, KEY_J, KEY_K,
            KEY_L, KEY_M, KEY_N, KEY_O, KEY_P, KEY_Q, KEY_R, KEY_S, KEY_T, KEY_U, KEY_V,
            KEY_W, KEY_X, KEY_Y, KEY_Z};
    if (ch >= 'a' && ch <= 'z') return {kAlpha[ch - 'a'], false};
    if (ch >= 'A' && ch <= 'Z') return {kAlpha[ch - 'A'], true};
    if (ch >= '1' && ch <= '9') return {static_cast<uint16_t>(KEY_1 + (ch - '1')), false};
    switch (ch) {
        case '0': return {KEY_0, false};
        case ' ': return {KEY_SPACE, false};
        case '\n': return {KEY_ENTER, false};
        case '\r': return {KEY_ENTER, false};
        case '\t': return {KEY_TAB, false};
        case '\x7f': return {KEY_BACKSPACE, false};
        case '-': return {KEY_MINUS, false};
        case '_': return {KEY_MINUS, true};
        case '=': return {KEY_EQUAL, false};
        case '+': return {KEY_EQUAL, true};
        case '[': return {KEY_LEFTBRACE, false};
        case '{': return {KEY_LEFTBRACE, true};
        case ']': return {KEY_RIGHTBRACE, false};
        case '}': return {KEY_RIGHTBRACE, true};
        case '\\': return {KEY_BACKSLASH, false};
        case '|': return {KEY_BACKSLASH, true};
        case ';': return {KEY_SEMICOLON, false};
        case ':': return {KEY_SEMICOLON, true};
        case '\'': return {KEY_APOSTROPHE, false};
        case '"': return {KEY_APOSTROPHE, true};
        case '`': return {KEY_GRAVE, false};
        case '~': return {KEY_GRAVE, true};
        case ',': return {KEY_COMMA, false};
        case '<': return {KEY_COMMA, true};
        case '.': return {KEY_DOT, false};
        case '>': return {KEY_DOT, true};
        case '/': return {KEY_SLASH, false};
        case '?': return {KEY_SLASH, true};
        case '!': return {KEY_1, true};
        case '@': return {KEY_2, true};
        case '#': return {KEY_3, true};
        case '$': return {KEY_4, true};
        case '%': return {KEY_5, true};
        case '^': return {KEY_6, true};
        case '&': return {KEY_7, true};
        case '*': return {KEY_8, true};
        case '(': return {KEY_9, true};
        case ')': return {KEY_0, true};
        default: return {};
    }
}

}  // namespace

AsciiKey ascii_to_key(char ch) { return asciiToKey(ch); }

void UinputKeyboard::tap(uint16_t code, uint8_t mods) {
    if (dev_ == nullptr || !dev_->ok() || code == 0) return;
    const uint16_t hold[] = {KEY_LEFTSHIFT, KEY_LEFTCTRL, KEY_LEFTALT, KEY_LEFTMETA};
    const uint8_t bits[] = {KMOD_SHIFT, KMOD_CTRL, KMOD_ALT, KMOD_WIN};
    for (int i = 0; i < 4; ++i) {
        if (mods & bits[i]) dev_->key(hold[i], 1);
    }
    dev_->key(code, 1);
    dev_->sync();
    dev_->key(code, 0);
    for (int i = 3; i >= 0; --i) {
        if (mods & bits[i]) dev_->key(hold[i], 0);
    }
    dev_->sync();
}

}  // namespace input
