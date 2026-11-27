// uinput 鼠标：相对移动 + 左右中键 + 滚轮。等于"又插了一台鼠标"，
// 和真鼠标叠加、谁动谁赢——不做仲裁、不碰指针绝对位置。
// 设备由 input::UinputDevice 统一创建（同一台设备也带键盘能力）。
// 移植自 switch-ime-term/src/input/uinput_mouse.{h,cpp}，加了滚轮（REL_WHEEL / REL_HWHEEL）。
#pragma once

#include <cstdint>

#include "input/uinput_device.h"

namespace input {

class UinputMouse {
public:
    explicit UinputMouse(UinputDevice& device) : dev_(&device) {}

    void click(uint16_t button);  // 按一下再松开：BTN_LEFT / BTN_RIGHT / BTN_MIDDLE
    // 真正按住/松开。必须成对：双击拖动靠左键保持按下 + 光标位移实现
    void press(uint16_t button);
    void release(uint16_t button);
    void move(int dx, int dy);  // 相对位移（px）；(0,0) 不发事件
    void scroll(int steps);     // 垂直滚轮，正 = 向上
    void scroll_h(int steps);   // 水平滚轮，正 = 向右

private:
    UinputDevice* dev_;
};

}  // namespace input
