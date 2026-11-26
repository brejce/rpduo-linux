#!/usr/bin/env bash
# 打 Retroid Pocket Duo 的 Arch Linux ARM 可启动镜像（MBR + FAT32 boot + ext4 root）
# 只生成镜像文件，不碰设备。
# 用法: bash scripts/make-image.sh [输出镜像路径] [root 分区 MiB]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/downloads/rpduo-arch-$(date +%Y%m%d).img}"
ROOT_MIB="${2:-12288}"
BOOT_MIB=512

R="$ROOT/rootfs"
K="$ROOT/kernel/arch/arm64/boot"
DTB="$K/dts/qcom/eliza-retroidpocket-rpduo.dtb"
say() { printf '\n== %s ==\n' "$*"; }

[ -s "$R/etc/os-release" ] || { echo "❌ rootfs/etc/os-release 缺失或为空（tarball 必须 fakeroot 解包）"; exit 1; }
[ -f "$K/Image.gz" ] || { echo "❌ 缺 $K/Image.gz"; exit 1; }
[ -f "$DTB" ] || { echo "❌ 缺 $DTB"; exit 1; }
command -v mke2fs mkfs.vfat mcopy sfdisk >/dev/null || { echo "❌ 缺 e2fsprogs/dosfstools/util-linux"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

say "1. 内核 + DTB"
# header v0 的 bootimg 会静默丢弃 --dtb；BLS 路径下 devicetree 行是独立的，不用追加。
# 同时保留追加版 Image.gz 供万一要走 bootimg 时使用。
cat "$K/Image.gz" "$DTB" > "$WORK/Image.gz.dtb"

say "2. boot 分区树（标准 BLS，OpenABL 原生支持）"
mkdir -p "$WORK/boot/loader/entries"
printf 'timeout 3\neditor no\ndefault arch.conf\n' > "$WORK/boot/loader/loader.conf"
# MBR 没有 PARTLABEL，只能用文件系统卷标
printf 'title Arch Linux ARM (Retroid Pocket Duo)\nlinux /Image.gz\ndevicetree /rpduo.dtb\noptions root=LABEL=archroot rootwait rw quiet loglevel=3 console=tty0 allow_mismatched_32bit_el0\n' \
  > "$WORK/boot/loader/entries/arch.conf"
cp "$WORK/Image.gz.dtb" "$WORK/boot/Image.gz"
cp "$DTB" "$WORK/boot/rpduo.dtb"

say "3. 分区文件（boot ${BOOT_MIB}M / root ${ROOT_MIB}M）"
mkfs.vfat -F 32 -n BOOT -C "$WORK/boot.img" $((BOOT_MIB*1024)) >/dev/null
mcopy -i "$WORK/boot.img" -s "$WORK/boot/loader" "$WORK/boot/Image.gz" "$WORK/boot/rpduo.dtb" "::/"

# mke2fs -d 直接由目录填充，无需 loop 挂载。必须走 fakeroot 才能让属主落成 root:root。
fakeroot -- mke2fs -q -t ext4 -L archroot -m 1 -d "$R" "$WORK/root.img" $((ROOT_MIB*1024))

say "4. 拼装 MBR 镜像"
BOOT_SECT=$((BOOT_MIB*1024*1024/512))
ROOT_SECT=$((ROOT_MIB*1024*1024/512))
TOTAL=$(( (2048 + BOOT_SECT + ROOT_SECT) * 512 ))
truncate -s "$TOTAL" "$OUT"
sfdisk "$OUT" >/dev/null <<EOF
label: dos
unit: sectors
start=2048, size=$BOOT_SECT, type=c, bootable
start=$((2048 + BOOT_SECT)), size=$ROOT_SECT, type=83
EOF
dd if="$WORK/boot.img" of="$OUT" bs=512 seek=2048            conv=notrunc status=none
dd if="$WORK/root.img" of="$OUT" bs=512 seek=$((2048+BOOT_SECT)) conv=notrunc status=none

say "完成"
ls -lh "$OUT"
sfdisk -l "$OUT"
sha256sum "$OUT" | tee "$OUT.sha256"
