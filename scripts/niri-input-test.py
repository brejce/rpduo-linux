#!/usr/bin/env python3
import fcntl, os, struct, time, sys
UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_RELBIT = 0x40045564, 0x40045565, 0x40045566
fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
fcntl.ioctl(fd, UI_SET_EVBIT, 0x00); fcntl.ioctl(fd, UI_SET_EVBIT, 0x01); fcntl.ioctl(fd, UI_SET_EVBIT, 0x02)
fcntl.ioctl(fd, UI_SET_KEYBIT, 0x110)  # BTN_LEFT
fcntl.ioctl(fd, UI_SET_RELBIT, 0x00); fcntl.ioctl(fd, UI_SET_RELBIT, 0x01)
fcntl.ioctl(fd, 0x405c5503, struct.pack("<HHHH80sI", 0x03, 1, 1, 1, b"ptest-mouse", 0))
fcntl.ioctl(fd, 0x5501); time.sleep(0.8)
def ev(t,c,v): os.write(fd, struct.pack("<qqHHi", 0,0,t,c,v))
def rel(dx,dy,n):
    for _ in range(n): ev(2,0,dx); ev(2,1,dy); ev(0,0,0); time.sleep(0.03)
if sys.argv[1]=="home": rel(-600,-600,25)
elif sys.argv[1]=="sweepdown": rel(0,40,30)
elif sys.argv[1]=="tinydown": rel(0,3,30)
elif sys.argv[1]=="slide-x": rel(60,0,20)
time.sleep(0.3); fcntl.ioctl(fd, 0x5502); os.close(fd); print(sys.argv[1], "done")
