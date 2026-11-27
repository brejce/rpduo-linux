#!/usr/bin/env bash
# 在掌机上装 duopad 依赖的两样系统配置（要 root）：
#   1) udev 规则：/dev/uinput → GROUP="input" MODE="0660"（普通用户才打得开）
#   2) modules-load.d：开机就加载 uinput（否则 /dev/uinput 要等第一次 open 才出现）
#
# 用法（宿主机把整个 scripts/ 目录送过去，在掌机上跑）：
#   scp -r scripts alarm@<掌机IP>:/tmp/duopad-scripts
#   ssh alarm@<掌机IP> 'sudo /tmp/duopad-scripts/install-device.sh'
#   scp build/duopad alarm@<掌机IP>:/home/alarm/duopad/      # 二进制另拷
#
# 二进制放哪、怎么跑见 README 的「部署」一节。
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "需要 root：sudo $0" >&2
    exit 1
fi

here="$(cd "$(dirname "$0")" && pwd)"
target_user="${SUDO_USER:-alarm}"

install -Dm644 "$here/99-duopad-uinput.rules" /etc/udev/rules.d/99-duopad-uinput.rules
install -Dm644 "$here/uinput.conf" /etc/modules-load.d/uinput.conf

modprobe uinput
udevadm control --reload-rules
udevadm trigger --name-match=/dev/uinput 2>/dev/null || udevadm trigger

if [ ! -e /dev/uinput ]; then
    echo "!! /dev/uinput 还是不存在：内核是不是没编 misc/uinput？" >&2
    exit 1
fi
ls -l /dev/uinput

# 跑 duopad 的用户要能打开 /dev/uinput（group input）
if ! id -nG "$target_user" | tr ' ' '\n' | grep -qx input; then
    usermod -aG input "$target_user"
    echo "已把 $target_user 加进 input 组：需要重新登录（或 reboot）才生效"
fi

cat <<'EOF'

装好了。接下来（在宿主机上）：
  scp build/duopad alarm@<掌机IP>:/home/alarm/duopad/
然后在掌机上：
  cd /home/alarm/duopad && chmod +x duopad
  WAYLAND_DISPLAY=wayland-1 ./duopad
字体在 /usr/share/fonts/maple/MapleMono-NF-CN-Regular.ttf，缺了会退回内嵌点阵字（只有 ASCII）。
EOF
