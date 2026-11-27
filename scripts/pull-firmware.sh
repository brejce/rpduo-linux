#!/usr/bin/env bash
# 从 Retroid Pocket Duo 的 Android 抽 Linux 需要的固件
# 用法: bash scripts/pull-firmware.sh [输出目录]
# 前置: 设备开启「开发者选项 → USB 调试」，USB 连接，adb devices 能看到设备
set -uo pipefail

OUT="${1:-$(dirname "$0")/../firmware-from-device}"
mkdir -p "$OUT"
cd "$OUT" || exit 1

say() { printf '\n\033[1m== %s ==\033[0m\n' "$*"; }

say "0. 设备状态"
adb devices -l
if ! adb shell true 2>/dev/null; then
  echo "❌ adb 连不上设备。检查：USB 调试是否开启、是否在手机上点了「允许调试」"
  exit 1
fi
echo "✅ 设备可访问"

say "1. 探测固件分区布局"
# 常见位置：/vendor/firmware, /vendor/firmware_mnt/image, /firmware/image
for d in /vendor/firmware /vendor/firmware_mnt/image /firmware/image /odm/firmware; do
  [ "$(adb shell "test -d $d && echo yes" 2>/dev/null | tr -d '\r')" = yes ] && echo "  存在: $d"
done

say "2. 找 wpss（关键，缺了 WiFi/BT 全废）"
adb shell 'ls -l /vendor/firmware/ 2>/dev/null | grep -i wpss' | tr -d '\r'
adb shell 'ls -l /vendor/firmware_mnt/image/ 2>/dev/null | grep -i wpss' | tr -d '\r'

say "3. 找 ath12k / WCN7750 固件"
# Linux 侧 ath12k 期望: ath12k/WCN7750/hw1.0/{m3.bin,amss.bin,board-2.bin}
# Android 侧通常散在 /vendor/firmware 下，名字可能不同
adb shell 'ls /vendor/firmware/ 2>/dev/null | grep -iE "wcn7|amss|m3\.bin|board|bdwlan|q6_fw|iu_fw"' | tr -d '\r' | head -40

say "4. 全量拉取（不怕多，本地再筛）"
# wpss 单文件或分段
for pat in wpss.mbn wpss.mdt "wpss.b*"; do
  adb shell "ls /vendor/firmware/$pat 2>/dev/null" | tr -d '\r' | while read -r f; do
    [ -n "$f" ] && adb pull "$f" . 2>&1 | tail -1
  done
done
# WLAN 相关整个目录
for src in /vendor/firmware/wlan /vendor/firmware/ath12k /vendor/firmware/qca; do
  if [ "$(adb shell "test -d $src && echo yes" 2>/dev/null | tr -d '\r')" = yes ]; then
    echo "  拉取目录 $src"
    adb pull "$src" . 2>&1 | tail -1
  fi
done
# 各类可能相关的单文件（adsp/cdsp/zap 是仓库 firmware/qcom 里那批的音视频 DSP 固件）
fortune_files=$(adb shell 'ls /vendor/firmware/ 2>/dev/null' | tr -d '\r' | grep -iE \
  'wcn7|amss|m3\.bin|board-2|bdwlan|q6_fw|iu_fw|wpss|evass|adsp|cdsp|zap|gen71700|gen70e00|aw883xx')
for f in $fortune_files; do
  adb pull "/vendor/firmware/$f" . 2>&1 | tail -1
done

say "5. 结果"
ls -lh "$OUT" | head -40
echo
echo "======================================================"
echo "拉完把这些文件给我，我按 DTS 的路径树放好："
echo "  wpss.*            -> qcom/eliza/retroidpocket/rpduo/"
echo "  ath12k 相关       -> ath12k/WCN7750/hw1.0/"
echo
echo "如果 wpss 出现在 /vendor/firmware_mnt/image/ 而不是 /vendor/firmware/，"
echo "说明它是 modem 固件分区的一部分，那也是一样能 pull 的。"
echo
echo "权限说明：/vendor/firmware 通常是 0755 root:root / 文件 0644，"
echo "shell 用户就能读，不必 root。若报 Permission denied，再走"
echo "「Handheld Settings → Advanced → Run script as Root」跑："
echo "  cp -r /vendor/firmware /sdcard/fw_dump && chmod -R 755 /sdcard/fw_dump"
echo "然后 adb pull /sdcard/fw_dump"
echo "======================================================"
