#!/usr/bin/env bash
# 给 rootfs 装 "niri + dms 运行环境"（不预装合成器配置，只保证能跑起来）
# 用法: bash scripts/setup-desktop.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
R="$ROOT/rootfs"
DMS_TAR="${DMS_TAR:-/tmp/dms-full-arm64.tar.gz}"
say() { printf '\n== %s ==\n' "$*"; }

PAC() { fakeroot -- qemu-aarch64 -L "$R" "$R/usr/bin/pacman" -r "$R" "$@"; }
# 装包后 hook 里的 chroot 在 qemu 下必然失败，属无害噪音，统一滤掉
filter() { grep -vE '无法更改根目录|未能被正确执行|libfakeroot.so.*ignored'; }

say "0. 前置检查"
[ -s "$R/etc/os-release" ] || { echo "❌ rootfs 不完整"; exit 1; }
grep -q 'SigLevel = Never' "$R/etc/pacman.conf" || {
  echo "⚠️  构建期需要 SigLevel = Never（无 chroot 时 pacman-key 不可用）"
  sed -i 's/^SigLevel.*/SigLevel = Never/' "$R/etc/pacman.conf"
}
say "1. 完整升级（rootfs 是 11月快照，源已前进，必须先升级否则 openssl 冲突）"
PAC -Su --noconfirm 2>&1 | filter | tail -5

say "2. 装桌面运行环境"
# 分组说明：
#  合成器      niri（官方 extra 有 26.04）
#  外壳框架    quickshell（dms 的 QML 运行时，官方 extra 有 0.3.2）
#  会话/输入   seatd greetd
#  音视频      pipewire pipewire-pulse wireplumber alsa-ucm-conf
#  门户/权限   xdg-desktop-portal(-wlr) polkit accountsservice
#  网络蓝牙    networkmanager bluez bluez-utils
#  诊断        mesa-utils vulkan-tools
PAC -S --noconfirm --needed \
  niri quickshell seatd greetd \
  pipewire pipewire-pulse wireplumber alsa-ucm-conf alsa-utils \
  xdg-desktop-portal xdg-desktop-portal-wlr \
  polkit accountsservice \
  networkmanager bluez bluez-utils \
  mesa-utils vulkan-tools \
  noto-fonts ttf-dejavu fontconfig \
  nano vim less htop curl git 2>&1 | filter | tail -12

quit() { fakeroot -- qemu-aarch64 -L "$R" "$R/usr/bin/env" -i PATH=/usr/bin:/usr/sbin "$@"; }

say "3. 装 dms（dux shell，预编译静态 arm64 二进制）"
if [ -f "$DMS_TAR" ]; then
  T=$(mktemp -d); tar xzf "$DMS_TAR" -C "$T"
  install -Dm755 "$T/bin/dms"           "$R/usr/local/bin/dms"
  install -Dm755 "$T/bin/dms-distropkg" "$R/usr/local/bin/dms-distropkg"
  install -Dm644 "$T/completions/completion.bash" "$R/usr/share/bash-completion/completions/dms" 2>/dev/null
  mkdir -p "$R/usr/share/dms"
  cp -r "$T/dms/." "$R/usr/share/dms/"
  echo "✅ dms $(cat "$T/dms/VERSION" 2>/dev/null) → /usr/local/bin/dms"
  rm -rf "$T"
else
  echo "⚠️  没有 $DMS_TAR，跳过 dms（可从 https://github.com/duxlabs-dev/dux-shell/releases 取 dms-full-arm64.tar.gz）"
fi

say "4. 启用服务"
for s in NetworkManager bluetooth seatd; do
  chroot_ln() { mkdir -p "$R/etc/systemd/system/$1.wants"; ln -sf "/usr/lib/systemd/system/$2.service" "$R/etc/systemd/system/$1.wants/$2.service"; }
  case $s in
    NetworkManager) chroot_ln multi-user NetworkManager ;;
    bluetooth)      chroot_ln multi-user bluetooth ;;
    seatd)          chroot_ln multi-user seatd ;;
  esac
  echo "  $s enabled"
done

say "5. rootfs 基本项"
ln -sf /usr/share/zoneinfo/Asia/Shanghai "$R/etc/localtime" 2>/dev/null
echo "rpduo" > "$R/etc/hostname"
cat > "$R/etc/fstab" <<'EOF'
# <file system> <dir> <type> <options> <dump> <pass>
LABEL=archroot  /  ext4  rw,relatime  0 1
EOF
# alarm 用户需要密码才能登录；设一个初始密码方便首启
if [ -x "$R/usr/bin/chpasswd" ]; then
  echo 'alarm:alarm' | fakeroot -- qemu-aarch64 -L "$R" "$R/usr/bin/chpasswd" -R "$R" 2>/dev/null && echo "  alarm 密码: alarm"
fi

say "6. 校验"
for f in usr/bin/niri usr/bin/quickshell usr/bin/qs usr/local/bin/dms usr/lib/libvulkan_freedreno.so usr/lib/dri/msm_dri.so usr/lib/gbm/dri_gbm.so; do
  [ -e "$R/$f" ] && printf '  ✅ %s\n' "$f" || printf '  ❌ %s\n' "$f"
done
echo "rootfs 大小: $(du -sh "$R" | cut -f1)"
