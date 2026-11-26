#!/bin/sh
# 控制台准备：UTF-8 模式 + 合适背光（默认全亮 4095 太刺眼）
echo 1 > /sys/module/vt/parameters/default_utf8 2>/dev/null || true
for t in /dev/tty1 /dev/tty2 /dev/tty3; do
    [ -w "$t" ] && printf '\033%%G' > "$t" 2>/dev/null || true
done
for b in ae94000.dsi.0 ae96000.dsi.0; do
    f=/sys/class/backlight/$b/brightness
    m=/sys/class/backlight/$b/max_brightness
    [ -w "$f" ] && echo $(( $(cat $m) * 45 / 100 )) > "$f" 2>/dev/null || true
done
