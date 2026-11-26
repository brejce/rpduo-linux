#!/usr/bin/env bash
# 备份 Retroid Pocket Duo 原厂 Android 分区到本地，只读不写设备。
# 用法: bash scripts/backup-stock.sh [输出目录]
# 前置: adb devices 能看到设备，设备内 root 可用（/product/bin/su）
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/backups/stock-$(date +%Y%m%d-%H%M)}"
SU=/product/bin/su
mkdir -p "$OUT" || exit 1
cd "$OUT" || exit 1

say() { printf '\n== %s ==\n' "$*"; }
adb shell true >/dev/null 2>&1 || { echo "❌ adb 连不上设备"; exit 1; }
adb shell "$SU -c id" 2>/dev/null | grep -q 'uid=0' || { echo "❌ 设备内 root 不可用"; exit 1; }

# 名字+块设备+字节数 全表，存一份元数据
say "分区表"
adb shell "$SU -c 'for f in /dev/block/by-name/*; do n=\$(basename \$f); d=\$(readlink -f \$f | sed \"s#/dev/block/##\"); s=\$(cat /sys/class/block/\$d/size 2>/dev/null); echo \"\$n \$d \$s\"; done'" 2>/dev/null | tr -d '\r' | sort > partitions.txt
awk '{printf "%-20s %-8s %10.1f MiB\n",$1,$2,$3*512/1048576}' partitions.txt

# 不备份：userdata（用户数据，105G，重刷会重装）、rawdump/logdump（纯日志区）
SKIP_RE='^(userdata|rawdump|logdump)$'

say "备份优先级顺序（小→大，关键分区先）"
PRIO="vbmeta_a vbmeta_b vbmeta_system_a vbmeta_system_b misc metadata devinfo keystore frp persist modemst1 modemst2 fsg fsc abl_a abl_b xbl_a xbl_b xbl_config_a xbl_config_b aop_a aop_b tz_a tz_b hyp_a hyp_b keymaster_a keymaster_b devcfg_a devcfg_b uefi_a uefi_b uefisecapp_a uefisecapp_b qupfw_a qupfw_b bluetooth_a bluetooth_b dsp_a dsp_b boot_a boot_b init_boot_a init_boot_b vendor_boot_a vendor_boot_b dtbo_a dtbo_b recovery_a recovery_b modem_a modem_b imagefv_a imagefv_b spunvm qmcs vm-persist vm-bootsys_a vm-bootsys_b super"

# 整盘设备(sda/sdb/...)只备头部，绝不当分区整盘 dd
for n in $(awk '$1!=$2 {print $1}' partitions.txt); do
  echo "$n" | grep -qE "$SKIP_RE" && continue
  grep -qx -- "$n" <(tr ' ' '\n' <<<"$PRIO") || PRIO="$PRIO $n"
done

FAIL=0
for n in $PRIO; do
  line=$(grep -E "^$n " partitions.txt) || continue
  [ -z "$line" ] && continue
  dev=$(awk '{print $2}' <<<"$line")
  bytes=$(( $(awk '{print $3}' <<<"$line") * 512 ))
  img="$n.img"
  if [ -f "$img" ] && [ "$(stat -c%s "$img")" = "$bytes" ]; then echo "skip $n (已完整)"; continue; fi
  printf '%-16s %8d MiB ... ' "$n" $((bytes/1048576))
  timeout 1800 adb exec-out "$SU -c 'dd if=/dev/block/$dev bs=4M 2>/dev/null'" > "$img.tmp"
  got=$(stat -c%s "$img.tmp")
  if [ "$got" = "$bytes" ]; then mv "$img.tmp" "$img"; echo "ok ($(sha256sum "$img" | cut -c1-16))"
  else echo "❌ 尺寸不符 期望 $bytes 实得 $got"; rm -f "$img.tmp"; FAIL=1; fi
done

say "磁盘头（分区表本体，EDL 之外的补救）"
for d in sda sdb sdc sdd sde sdf; do
  timeout 60 adb exec-out "$SU -c 'dd if=/dev/block/$d bs=512 count=64 2>/dev/null'" > "disk-$d-head.bin"
  printf '%-4s %s bytes\n' "$d" "$(stat -c%s disk-$d-head.bin)"
done

say "校验"
sha256sum *.img > SHA256SUMS
if [ "$(uname -s)" = Linux ] && command -v sfdisk >/dev/null; then
  sfdisk -d disk-sda-head.bin 2>/dev/null | head -5
fi
ls -lh | head -50
[ $FAIL = 0 ] && echo "✅ 全部备份完成: $OUT" || echo "❌ 有分区备份失败，见上方日志"
