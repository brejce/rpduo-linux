#!/usr/bin/env bash
# esp-mount.sh —— 挂载 Retroid Pocket Duo 的 ESP（vfat，256MiB）到 /mnt/rpduo-esp。
#
# 用法:
#   ./scripts/esp-mount.sh              # 默认 --dry-run：只读探测环境 + 打印计划
#   sudo ./scripts/esp-mount.sh         # 只读挂载（默认 ro）
#   sudo ./scripts/esp-mount.sh --rw    # 读写挂载（esp-update.sh 需要）
#   sudo ./scripts/esp-mount.sh --umount
#   ./scripts/esp-mount.sh --help
#
# 设计要点 / 踩过的坑:
#   - 真机上 ESP 就是 /dev/loop0p1（root 所在的 loop 镜像的第 1 分区，256MiB vfat，offset 1MiB）。
#     /dev/loop0 由启动流程建好，通常不用自己 losetup；只有 loop0p1 不在时才拿 /dev/sda17
#     （disk 模式）建 loop：必须 `losetup -P --sector-size 512`，否则分区表按 2048 扇区解析会错位。
#   - /dev/loop0p1 权限是 root:disk 660 → 挂载/写入必须 root（本脚本会检查 id -u）。
#   - /boot 里也有一份 Image.gz，但那是 root 分区里的**陈旧副本**（比 ESP 里的旧），不要写它、不要拿来启动。
#   - 幂等：已按预期挂载就只报告；重复跑不会重复 mount（mount 同一设备两次会叠挂载点）。
#   - 机型 guard：真跑会校验 device-tree model 含 retroid，防止在宿主机上误挂宿主分区
#     （宿主没有 /dev/loop0p1，但万一有，会误伤）。确认是目标机可加 --force。
#
# 退出码: 0 = dry-run 完成 / 已挂载；1 = 非 root、找不到 ESP、挂载失败。
set -euo pipefail

MNT="${RPUO_ESP_MNT:-/mnt/rpduo-esp}"
ESP_PART=/dev/loop0p1
LOOPDEV=/dev/loop0
SD_DISK=/dev/sda17
SSH_HINT="ssh rpduo"

DRY=1
RW=0
DO_UMOUNT=0
FORCE=0

usage() {
  cat <<'EOF'
esp-mount.sh —— 挂载/卸载 rpduo 的 ESP（vfat, 256MiB）

用法:
  ./scripts/esp-mount.sh [选项]

选项:
  --dry-run        只读探测 + 打印计划（默认，不需要 root）
  --yes            真的执行挂载/卸载（默认只 dry-run 打印计划）
  --rw             读写挂载（默认只读；esp-update.sh 需要 rw）
  --umount         卸载（已挂载时）
  --mnt PATH       挂载点（默认 /mnt/rpduo-esp，也可用 RPUO_ESP_MNT）
  --force          跳过机型 guard（确定这是掌机时用）
  -h, --help       显示本帮助

逻辑:
  1) 校验 device-tree model 含 retroid（--force 可跳过）
  2) 找 ESP：优先 /dev/loop0p1；没有才用 /dev/sda17 建 loop
     （losetup -P --sector-size 512，随后等 /dev/loop0p1 出现）
  3) 已挂载: 只读挂载 + --rw → remount,rw；否则只报告
  4) 未挂载: mount -o ro|rw ESP MNT，挂完列 ESP 根目录关键文件

ESP 内容（真机实测）:
  /Image.gz 17344435B   /rpduo.dtb 96483B   /initramfs-linux.img 22184299B
  /loader/loader.conf（timeout 3 / editor no / default arch.conf）
  /loader/entries/arch.conf（456B）

注意:
  - 这台机器的 /boot 不是 ESP，是 root 分区里的旧副本，别往 /boot 写
  - 写完必须 sync 再 umount（FAT 缓存）
EOF
}

say()  { printf '\n== %s ==\n' "$*"; }
ok()   { echo "  ✅ $*"; }
warn() { echo "  ⚠ $*"; }
die()  { echo "❌ $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --yes)     DRY=0 ;;
    --rw)      RW=1 ;;
    --umount)  DO_UMOUNT=1 ;;
    --mnt)     MNT="${2:?--mnt 需要一个路径}"; shift ;;
    --force)   FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

model() {
  local f
  for f in /sys/firmware/devicetree/base/model /proc/device-tree/model; do
    if [ -r "$f" ]; then
      tr -d '\0' < "$f" 2>/dev/null || true
      return 0
    fi
  done
  echo ""
}

is_mounted() { findmnt -n -o TARGET "$MNT" >/dev/null 2>&1; }
mount_src()  { findmnt -n -o SOURCE "$MNT" 2>/dev/null || true; }
mount_opts() { findmnt -n -o OPTIONS "$MNT" 2>/dev/null || true; }

# ------------------------------------------------------------- 1. 环境探测
say "1. 环境探测"
MODEL="$(model)"
if [ -n "$MODEL" ]; then
  echo "  device-tree model: $MODEL"
elif [ "$(uname -m)" = "aarch64" ]; then
  echo "  无 device-tree model（aarch64，可能是容器/通用内核）"
else
  echo "  无 device-tree model（宿主 $(uname -m)）"
fi
echo "  uid=$(id -u)（$(id -un)），挂载/写入需要 root"
echo "  挂载点: $MNT"
if [ -b "$ESP_PART" ]; then
  ok "$ESP_PART 存在（$(ls -l "$ESP_PART" | awk '{print $1, $3":"$4}')）"
else
  warn "$ESP_PART 不存在"
fi
if [ -b "$LOOPDEV" ]; then ok "$LOOPDEV 存在（启动时建好的 loop）"; else warn "$LOOPDEV 不存在"; fi
if [ -b "$SD_DISK" ]; then ok "$SD_DISK 存在（disk 模式备用）"; else echo "  $SD_DISK 不存在（非 disk 模式，正常）"; fi
if is_mounted; then
  echo "  当前已挂载: $(mount_src) → $MNT [$(mount_opts)]"
else
  echo "  当前未挂载"
fi

# ------------------------------------------------------------- 2. 机型 guard
if [ "$FORCE" != 1 ]; then
  case "$MODEL" in
    *[Rr]etroid*) ok "机型 guard 通过（model 含 retroid）" ;;
    *)
      if [ "$DRY" = 1 ]; then
        warn "机型 guard 未通过（model='${MODEL:-空}'）—— dry-run 继续，真跑会拒绝（--force 可跳过）"
      else
        die "这台不是 Retroid Pocket Duo（model='${MODEL:-空}'），拒绝挂载。确认是掌机请加 --force"
      fi
      ;;
  esac
else
  warn "--force：跳过机型 guard"
fi

# ------------------------------------------------------------- 3. 卸载路径
if [ "$DO_UMOUNT" = 1 ]; then
  if [ "$DRY" = 1 ]; then
    echo "  [dry-run] 将执行: sync && umount $MNT"
    exit 0
  fi
  [ "$(id -u)" -eq 0 ] || die "--umount 需要 root（sudo $0 --umount）"
  if is_mounted; then
    sync
    umount "$MNT" || die "umount 失败（有进程占用？lsof +D $MNT）"
    ok "已卸载 $MNT"
  else
    ok "$MNT 本来就没挂载"
  fi
  exit 0
fi

# ------------------------------------------------------------- 4. 计划
MODE=ro; [ "$RW" = 1 ] && MODE=rw
say "2. 计划"
cat <<EOF
  目标     : $MNT（$MODE）
  来源     : $([ -b "$ESP_PART" ] && echo "$ESP_PART（已存在，直接用）" || echo "$SD_DISK → losetup -P --sector-size 512 $LOOPDEV")
  已挂载   : $(is_mounted && echo "是（$(mount_src) [$(mount_opts)]）" || echo "否")
  步骤     :
    1) mkdir -p "$MNT"
    2) [未挂载且 $ESP_PART 不存在] losetup -P --sector-size 512 $LOOPDEV $SD_DISK
    3) mount -o $MODE $ESP_PART "$MNT"
    4) 列 ESP 根目录: Image.gz / rpduo.dtb / initramfs-linux.img / loader/entries/arch.conf
  完成后   : esp-update.sh 需要 --rw；用完 sudo $0 --umount
EOF
if [ "$DRY" = 1 ]; then
  say "dry-run 结束：没有挂载任何东西。真挂载: sudo $0 --yes [--rw]"
  exit 0
fi

# ------------------------------------------------------------- 5. 真挂载
[ "$(id -u)" -eq 0 ] || die "挂载需要 root：sudo $0 $([ "$RW" = 1 ] && echo --rw)"
[ -d "$MNT" ] || mkdir -p "$MNT"

if is_mounted; then
  SRC="$(mount_src)"; OPT="$(mount_opts)"
  if [ "$SRC" != "$ESP_PART" ] && [ "$SRC" != "$LOOPDEV" ]; then
    die "$MNT 已被其他设备占用（$SRC），先 sudo $0 --umount 或换 --mnt"
  fi
  case ",$OPT," in
    *,ro,*) if [ "$RW" = 1 ]; then
              mount -o remount,rw "$MNT" || die "remount rw 失败"
              ok "已从 ro 重新挂载为 rw"
            else
              ok "已挂载（ro），无需操作"
            fi ;;
    *) ok "已挂载（rw），无需操作" ;;
  esac
else
  say "3. 挂载"
  if [ ! -b "$ESP_PART" ]; then
    [ -b "$SD_DISK" ] || die "找不到 ESP：$ESP_PART 与 $SD_DISK 都不存在（这不是掌机？）"
    warn "$ESP_PART 不存在，用 $SD_DISK 建 loop（--sector-size 512 必须）"
    if [ -b "$LOOPDEV" ]; then
      losetup -d "$LOOPDEV" 2>/dev/null || true
    fi
    losetup -P --sector-size 512 "$LOOPDEV" "$SD_DISK" || die "losetup 失败"
    for _ in $(seq 1 20); do [ -b "$ESP_PART" ] && break; sleep 0.2; done
    [ -b "$ESP_PART" ] || die "losetup 后仍没有 $ESP_PART（分区表解析失败？dmesg | tail）"
  fi
  mount -o "$MODE" "$ESP_PART" "$MNT" || die "mount 失败（dmesg | tail 看原因）"
  ok "已挂载 $ESP_PART → $MNT（$MODE）"
fi

say "4. ESP 内容"
if [ -f "$MNT/Image.gz" ] || [ -f "$MNT/rpduo.dtb" ]; then
  ls -l "$MNT/Image.gz" "$MNT/rpduo.dtb" "$MNT/initramfs-linux.img" 2>/dev/null || true
  ls -l "$MNT/loader/entries/arch.conf" 2>/dev/null || warn "缺 loader/entries/arch.conf"
  ok "ESP 看起来正常（Image.gz + rpduo.dtb + loader/）"
else
  warn "ESP 根目录没有 Image.gz/rpduo.dtb，确认挂对了分区"
  ls -a "$MNT" 2>/dev/null | head -20
fi
if [ "$RW" = 1 ]; then
  echo "  提示: 写入后记得 sync；结束用 sudo $0 --umount"
else
  echo "  只读挂载。要写（esp-update.sh）请 sudo $0 --rw"
fi
