// 一个 uinput 设备同时声明键盘和鼠标能力：EV_KEY 位是全量键码，所以键盘按键和
// 鼠标按钮/滚轮都写在同一个 fd、同一个 /dev/input/eventX 上。
// 两台分开的设备会让 libinput 里出现两个指针/键盘，反而更麻烦。
#pragma once

#include <cstdint>

namespace input {

class UinputDevice {
public:
    ~UinputDevice() { close(); }

    bool open(const char* name = "duopad virtual input");
    void close();
    bool ok() const { return fd_ >= 0; }

    void key(uint16_t code, int value);  // EV_KEY
    void rel(uint16_t code, int value);  // EV_REL
    void sync();

private:
    int fd_ = -1;
};

}  // namespace input
