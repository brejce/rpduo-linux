#!/usr/bin/env bash
# 拉取 Armada 官方仓库里的 eliza (Retroid Pocket Duo) 固件
#
# 这些文件 linux-firmware 上游没有、设备 /vendor 分区里也缺（WCN7750 的 m3.bin
# 全盘都搜不到），只在 armada-os/armada 的 system_files 里：
#   ath12k/WCN7750/hw1.0/{m3,board,aux_ucode,qdss,regdb}
# 少了它们 ath12k 会依次报 m3/aux_ucode/qdss 缺失，最后 QMI 校准超时 (-110)。
#
# 注意：raw.githubusercontent.com 直连不通时需要代理 ——
#   PROXY_ENV=1 ./fetch-armada-firmware.sh
set -euo pipefail

ROOT="${1:-rootfs}"
BASE="https://raw.githubusercontent.com/armada-os/armada/main/system_files/usr/lib/firmware"
DEST="$ROOT/usr/lib/firmware/ath12k/WCN7750/hw1.0"

PROXY=()
[ "${PROXY_ENV:-0}" = 1 ] && PROXY=(env http_proxy=http://127.0.0.1:7897 https_proxy=http://127.0.0.1:7897)

mkdir -p "$DEST"
# 文件名:期望字节数（Armada 仓库清单里的实际大小，用来校验完整性）
FILES="m3.bin:283276 board.bin:125420 aux_ucode.bin:53672 qdss.cfg:4702 regdb.bin:24278"

for spec in $FILES; do
  n=${spec%%:*}; want=${spec##*:}
  "${PROXY[@]}" curl -fsSL -m 60 "$BASE/ath12k/WCN7750/hw1.0/$n" -o "$DEST/$n"
  got=$(stat -c%s "$DEST/$n")
  [ "$got" = "$want" ] || { echo "❌ $n 大小不符: $got != $want"; exit 1; }
  echo "✅ $n $got"
done

echo "== 完成: $DEST =="
