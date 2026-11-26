#!/usr/bin/env python3
import fcntl, os, struct, time
UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_RELBIT = 0x40045564, 0x40045565, 0x40045566
UI_DEV_CREATE, UI_DEV_DESTROY = 0x5501, 0x5502
BUS_USB, EV_SYN, EV_REL = 0x03, 0x00, 0x02
REL_X, REL_Y = 0x00, 0x01
fd = os.open('/dev/uinput', os.O_WRONLY | os.O_NONBLOCK)
fcntl.ioctl(fd, UI_SET_EVBIT, EV_REL)
fcntl.ioctl(fd, UI_SET_EVBIT, 0x01)  # EV_KEY
fcntl.ioctl(fd, UI_SET_KEYBIT, 0x110)  # BTN_LEFT: 没有按键 libinput 不认成指针设备
fcntl.ioctl(fd, UI_SET_RELBIT, REL_X)
fcntl.ioctl(fd, UI_SET_RELBIT, REL_Y)
# struct uinput_setup: input_id(4x u16) + name[80] + ff_effects_max(u32)
fcntl.ioctl(fd, 0x405c5503, struct.pack("<HHHH80sI", BUS_USB, 1, 1, 1, b"cursor-home", 0))  # UI_DEV_SETUP
fcntl.ioctl(fd, UI_DEV_CREATE)
time.sleep(0.6)
def ev(t, c, v): os.write(fd, struct.pack('<qqHHi', 0, 0, t, c, v))
for _ in range(25):
    ev(EV_REL, REL_X, -600); ev(EV_REL, REL_Y, -600); ev(EV_SYN, 0, 0)
    time.sleep(0.02)
time.sleep(0.3)
fcntl.ioctl(fd, UI_DEV_DESTROY)
os.close(fd)
print("光标已推到左上角（DSI-1）")
