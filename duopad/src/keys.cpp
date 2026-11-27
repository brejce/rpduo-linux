#include "keys.h"

#include <cstdio>

void Keyboard::tap_mod(uint8_t mod) {
    int* state = nullptr;
    if (mod == MOD_SHIFT) state = &mods_.shift;
    else if (mod == MOD_CTRL) state = &mods_.ctrl;
    else if (mod == MOD_ALT) state = &mods_.alt;
    else if (mod == MOD_WIN) state = &mods_.win;
    if (!state) return;
    *state = (*state == 0) ? 1 : (*state == 1) ? 2 : 0;
    // 不需要通知设备：修饰键只在按下目标键的那一刻成对发送
}

void Keyboard::send_char(char c) {
    const input::AsciiKey k = input::ascii_to_key(c);
    if (k.code == 0) {
        std::fprintf(stderr, "duopad: 字符 %d 没有键码映射，忽略\n", static_cast<int>(c));
        return;
    }
    emit(k.code, held_mods() | (k.shift ? input::KMOD_SHIFT : 0));
    consume_armed();
}

void Keyboard::send_keycode(uint16_t code) {
    emit(code, held_mods());
    consume_armed();
}

void Keyboard::send_combo(uint16_t code, uint8_t extra_mods) {
    emit(code, static_cast<uint8_t>(held_mods() | extra_mods));
}

void Keyboard::emit(uint16_t code, uint8_t mods) { uinput_.tap(code, mods); }

// 三态里非 0 都算「按住」：armed 等下一个键，locked 一直有效
uint8_t Keyboard::held_mods() const {
    uint8_t bits = 0;
    if (mods_.shift > 0) bits |= input::KMOD_SHIFT;
    if (mods_.ctrl > 0) bits |= input::KMOD_CTRL;
    if (mods_.alt > 0) bits |= input::KMOD_ALT;
    if (mods_.win > 0) bits |= input::KMOD_WIN;
    return bits;
}

void Keyboard::consume_armed() {
    if (mods_.shift == 1) mods_.shift = 0;
    if (mods_.ctrl == 1) mods_.ctrl = 0;
    if (mods_.alt == 1) mods_.alt = 0;
    if (mods_.win == 1) mods_.win = 0;
}
