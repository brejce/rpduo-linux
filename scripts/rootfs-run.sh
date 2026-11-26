#!/usr/bin/env bash
# 在宿主上以 root(0:0) 身份跑 rootfs 里的 aarch64 命令，用于给离线 rootfs 装包
# 用法: scripts/rootfs-run.sh <命令> [参数...]
#        scripts/rootfs-run.sh pacman -S --noconfirm niri
#        scripts/rootfs-run.sh bash -c 'echo hi'
# 原理: fakeroot 提供 uid=0 假象(pacman 要它)，qemu-aarch64 -L 提供 aarch64 动态链接器，
#       pacman -r 让它把 rootfs 当 / 而不是宿主 /。
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
R="$ROOT/rootfs"
export QEMU_LD_PREFIX="$R"
export LD_LIBRARY_PATH=/usr/lib/libfakeroot

# pacman 的 -r 由调用方显式传；其它命令直接 chroot 语义执行
exec fakeroot -- qemu-aarch64 -U LD_PRELOAD -L "$R" "$R/usr/bin/env" -i \
  PATH=/usr/bin:/usr/sbin:/bin:/sbin \
  HOME=/root TERM=xterm \
  "$@"
