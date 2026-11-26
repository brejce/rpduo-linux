#!/usr/bin/env python3
"""手柄验收：读 /dev/input/event2，30 秒内按下/推杆都打印出来。
用法：python3 ~/rpduo-scripts/gamepad-watch.py   （然后照提示按）
"""
import os, struct, select, time, sys

NAMES = {0x130: "A", 0x131: "B", 0x132: "C", 0x133: "X", 0x134: "Y", 0x135: "Z",
         0x136: "L1", 0x137: "R1", 0x138: "L2", 0x139: "R2", 0x13a: "Select",
         0x13b: "Start", 0x13c: "Home", 0x13d: "L3", 0x13e: "R3",
         0x116: "K0x116", 0x220: "K0x220", 0x221: "K0x221",
         0x72: "Vol-", 0x73: "Vol+", 0x74: "Power"}
AXES = {0: "X", 1: "Y", 2: "Z(扳机)", 3: "RX", 4: "RY", 5: "RZ(扳机)"}

fd = os.open("/dev/input/event2", os.O_RDONLY)
print("30 秒内请依次按：A B X Y、L1 R1、L2 R2、十字键四向、Start Select Home、"
      "左右摇杆各推到底（左摇杆 X/Y，右摇杆 RX/RY）…\n", flush=True)
seen, axmax = set(), {}
end = time.time() + 30
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.5)
    if not r:
        continue
    data = os.read(fd, 24 * 16)
    for i in range(0, len(data) - 23, 24):
        _, _, typ, code, val = struct.unpack("qqHHi", data[i:i + 24])
        if typ == 1:
            n = NAMES.get(code, "KEY_0x%x" % code)
            print("  按键 %-10s %s" % (n, "按下" if val else "松开"), flush=True)
            seen.add(n)
        elif typ == 3:
            n = AXES.get(code, "ABS_0x%x" % code)
            axmax[n] = max(axmax.get(n, 0), abs(val))
print("\n=== 30s 结果 ===")
print("按到的键:", ", ".join(sorted(seen)) if seen else "（一个都没按到 → 要么没按，要么 event2 不通）")
print("轴峰值绝对值:", axmax if axmax else "（没推杆）")
