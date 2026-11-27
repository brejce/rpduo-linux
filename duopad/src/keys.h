// 按键注入：uinput 模拟真键盘 + 粘滞修饰键三态。
#pragma once

#include <cstdint>

#include "evdev.h"
#include "input/uinput_kbd.h"
#include "layout.h"

// 修饰键三态：0=off 1=armed（一次性）2=locked（锁定）
struct ModStates {
    int shift = 0;
    int ctrl = 0;
    int alt = 0;
    int win = 0;
};

class Keyboard {
public:
    explicit Keyboard(input::UinputDevice& device) : uinput_(device) {}
    // 点一次 armed，再点 locked，再点 off
    void tap_mod(uint8_t mod);
    void send_char(char c);
    void send_keycode(uint16_t code);
    // 额外按住的修饰键（三指横扫 → Alt+Tab），和粘滞状态叠加
    void send_combo(uint16_t code, uint8_t extra_mods);
    const ModStates& mods() const { return mods_; }

private:
    // 修饰键在目标键前后成对 send，设备侧不留状态
    void emit(uint16_t code, uint8_t mods);
    uint8_t held_mods() const;
    void consume_armed();

    input::UinputKeyboard uinput_;
    ModStates mods_;
};
