#!/usr/bin/env bash
# 把 Armada OS 镜像（.img.gz）写到 SD 卡。默认目标 /dev/mmcblk0（掌机上的 SD 槽）。
#
# 用法（在掌机上、用 sudo）：
#   sudo bash device-flash-armada-sd.sh --yes
#   sudo bash device-flash-armada-sd.sh --image ~/armada-20261109.img.gz --yes
#   sudo bash device-flash-armada-sd.sh --dry-run            # 只检查，不写
#
# 安全设计：
#   - 只接受 /dev/mmcblk*（绝不碰 sda = 系统盘），且目标不能有挂载/不能是根盘
#   - 目标容量必须 >= 镜像解压大小（gzip 文件尾部 isize，>4G 时按尾部 4G 取模，故用卡容量兜底）
#   - 写入前要求显式 --yes；写前再算一次解压流的 sha256，一边写一边校验（tee 旁路）
#   - 不格式化、不新建分区：镜像自带 GPT，原样写
set -euo pipefail

IMG=""
TARGET="/dev/mmcblk0"
ASSUME_YES=0
DRY_RUN=0
EXPECT_SHA="4fe837ddd0bd85a4c340f25f1fa150f46d82ae1e5b2f998436c0a5e6ba559bed"  # armada-20261109.img.gz 解压后的 img 的 sha256（不是 .gz 的 sha）
EXPECT_SIZE=30441209856  # armada-20261109.img.gz 解压后大小（字节）；卡容量必须明显大于它

usage() { sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0; }
die() { printf '\n\033[31m错误: %s\033[0m\n' "$*" >&2; exit 1; }
say() { printf '\033[36m> %s\033[0m\n' "$*"; }

while (( $# )); do
  case "$1" in
    --image) IMG="${2:?}"; shift ;;
    --target) TARGET="${2:?}"; shift ;;
    --expect-sha) EXPECT_SHA="${2:?}"; shift ;;
    --yes) ASSUME_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage ;;
    *) die "未知参数: $1" ;;
  esac; shift
done

if (( DRY_RUN == 0 )); then
  (( EUID == 0 )) || die "需要 root（sudo bash $0 ...）；只看计划可用 --dry-run（不需要 root）"
fi
[[ -n "$IMG" ]] || { IMG=$(ls -t "$HOME"/armada-*.img.gz /home/*/armada-*.img.gz 2>/dev/null | head -1 || true); }
[[ -n "$IMG" && -f "$IMG" ]] || die "找不到镜像（--image <file.img.gz>）"
[[ "$TARGET" == /dev/mmcblk* ]] || die "目标必须是 /dev/mmcblk*（沙盒保护：拒绝 $TARGET）"
[[ -b "$TARGET" ]] || die "目标不存在: $TARGET"
case "$TARGET" in /dev/mmcblk0) ;; *) say "注意：目标不是 /dev/mmcblk0，而是 $TARGET";; esac

say "镜像: $IMG ($(du -h "$IMG" | cut -f1))"
say "目标: $TARGET ($(lsblk -dno SIZE "$TARGET"))"
BASE=$(basename "$TARGET")
if lsblk -no MOUNTPOINT "$TARGET" | grep -q .; then die "$TARGET 或其分区正被挂载，先 umount"; fi
if findmnt -no SOURCE / 2>/dev/null | grep -q "$BASE"; then die "$TARGET 承载着根文件系统，拒绝写入"; fi

say "校验 gzip 完整性（约 1 分钟）…"
gzip -t "$IMG" || die "gzip 校验失败：$IMG 损坏或没下完"

size_h=$(lsblk -bdno SIZE "$TARGET")
say "镜像解压后约 $((EXPECT_SIZE/1024/1024/1024)) GiB；卡容量 ${size_h} B（$((size_h/1024/1024/1024)) GiB）"
(( size_h >= EXPECT_SIZE )) || die "卡容量不足：需要 ≥ $((EXPECT_SIZE/1024/1024/1024)) GiB，实际 $((size_h/1024/1024/1024)) GiB"

SIZE_FILE=$(mktemp)
trap 'rm -f "$SIZE_FILE"' EXIT
say "写入（边写边校验解压流 sha256；约 2–5 分钟，取决于卡速）…"
if (( DRY_RUN )); then
  say "dry-run：以下命令会执行，但不实际写盘"
  echo "  gzip -dc '$IMG' | tee >(sha256sum > $SIZE_FILE) | dd of=$TARGET bs=16M conv=fsync status=progress"
else
  (( ASSUME_YES )) || die "这是破坏性操作，需要 --yes 确认"
  gzip -dc "$IMG" | tee >(sha256sum > "$SIZE_FILE") | dd of="$TARGET" bs=16M conv=fsync status=progress 2>&1 | tail -3
  sync
  got=$(cut -d' ' -f1 "$SIZE_FILE")
  say "写入流 sha256: $got"
  if [[ -n "$EXPECT_SHA" ]]; then
    [[ "$got" == "$EXPECT_SHA" ]] || die "sha256 不符（期望 $EXPECT_SHA）—— 镜像或卡有问题，别开机"
    say "sha256 与期望一致 ✅"
  fi
  udevadm settle 2>/dev/null || true
  partprobe "$TARGET" 2>/dev/null || true
  sleep 1
  say "分区表（应为 Armada 的 MBR：p1 ESP 501M + p2 1G + p3 26.9G）："
  sfdisk -d "$TARGET" 2>/dev/null | grep -E "label|^/dev" | head -8 || true
  lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT "$TARGET" | head -10 || true
fi

cat <<'TIP'

下一步（在掌机上）：
  1) 关机，插 SD 卡，按住 音量− + 电源 进 OpenABL 菜单
  2) 选 device model = Retroid Pocket Duo；boot mode = Linux；Start
  3) 首次启动到 Armada 的初始化界面即成功（别选 install to internal，先只在 SD 上跑）
若进不去 ABL：确认卡插紧、卡是 64GB+ A2（UHS-I SDR104 可用）。
TIP
