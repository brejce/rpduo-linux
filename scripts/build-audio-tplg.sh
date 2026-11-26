#!/usr/bin/env bash
# 生成 qcom/eliza/ELIZA-RetroidPocket-I2S-tplg.bin
#
# 这文件不在 linux-firmware 里（Arch 的 linux-firmware-qcom 只有 qcom/eliza 的 ADSP 固件），
# 也不在任何 Android 分区上。官方源码就在：
#   https://github.com/RetroidPocket/audioreach-topology  (分支 retroidpocket/v1.0.5)
#   根目录 ELIZA-RetroidPocket-I2S.m4
# 加上同仓的 include 文件，用 m4 + alsatplg 编出来。
#
# ⚠ 扬声器必须用 32 位版拓扑：Duo 的 AW88166 ACF 按 32 位 slot / 64-fs BCLK 配置，
#   16 位拓扑会让功放卡在 SYSST 0x0011（完全没声音）。脚本自动把 3 处 S16_LE 换成
#   S32_LE（MultiMedia1 流 + Primary/Quaternary MI2S 设备段），产物与参考实现
#   65a3b98a22ad2f2299da… 逐字节一致。
#
# alsatplg 会报若干 "undefined sink widget/stream" —— 正常，
# 后端 DAI 链路由机器驱动在运行时创建（拿官方 QCM6490-IDP.m4 编也一样报）。
set -euo pipefail

OUT="${1:-rootfs/usr/lib/firmware/qcom/eliza/ELIZA-RetroidPocket-I2S-tplg.bin}"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

command -v m4 >/dev/null && command -v alsatplg >/dev/null || {
  echo "需要 m4 和 alsatplg（pacman -S m4 alsa-utils）"; exit 1; }

PROXY=()
# 访问 GitHub 需要代理时: PROXY_ENV=1 ./build-audio-tplg.sh
if [ "${PROXY_ENV:-0}" = 1 ]; then
  PROXY=(env http_proxy=http://127.0.0.1:7897 https_proxy=http://127.0.0.1:7897)
fi

echo "== 取拓扑源码 =="
"${PROXY[@]}" curl -fsSL \
  "https://raw.githubusercontent.com/RetroidPocket/audioreach-topology/retroidpocket/v1.0.5/ELIZA-RetroidPocket-I2S.m4" \
  > "$WORK/ELIZA-RetroidPocket-I2S.m4"

echo "== 取 include 仓库 =="
"${PROXY[@]}" curl -fsSL \
  "https://codeload.github.com/RetroidPocket/audioreach-topology/tar.gz/refs/heads/retroidpocket/v1.0.5" \
  | tar xz -C "$WORK" --strip-components=1

echo "== 换成 32 位采样（扬声器功放要求）=="
# 只改扬声器链路的 3 处（MultiMedia1 流 + Primary/Quaternary MI2S 设备段），
# 不能全局替换：采集路径等改了会与参考实现不一致。
python3 - "$WORK/ELIZA-RetroidPocket-I2S.m4" <<'PYEOF'
import sys
path = sys.argv[1]
lines = open(path).read().split('\n')
changed = []
for i, l in enumerate(lines):
    if "S16_LE'" in l and ('MULTIMEDIA1' in '\n'.join(lines[max(0, i - 4):i + 1])
                           or 'PRIMARY_MI2S_RX' in '\n'.join(lines[max(0, i - 4):i + 1])):
        lines[i] = l.replace("S16_LE'", "S32_LE'")
        changed.append(i + 1)
open(path, 'w').write('\n'.join(lines))
print("  替换行号:", changed)
if len(changed) != 3:
    print(f"❌ S16_LE→S32_LE 命中 {len(changed)} 处，期望 3 处 ——")
    print("   上游 m4 结构变了（分支/行序），停在这里，否则会静默编出 16 位拓扑让扬声器无声")
    sys.exit(1)
PYEOF

echo "== 编译 =="
( cd "$WORK" && m4 -I . ELIZA-RetroidPocket-I2S.m4 > eliza.conf \
  && alsatplg -c eliza.conf -o tplg.bin 2>&1 | grep -v "undefined sink\|undefined source" || true )

echo "== 校验（必须在安装之前）=="
EXPECT=65a3b98a22ad2f2299da5bf1aa5dfa772d8b28db9c4519262714f6c1d9567308
SHA=$(sha256sum "$WORK/tplg.bin" | cut -d' ' -f1)
echo "  产物: $(stat -c%s "$WORK/tplg.bin") 字节  sha256=${SHA:0:16}…"
if [ "$SHA" != "$EXPECT" ]; then
  echo "  ❌ 与参考实现不一致（期望 ${EXPECT:0:16}…，实际 ${SHA:0:16}…）"
  echo "     不安装、不覆盖 $OUT —— 检查 m4 的 S16_LE→S32_LE 替换和上游分支 retroidpocket/v1.0.5"
  exit 1
fi
echo "  ✅ 与参考实现一致（32 位扬声器拓扑）"

if [ -f "$OUT" ] && [ "$(sha256sum "$OUT" | cut -d' ' -f1)" = "$EXPECT" ]; then
  echo "  $OUT 已是正确产物，跳过安装（不覆盖）"
else
  mkdir -p "$(dirname "$OUT")"
  cp "$WORK/tplg.bin" "$OUT"
  echo "  已安装 -> $OUT"
fi
