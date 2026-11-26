#!/usr/bin/env bash
# build-niri.sh —— 构建 / 部署 Retroid Pocket Duo 特调版 niri（设备原生编译）。
#
# 用法:
#   ./scripts/build-niri.sh                  # 默认 --dry-run：只读检查 + 打印计划
#   ./scripts/build-niri.sh --build          # 在设备上真编（不动设备上的二进制）
#   ./scripts/build-niri.sh --build --install --yes   # 编完装到 /usr/local/bin/niri-duo 并重启 ly
#   ./scripts/build-niri.sh --help
#
# 设计要点 / 踩过的坑:
#   - 手册 §9.3 定的是 **在设备上原生编**，不是交叉编：设备 8 核 aarch64，cargo 1.100.0，
#     ~/.cargo 缓存已就位、设备连不上 github，所以 `cargo build --release --offline` 必须带 --offline。
#     宿主交叉编 niri 依赖整套 aarch64 图形栈 sysroot，没有验证过，本脚本不提供。
#   - 源码在设备 ~/niri-src（HEAD 8ed0da4），4 个文件带 duo 补丁未提交：
#       src/niri.rs、src/input/mod.rs、niri-config/src/input.rs、niri-config/src/output.rs
#     合计 117 insertions(+), 6 deletions(-)。本脚本只读校验这些标记在（device-map/device_map、
#     block_pointer/block_pointer_margin、margin），缺了就停 —— 说明设备源码被人改回/换过。
#   - 编出来装成 /usr/local/bin/niri-duo（不是 /usr/bin/niri，发行版的别覆盖），
#     然后 `systemctl restart ly@tty1`。现有二进制 sha256=b309ddbb…0091，与
#     rootfs-overlay/local-bin/SHA256SUMS 记录一致；重新编出来的 sha 不一定相同（rustc 版本不同），
#     所以只比对、不判定失败。
#   - --build 只编不装；--install 要再给 --yes（会写设备 /usr/local/bin 并重启显示服务）。
#   - 设备源码根目录可用 RPUO_NIRI_SRC 覆盖（默认 ~/niri-src）。
#
# 退出码: 0 = dry-run 检查通过 / 构建成功；1 = 前置条件不满足或构建失败。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEVICE="${RPUO_DEVICE:-rpduo}"
NIRI_SRC_REMOTE="${RPUO_NIRI_SRC:-~/niri-src}"
BIN_REMOTE="$NIRI_SRC_REMOTE/target/release/niri"
INSTALL_PATH=/usr/local/bin/niri-duo
REC_SHA=b309ddbb71f187827f737fcfc091be5d0c0c8eb637c53d0f669494025f700091
EXPECT_HEAD=8ed0da4
LOCAL_PATCH="$ROOT/patches/niri-duo.patch"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=8)

DRY=1
DO_INSTALL=0
ASSUME_YES=0
LOCAL=0       # 1 = 就在设备上跑（uname -m = aarch64）

usage() {
  cat <<'EOF'
build-niri.sh —— 在设备上原生编译 duo 特调 niri

用法:
  ./scripts/build-niri.sh [选项]

选项:
  --dry-run   只读检查 + 打印计划（默认）
  --build     真编：ssh 到设备执行 cargo build --release --offline
  --install   编完安装到 /usr/local/bin/niri-duo 并 systemctl restart ly@tty1
              （必须同时给 --build；会写设备，需再给 --yes）
  --yes       确认执行会写设备的操作（--install）
  --local     当前机器就是设备（aarch64）时本地跑，不走 ssh
  -h, --help  显示本帮助

环境变量:
  RPUO_DEVICE=rpduo        ssh 别名
  RPUO_NIRI_SRC=~/niri-src 设备上的源码目录

做什么:
  1) 检查设备可达、~/niri-src 存在、HEAD 是 8ed0da4、duo 补丁 4 个文件都在
  2) --build: ssh 设备 `cd ~/niri-src && cargo build --release --offline`（约 6 分钟）
  3) --install --yes: install -m755 target/release/niri /usr/local/bin/niri-duo
     → systemctl restart ly@tty1（重启后正在跑的 niri 会话会断）
  4) 打印新二进制 sha256，与仓库记录的 b309ddbb…0091 对照（不同是正常的，rustc 版本差异）

注意:
  - 需要设备已装 base-devel rust clang seatd libxkbcommon pango mesa dbus pipewire libdisplay-info
  - 只编不装是默认安全路径；装之前先确认能接受当前会话断开
EOF
}

say()  { printf '\n== %s ==\n' "$*"; }
ok()   { echo "  ✅ $*"; }
warn() { echo "  ⚠ $*"; }
bad()  { echo "  ❌ $*"; }
die()  { echo "❌ $*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --build)   DRY=0 ;;
    --install) DO_INSTALL=1 ;;
    --yes)     ASSUME_YES=1 ;;
    --local)   LOCAL=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
if [ "$DO_INSTALL" = 1 ] && [ "$DRY" = 1 ]; then
  die "--install 需要配合 --build（只装不编没有意义）"
fi

# --local 自动判定：在设备上跑时 uname -m 是 aarch64
if [ "$LOCAL" = 0 ] && [ "$(uname -m)" = "aarch64" ]; then
  LOCAL=1
fi

# 在设备上执行一条命令（本地模式直接 bash，远程走 ssh）
dev() {
  if [ "$LOCAL" = 1 ]; then
    bash -c "$*"
  else
    ssh "${SSH_OPTS[@]}" "$DEVICE" "$*"
  fi
}

# ------------------------------------------------------------ 1. 环境与可达性
say "1. 环境"
if [ "$LOCAL" = 1 ]; then
  ok "本地模式（$(uname -m)，就是设备）"
  MODE_DESC="本地"
else
  ok "远程模式 → ssh $DEVICE"
  MODE_DESC="ssh $DEVICE"
fi
[ -f "$LOCAL_PATCH" ] && ok "参考补丁在: patches/niri-duo.patch（$(wc -l < "$LOCAL_PATCH") 行）" \
                      || warn "仓库里没有 patches/niri-duo.patch（不影响构建设备现成源码）"

say "2. 设备源码状态"
DEV_INFO="$(dev 'echo "UNAME $(uname -m)"; echo "HEAD $(cd '"$NIRI_SRC_REMOTE"' && git rev-parse --short HEAD)"; echo "NPROC $(nproc)"; echo "CARGO $(cargo --version 2>/dev/null)"; echo "RUSTC $(rustc --version 2>/dev/null)"; echo "FREE $(df -h / | awk "NR==2{print \$4}")"' 2>/dev/null || true)"
if [ -z "$DEV_INFO" ]; then
  warn "连不上设备 / 读不到 ~/niri-src（$MODE_DESC）"
  echo "  修复: ssh $DEVICE 'ls ~/niri-src'  或确认 RPUO_NIRI_SRC"
  if [ "$DRY" = 1 ]; then
    say "dry-run 结束：设备不可达，只打印计划不执行"
    cat <<EOF
  计划（设备可达后）:
    1) cd $NIRI_SRC_REMOTE && cargo build --release --offline
    2) 产物 $BIN_REMOTE
    3) --install --yes 时: install -m755 $BIN_REMOTE $INSTALL_PATH && systemctl restart ly@tty1
  记录值: HEAD $EXPECT_HEAD，二进制 sha256 ${REC_SHA:0:16}…
EOF
    exit 0
  fi
  die "设备不可达，无法构建"
fi

DEV_UNAME="$(printf '%s\n' "$DEV_INFO" | awk '/^UNAME /{print $2}')"
DEV_HEAD="$(printf '%s\n' "$DEV_INFO" | awk '/^HEAD /{print $2}')"
DEV_NPROC="$(printf '%s\n' "$DEV_INFO" | awk '/^NPROC /{print $2}')"
DEV_CARGO="$(printf '%s\n' "$DEV_INFO" | sed -n 's/^CARGO //p')"
DEV_RUSTC="$(printf '%s\n' "$DEV_INFO" | sed -n 's/^RUSTC //p')"
DEV_FREE="$(printf '%s\n' "$DEV_INFO" | awk '/^FREE /{print $2}')"

[ "$DEV_UNAME" = "aarch64" ] && ok "设备架构 aarch64" || warn "设备架构 $DEV_UNAME（niri 只支持 aarch64 目标）"
if [ "$DEV_HEAD" = "$EXPECT_HEAD" ]; then
  ok "~/niri-src HEAD $DEV_HEAD（记录值 $EXPECT_HEAD）"
else
  warn "~/niri-src HEAD ${DEV_HEAD:-未知} ≠ 记录 $EXPECT_HEAD —— 设备源码被人更新/换过，编出来可能不是预期行为"
fi
ok "设备 cargo/rustc: ${DEV_CARGO:-?} / ${DEV_RUSTC:-?}"
echo "  设备 / 剩余: ${DEV_FREE:-?}（niri debug 编包约需 5G，release 约 2G）"

# 4 个 duo 补丁文件与标记（只读 grep）
say "3. duo 补丁文件（只读校验）"
PATCH_MISSING=0
check_marker() {  # check_marker <file> <regex> <说明>
  local f="$1" re="$2" desc="$3"
  if dev "cd $NIRI_SRC_REMOTE && grep -qE '$re' '$f'" >/dev/null 2>&1; then
    ok "$f 含 $desc"
  else
    bad "$f 缺 $desc"
    PATCH_MISSING=1
  fi
}
check_marker src/niri.rs                 'device[-_]map'          'device-map/device_map'
check_marker src/input/mod.rs            'block_pointer'          'block_pointer'
check_marker src/input/mod.rs            'block_pointer_margin'   'block_pointer_margin'
check_marker niri-config/src/input.rs    'device[-_]map'          'device-map/device_map'
check_marker niri-config/src/output.rs   'block_pointer'          'block_pointer'
check_marker niri-config/src/output.rs   'block_pointer_margin'   'block_pointer_margin'

# 已装二进制 sha（对照用）
say "4. 设备已装 niri 二进制"
DEV_BIN_SHA="$(dev "sha256sum $INSTALL_PATH 2>/dev/null | cut -d' ' -f1" 2>/dev/null || true)"
if [ -n "$DEV_BIN_SHA" ]; then
  if [ "$DEV_BIN_SHA" = "$REC_SHA" ]; then
    ok "$INSTALL_PATH sha256=${DEV_BIN_SHA:0:16}…（与 rootfs-overlay/local-bin 记录一致）"
  else
    warn "$INSTALL_PATH sha256=${DEV_BIN_SHA:0:16}… ≠ 记录 ${REC_SHA:0:16}…（设备上被人重编过？）"
  fi
else
  warn "$INSTALL_PATH 不存在或不可读"
fi
[ "$DEV_BIN_SHA" = "$REC_SHA" ] || true

# ------------------------------------------------------------------ 5. 计划
say "5. 构建计划"
cat <<EOF
  执行位置 : $MODE_DESC
  源码     : $NIRI_SRC_REMOTE（HEAD $EXPECT_HEAD）
  并发     : -j$DEV_NPROC（cargo 默认吃满）
  1) cd $NIRI_SRC_REMOTE && cargo build --release --offline
     （--offline 必须：设备连不上 github，依赖在 ~/.cargo 缓存里）
  2) 产物   : $BIN_REMOTE
  3) 安装   : $INSTALL_PATH（--install --yes 才做）+ systemctl restart ly@tty1
  预计耗时 : ~6 分钟
EOF

if [ "$PATCH_MISSING" = 1 ]; then
  die "设备源码里 duo 补丁标记缺失，拒绝构建（先把补丁放回 ~/niri-src）"
fi

if [ "$DRY" = 1 ]; then
  say "dry-run 结束：没有执行编译。真编加 --build；要装再加 --install --yes"
  exit 0
fi

# ------------------------------------------------------------------ 6. 构建
say "6. 在设备上编译（cargo build --release --offline）"
START_S=$(date +%s)
dev "cd $NIRI_SRC_REMOTE && cargo build --release --offline" || die "cargo build 失败（看上面输出）"
COST=$(( $(date +%s) - START_S ))
ok "编译完成，耗时 ${COST}s"

[ "$(dev "test -x $BIN_REMOTE && echo yes" 2>/dev/null || true)" = "yes" ] || die "编完但找不到可执行文件 $BIN_REMOTE"
NEW_SHA="$(dev "sha256sum $BIN_REMOTE | cut -d' ' -f1")"
NEW_SIZE="$(dev "stat -c %s $BIN_REMOTE")"
echo "  新产物: $BIN_REMOTE  ${NEW_SIZE} 字节  sha256=$NEW_SHA"
if [ "$NEW_SHA" = "$REC_SHA" ]; then
  ok "sha256 与记录值一致 b309ddbb…0091（逐字节相同）"
else
  warn "sha256 与记录值不同（正常：设备 rustc ${DEV_RUSTC#rustc } 与出记录时的版本不同；大小 ${NEW_SIZE} vs 记录 161MB 级别）"
fi

say "7. 结果"
echo "  构建成功: $BIN_REMOTE"
if [ "$DO_INSTALL" = 0 ]; then
  echo "  未安装（--install 才写设备）。手动装:"
  echo "    ssh $DEVICE 'sudo install -m755 $BIN_REMOTE $INSTALL_PATH && sudo systemctl restart ly@tty1'"
  exit 0
fi

if [ "$ASSUME_YES" = 0 ]; then
  echo
  echo "  将要执行（会写设备 + 断开当前图形会话）:"
  echo "    install -m755 $BIN_REMOTE $INSTALL_PATH"
  echo "    systemctl restart ly@tty1"
  echo "  确认请加 --yes 重跑，或手动执行上面两行。"
  exit 1
fi

say "8. 安装到设备"
dev "install -m755 $BIN_REMOTE $INSTALL_PATH" || die "install 失败（需要 sudo 权限？设备上试试 sudo install）"
ok "已装 $INSTALL_PATH"
if [ "$LOCAL" = 1 ]; then
  systemctl restart ly@tty1 || warn "systemctl restart ly@tty1 失败（--local 下需 root）"
else
  dev "sudo systemctl restart ly@tty1" || warn "重启 ly@tty1 失败，手动: ssh $DEVICE 'sudo systemctl restart ly@tty1'"
fi
ok "部署完成。验证: ssh $DEVICE 'pgrep -a niri-duo || pgrep -a niri'"
