#!/usr/bin/env bash
# 从 scripts/backup-apps.sh 的产物恢复 APK + 应用数据 + /sdcard 杂项。
# 用法: bash scripts/restore-apps.sh <备份目录> [包名...]     # 不给包名 = 全部
# 前置: adb 连上设备且 root 可用；系统版本与备份时一致（uid 允许变化，脚本按当前 uid 重设属主）
set -uo pipefail

SRC="${1:?用法: restore-apps.sh <备份目录> [包名...]}"; shift
[ -f "$SRC/packages.txt" ] || { echo "❌ $SRC 不像备份目录（缺 packages.txt）"; exit 1; }
cd "$SRC" || exit 1

# 恢复前先校验备份完整性（backup-apps.sh 写了 SHA256SUMS；缺了只警告，老备份照用）
if [ -f SHA256SUMS ]; then
  echo "== 校验备份 SHA256SUMS =="
  sha256sum -c --quiet SHA256SUMS || { echo "❌ 备份损坏：SHA256SUMS 不匹配（重新备份，不要继续恢复）"; exit 1; }
  echo "   ok"
else
  echo "⚠ 备份缺 SHA256SUMS，跳过完整性校验"
fi

adb shell true >/dev/null 2>&1 || { echo "❌ adb 连不上设备"; exit 1; }

# 多设备时固定一台，优先 USB（ANDROID_SERIAL 可强制指定）
if [ -z "${ANDROID_SERIAL:-}" ]; then
  ANDROID_SERIAL=$(adb devices | awk '$2=="device" && !/:5555/ {print $1; exit}')
  [ -z "$ANDROID_SERIAL" ] && ANDROID_SERIAL=$(adb devices | awk '$2=="device"{print $1; exit}')
fi
[ -z "$ANDROID_SERIAL" ] && { echo "❌ 没有可用设备"; exit 1; }
export ANDROID_SERIAL
echo "设备: $ANDROID_SERIAL"

# 恢复要写 /data/data（0700 app 目录）和 /data/media/0，设备上的 shell 用户没权限。
# 所有设备端命令必须走 root：优先 adbd 自身已是 root，否则走 Magisk 的 su。
# （user 版 adbd 的 `adb root` 会失败并提示 "cannot run as root in production builds"，属正常）
if ! adb shell id 2>/dev/null | tr -d '\r' | grep -q '^uid=0'; then
  adb root >/dev/null 2>&1 || true
  sleep 1
  adb wait-for-device >/dev/null 2>&1 || true
fi
if adb shell id 2>/dev/null | tr -d '\r' | grep -q '^uid=0'; then
  dex() { adb shell "$1"; }                 # adbd 已是 root
elif adb shell su -c id 2>/dev/null | grep -q 'uid=0'; then
  # 设备端命令用 adb shell（exec-out 不转发 stdin，上传会永久挂住）；su 不会截断 stdin
  dex() { adb shell "su -c '$1'"; }         # Magisk su -c
else
  echo "❌ 设备内 root 不可用：adb shell id 不是 uid=0，且 su -c id 也未返回 uid=0"
  echo "   先 root 设备（Magisk Manager 授权 shell），或用 userdebug 版 adbd 跑 adb root"
  exit 1
fi
uids() { adb shell pm list packages -3 -U 2>/dev/null | tr -d '\r' | sed 's/^package://'; }

ALL=$(awk '{print $1}' packages.txt)
TARGETS="${*:-$ALL}"

FAIL=0
for pkg in $TARGETS; do
  printf '\n== %s ==\n' "$pkg"

  # 1. APK：base + split 必须用 install-multiple 一次装（split 逐个 adb install 装不上）
  base="apk/$pkg.apk"
  shopt -s nullglob
  splits=(apk/"$pkg".split*.apk)
  shopt -u nullglob
  apks=()
  [ -f "$base" ] && apks+=("$base")
  apks+=("${splits[@]}")
  if [ ${#apks[@]} -gt 1 ]; then
    adb install-multiple -r -d "${apks[@]}" 2>&1 | tail -1
  elif [ ${#apks[@]} -eq 1 ]; then
    adb install -r -d "${apks[0]}" 2>&1 | tail -1
  else
    echo "⚠ $pkg 没有备份 APK，跳过安装"
    FAIL=1
  fi

  # 2. 数据：解到 /data/data 后按当前 uid 重设属主 + SELinux 标签
  # 管道判状态用 PIPESTATUS：只看 tar 的退出码会被 zstd 盖掉
  if [ -f "data/$pkg.tar.zst" ]; then
    uid=$(uids | awk -v p="$pkg" '$1==p {sub("uid:","",$2); print $2}')
    if [ -z "$uid" ]; then echo "❌ 包没装上，跳过数据"; FAIL=1; continue; fi
    adb shell "am force-stop $pkg" >/dev/null 2>&1
    printf 'data uid=%s ... ' "$uid"
    zstd -dc "data/$pkg.tar.zst" | dex "tar -C /data/data --no-same-owner -xf -"
    if [ "${PIPESTATUS[1]}" = 0 ]; then
      dex "chown -R $uid:$uid /data/data/$pkg; restorecon -RF /data/data/$pkg" >/dev/null
      echo ok
    else
      echo "❌ 解包失败"; FAIL=1
    fi
  fi
done

# 3. /sdcard 杂项（仅全量恢复时做，避免覆盖手改过的项）
if [ -z "${*:-}" ] && [ -f sdcard/misc.tar.zst ]; then
  printf '\n== /sdcard 杂项 ==\n'
  zstd -dc sdcard/misc.tar.zst | dex "tar -C /data/media/0 --no-same-owner -xf -"
  if [ "${PIPESTATUS[1]}" = 0 ]; then
    dex "chown -R media_rw:media_rw /data/media/0; restorecon -RF /data/media/0" >/dev/null
    echo ok
  else
    echo "❌ 解包失败"; FAIL=1
  fi
fi

echo
[ $FAIL = 0 ] && echo "✅ 恢复完成，建议重启一次让各 app 重新索引" || { echo "❌ 有失败项，见上方日志"; exit 1; }
