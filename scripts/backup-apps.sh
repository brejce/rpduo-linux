#!/usr/bin/env bash
# 备份 Retroid Pocket Duo 第三方 app：APK + 应用数据 + /sdcard 杂项。只读设备，不改任何分区。
# 用法: bash scripts/backup-apps.sh [输出目录]
# 产出: <输出目录>/{apk,data,sdcard,device-info.txt,packages.txt,MANIFEST.md,SHA256SUMS}
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/backups/apps-$(date +%Y%m%d)}"
mkdir -p "$OUT"/{apk,data,sdcard} || exit 1
cd "$OUT" || exit 1

# 多设备（USB+网络）时必须固定一台，否则 adb 会报 more than one device。优先 USB
if [ -z "${ANDROID_SERIAL:-}" ]; then
  ANDROID_SERIAL=$(adb devices | awk '$2=="device" && !/:5555/ {print $1; exit}')
  [ -z "$ANDROID_SERIAL" ] && ANDROID_SERIAL=$(adb devices | awk '$2=="device"{print $1; exit}')
fi
[ -z "$ANDROID_SERIAL" ] && { echo "❌ 没有可用设备"; exit 1; }
export ANDROID_SERIAL
echo "设备: $ANDROID_SERIAL"

say() { printf '\n== %s ==\n' "$*"; }

# 不备份的包：体积巨大且可重下/可重建
EXCLUDE='com.retroarch.aarch64 com.tyranor.next org.dolphinemu.dolphinemu com.droiddeck.launcher com.google.android.safetycore com.google.android.contactkeys'
# /sdcard 只备这些（其余按需求弃掉）
SDCARD_ITEMS='Alarms Audiobooks Notifications Podcasts Recordings Ringtones citra-emu iport_log.txt restore-termux.sh splitkey.log'

# 设备清点：优先 USB，没有就用网络；都不行就等
ensure_device() {
  local i cur
  for i in 1 2 3 4 5 6 7 8; do
    cur=$(adb devices | awk '$2=="device" && !/:5555/ {print $1; exit}')
    [ -z "$cur" ] && cur=$(adb devices | awk '$2=="device"{print $1; exit}')
    if [ -n "$cur" ]; then
      export ANDROID_SERIAL="$cur"
      if adb shell true >/dev/null 2>&1; then
        [ "$cur" != "${LAST_SERIAL:-}" ] && { echo "    [设备] $cur"; LAST_SERIAL="$cur"; }
        return 0
      fi
    fi
    sleep 3
  done
  return 1
}

adb shell true >/dev/null 2>&1 || { echo "❌ adb 连不上设备"; exit 1; }
adb shell su -c id 2>/dev/null | grep -q 'uid=0' || { echo "❌ 设备内 root 不可用"; exit 1; }

# 防休眠：大包备份动辄十几分钟，中途休眠会断链。结束时恢复原设置
ORIG_STAYON=$(adb shell settings get global stay_on_while_plugged_in 2>/dev/null | tr -d '\r')
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1
adb shell su -c 'settings put global stay_on_while_plugged_in 7' >/dev/null 2>&1
trap 'adb shell su -c "settings put global stay_on_while_plugged_in ${ORIG_STAYON:-0}" >/dev/null 2>&1' EXIT
command -v zstd >/dev/null || { echo "❌ 本地缺 zstd"; exit 1; }

# 设备命令一律走 su -c，二进制流用 exec-out；命令串里不要出现单引号
dex() { adb exec-out su -c "$1"; }

say "设备信息"
{
  for p in ro.product.model ro.build.version.release ro.soc.model ro.board.platform \
           ro.build.fingerprint ro.build.version.incremental ro.boot.slot_suffix; do
    printf '%-32s %s\n' "$p" "$(adb shell getprop "$p" | tr -d '\r')"
  done
  printf '%-32s %s\n' 'magisk' "$(adb shell su -c "magisk -v" 2>/dev/null | tr -d '\r')"
  printf '%-32s %s\n' 'backup-time' "$(date -Iseconds)"
} | tee device-info.txt

say "包清单"
adb shell pm list packages -3 -U 2>/dev/null | tr -d '\r' | sed 's/^package://' | sort > packages.txt
column -t packages.txt 2>/dev/null || cat packages.txt

# 包名 -> uid（恢复时 uid 会变，必须重查）
uid_of() { awk -v p="$1" '$1==p {sub("uid:","",$2); print $2}' packages.txt; }

FAIL=0
# 掉线自动重连：USB 拔/接、切换 transport 都不中断整个备份
reconnect() {
  echo "   ! 连接中断，重连中..."
  ensure_device && adb shell su -c id 2>/dev/null | grep -q 'uid=0' && return 0
  # 只剩网络时，给设备一个机会把 adb 拉起（$1 本身已是 ip:5555，别再拼 $2 的 "device"）
  local net
  net=$(adb devices | awk '/:5555/{print $1; exit}')
  [ -n "$net" ] && adb connect "$net" >/dev/null 2>&1
  ensure_device && adb shell su -c id 2>/dev/null | grep -q 'uid=0'
}

for pkg in $(awk '{print $1}' packages.txt); do
  case " $EXCLUDE " in *" $pkg "*) echo "skip $pkg (按需求不备份)"; continue;; esac
  uid=$(uid_of "$pkg")

  # --- APK（base + split）---
  n=0
  for p in $(adb shell "pm path $pkg" | sed 's/^package://' | tr -d '\r'); do
    [ -z "$p" ] && break
    name="$pkg$( [ $n -gt 0 ] && echo ".split$n" ).apk"
    [ -s "apk/$name" ] && { echo "skip apk/$name (已存在)"; n=$((n+1)); continue; }
    printf 'apk %-14s ... ' "$name"
    # 流中断会留下不完整文件：比对设备端大小，不符就重拉（最多 3 次）
    want=$(adb shell "stat -c %s '$p'" 2>/dev/null | tr -d '\r')
    ok=0
    for try in 1 2 3; do
      dex "cat '$p'" > "apk/$name.tmp"
      if [ -n "$want" ] && [ "$(stat -c%s "apk/$name.tmp" 2>/dev/null)" = "$want" ]; then ok=1; break; fi
      [ -z "$want" ] && [ -s "apk/$name.tmp" ] && { ok=1; break; }
      rm -f "apk/$name.tmp"; reconnect || sleep 5
    done
    if [ $ok = 1 ]; then mv "apk/$name.tmp" "apk/$name"; echo "ok $want bytes"
    else echo "❌ 失败"; rm -f "apk/$name.tmp"; FAIL=1; fi
    n=$((n+1))
  done

  # --- 应用数据 ---
  # 已存在则 skip（与 手册 §11 承诺的幂等一致；想刷新快照就先删掉该 .tar.zst 再跑）
  if [ -s "data/$pkg.tar.zst" ]; then
    echo "skip data/$pkg.tar.zst (已存在)"
  else
    # force-stop 只为让 sqlite 落盘（不删任何数据），下次启动 app 无感知
    adb shell "am force-stop $pkg" >/dev/null 2>&1
    printf 'data %-30s uid=%-6s ... ' "$pkg" "$uid"
    ok=0
    for try in 1 2 3; do
      if dex "tar -C /data/data --exclude=cache --exclude=code_cache -cf - $pkg 2>/dev/null" \
           | zstd -q -T0 -3 -o "data/$pkg.tar.zst.tmp" && [ -s "data/$pkg.tar.zst.tmp" ] \
           && zstd -tq "data/$pkg.tar.zst.tmp"; then ok=1; break; fi
      rm -f "data/$pkg.tar.zst.tmp"; echo -n "重试$try "; reconnect || sleep 5
    done
    if [ $ok = 1 ]; then
      mv "data/$pkg.tar.zst.tmp" "data/$pkg.tar.zst"; echo "ok $(stat -c%s "data/$pkg.tar.zst") bytes"
    else
      rm -f "data/$pkg.tar.zst.tmp"; echo "❌ 失败"; FAIL=1
    fi
  fi
done

say "/sdcard 杂项"
if [ -s sdcard/misc.tar.zst ]; then
  echo "skip sdcard/misc.tar.zst (已存在)"
else
  ok=0
  for try in 1 2 3; do
    if dex "tar -C /data/media/0 -cf - $SDCARD_ITEMS 2>/dev/null" \
         | zstd -q -T0 -3 -o sdcard/misc.tar.zst.tmp && [ -s sdcard/misc.tar.zst.tmp ] \
         && zstd -tq sdcard/misc.tar.zst.tmp; then ok=1; break; fi
    rm -f sdcard/misc.tar.zst.tmp; echo "重试$try "; reconnect || sleep 5
  done
  if [ $ok = 1 ]; then mv sdcard/misc.tar.zst.tmp sdcard/misc.tar.zst; echo "ok $(stat -c%s sdcard/misc.tar.zst) bytes"
  else rm -f sdcard/misc.tar.zst.tmp; echo "❌ 失败"; FAIL=1; fi
fi

say "校验与清单"
( cd . && sha256sum apk/*.apk data/*.tar.zst sdcard/*.tar.zst > SHA256SUMS 2>/dev/null )

{
  echo "# Retroid Pocket Duo app 备份清单"
  echo
  echo "生成时间：$(date -Iseconds)　设备：$(head -1 device-info.txt | awk '{print $2,$3,$4}')"
  echo
  echo "设备指纹：\`$(grep '^ro.build.fingerprint' device-info.txt | awk '{print $2}')\`"
  echo "Magisk：$(grep '^magisk' device-info.txt | awk '{print $2}')"
  echo
  echo "## 已备份（$(ls apk/*.apk 2>/dev/null | wc -l) 个 APK，$(ls data/*.tar.zst 2>/dev/null | wc -l) 个数据包）"
  echo
  echo '| 包名 | uid | APK | 数据 |'
  echo '|---|---|---|---|'
  while read -r pkg uid; do
    uid="${uid#uid:}"
    case " $EXCLUDE " in *" $pkg "*) continue;; esac
    a=$(ls apk/ | grep -c "^$pkg\(\.split[0-9]*\)\?\.apk$")
    d=$( [ -f "data/$pkg.tar.zst" ] && numfmt --to=iec "$(stat -c%s "data/$pkg.tar.zst")" 2>/dev/null || echo "—" )
    echo "| \`$pkg\` | $uid | ${a} 个 | $d |"
  done < packages.txt
  echo
  echo "## 明确不备份"
  echo
  echo '| 包名 / 目录 | 原因 |'
  echo '|---|---|'
  echo '| `com.retroarch.aarch64` | 按需求不保留 |'
  echo '| `com.tyranor.next` | 按需求不保留 |'
  echo '| `org.dolphinemu.dolphinemu` | 按需求不保留 |'
  echo '| `com.droiddeck.launcher` | 按需求不保留（含 10G linuxfs） |'
  echo '| `com.google.android.safetycore` / `contactkeys` | 系统 OTA 附带，商店可重下 |'
  echo '| `/sdcard/GAME` `Music` `Download` `RetroArch` `Movies` `Pictures` `Android` `Documents` | 按需求不保留 |'
  echo '| `/sdcard/MT2/.recycle` 12.7G | 回收站里的已删文件 |'
  echo
  echo "## /sdcard 备份内容"
  echo
  echo "打包在 \`sdcard/misc.tar.zst\`，顶层目录为 \`/data/media/0\` 下："
  echo
  echo '```'
  echo "$SDCARD_ITEMS" | tr ' ' '\n'
  echo '```'
  echo
  echo "## 校验"
  echo
  echo '```'
  echo "cd $(basename "$OUT") && sha256sum -c SHA256SUMS"
  echo '```'
  echo
  echo "恢复步骤见 手册 §11（Android app 恢复）。"
} > MANIFEST.md

say "结果"
du -sh "$OUT" apk data sdcard
ls -1 apk | wc -l | xargs printf 'APK  %s 个\n'
[ $FAIL = 0 ] && echo "✅ 备份完成: $OUT" || { echo "❌ 有失败项，见上方日志"; exit 1; }
