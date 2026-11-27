// uinput 键盘：把按键打到"当前焦点程序"，本程序不需要知道对方是谁，
// 也不需要 compositor 支持任何虚拟键盘协议。
// 设备由 input::UinputDevice 统一创建（同一台设备也带鼠标能力），这里只管按键序列。
// 移植自 switch-ime-term/src/input/uinput_kbd.{h,cpp}，去掉了终端专用的 typeBytes()。
#pragma once

#include <cstdint>

#include "input/uinput_device.h"

namespace input {

// 修饰键位：修饰键在目标键的前后成对按下/抬起
enum : uint8_t { KMOD_SHIFT = 1, KMOD_CTRL = 2, KMOD_ALT = 4, KMOD_WIN = 8 };

// 字符 → (evdev 键码, 是否需要 shift)。查不到返回 code=0。
struct AsciiKey {
    uint16_t code = 0;
    bool shift = false;
};
AsciiKey ascii_to_key(char ch);

class UinputKeyboard {
public:
    explicit UinputKeyboard(UinputDevice& device) : dev_(&device) {}

    // 一次完整按键：按 mods 里的修饰键 → code 按下 → 抬起 → 松开修饰键
    void tap(uint16_t code, uint8_t mods);

private:
    UinputDevice* dev_;
};

}  // namespace input
