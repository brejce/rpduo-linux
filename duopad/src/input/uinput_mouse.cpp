#include "input/uinput_mouse.h"

#include <linux/input-event-codes.h>

namespace input {

void UinputMouse::press(uint16_t button) {
    if (dev_ == nullptr || !dev_->ok()) return;
    dev_->key(button, 1);
    dev_->sync();
}

void UinputMouse::release(uint16_t button) {
    if (dev_ == nullptr || !dev_->ok()) return;
    dev_->key(button, 0);
    dev_->sync();
}

void UinputMouse::click(uint16_t button) {
    press(button);
    release(button);
}

void UinputMouse::move(int dx, int dy) {
    if (dev_ == nullptr || !dev_->ok()) return;
    if (dx == 0 && dy == 0) return;  // 零位移也要发 SYN 的话，宿主的指针事件循环每帧白醒一次
    if (dx != 0) dev_->rel(REL_X, dx);
    if (dy != 0) dev_->rel(REL_Y, dy);
    dev_->sync();
}

void UinputMouse::scroll(int steps) {
    if (dev_ == nullptr || !dev_->ok() || steps == 0) return;
    dev_->rel(REL_WHEEL, steps);
    dev_->sync();
}

void UinputMouse::scroll_h(int steps) {
    if (dev_ == nullptr || !dev_->ok() || steps == 0) return;
    dev_->rel(REL_HWHEEL, steps);
    dev_->sync();
}

}  // namespace input
