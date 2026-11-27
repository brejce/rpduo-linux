#include "input/uinput_device.h"

#include <fcntl.h>
#include <linux/input-event-codes.h>
#include <linux/uinput.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace input {

bool UinputDevice::open(const char* name) {
    fd_ = ::open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (fd_ < 0) fd_ = ::open("/dev/input/uinput", O_WRONLY | O_NONBLOCK);
    if (fd_ < 0) {
        std::fprintf(stderr, "duopad: 打不开 /dev/uinput（权限？见 scripts/install-device.sh）\n");
        return false;
    }

    ::ioctl(fd_, UI_SET_EVBIT, EV_KEY);
    ::ioctl(fd_, UI_SET_EVBIT, EV_REL);
    ::ioctl(fd_, UI_SET_EVBIT, EV_SYN);
    // 键码全量：键盘的 ASCII 键码、修饰键，以及鼠标的 BTN_LEFT/RIGHT/MIDDLE 都在这一套里
    for (int k = 1; k < KEY_CNT; ++k) ::ioctl(fd_, UI_SET_KEYBIT, k);
    ::ioctl(fd_, UI_SET_RELBIT, REL_X);
    ::ioctl(fd_, UI_SET_RELBIT, REL_Y);
    ::ioctl(fd_, UI_SET_RELBIT, REL_WHEEL);
    ::ioctl(fd_, UI_SET_RELBIT, REL_HWHEEL);

    // 必须用 UI_DEV_SETUP：老的 uinput_user_dev 写法建出的设备 X 认得到但按键完全不生效
    uinput_setup us;
    std::memset(&us, 0, sizeof us);
    std::snprintf(us.name, UINPUT_MAX_NAME_SIZE, "%s", name);
    us.id.bustype = BUS_USB;
    us.id.vendor = 0x1209;  // 自定义
    us.id.product = 0x0001;
    us.id.version = 1;
    if (::ioctl(fd_, UI_DEV_SETUP, &us) < 0) {
        std::fprintf(stderr, "duopad: uinput UI_DEV_SETUP 失败: %s\n", std::strerror(errno));
        close();
        return false;
    }
    if (::ioctl(fd_, UI_DEV_CREATE) < 0) {
        std::fprintf(stderr, "duopad: uinput UI_DEV_CREATE 失败: %s\n", std::strerror(errno));
        close();
        return false;
    }
    // 等 udev → libinput → compositor 认到设备。太短会整串丢键（实测 120ms 不稳）
    const char* delay = std::getenv("DUOPAD_UINPUT_DELAY");
    ::usleep(delay ? std::atoi(delay) * 1000 : 500 * 1000);
    return true;
}

void UinputDevice::close() {
    if (fd_ >= 0) {
        ::ioctl(fd_, UI_DEV_DESTROY);
        ::close(fd_);
        fd_ = -1;
    }
}

void UinputDevice::key(uint16_t code, int value) {
    input_event ev;
    std::memset(&ev, 0, sizeof ev);
    ev.type = EV_KEY;
    ev.code = code;
    ev.value = value;
    (void)!::write(fd_, &ev, sizeof ev);
}

void UinputDevice::rel(uint16_t code, int value) {
    input_event ev;
    std::memset(&ev, 0, sizeof ev);
    ev.type = EV_REL;
    ev.code = code;
    ev.value = value;
    (void)!::write(fd_, &ev, sizeof ev);
}

void UinputDevice::sync() {
    input_event ev;
    std::memset(&ev, 0, sizeof ev);
    ev.type = EV_SYN;
    ev.code = SYN_REPORT;
    (void)!::write(fd_, &ev, sizeof ev);
}

}  // namespace input
