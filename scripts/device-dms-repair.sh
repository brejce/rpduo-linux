#!/usr/bin/env bash
# device-dms-repair.sh —— 修 dms(NRestarts=5) 与 quickshell 十次 SIGABRT 的**真因**，并清掉 160MB 冗余二进制。
#
# 用法（在掌机上，root）:
#   sudo bash device-dms-repair.sh                  # dry-run：只打印现状 + 计划
#   sudo bash device-dms-repair.sh --yes            # 应用（写 drop-in + 重启 dms）
#   sudo bash device-dms-repair.sh --yes --keep-binaries        # 只改 unit，不删 /usr/local/bin/dms*
#   sudo bash device-dms-repair.sh --yes --restart-policy none  # 不想要自动重启（跳过 ExecStartPre 等待）
#
# 为什么这么修（2026-11-26 真机诊断结论）:
#   - 现象: `systemctl --user show dms -p NRestarts` = 5；journal 里 quickshell SIGABRT 十次，
#     同刻报 `dial unix /run/user/1000/wayland-2: connect: no such file`，Qt 侧
#     `QGuiApplicationPrivate::createPlatformIntegration` qFatal "no Qt platform plugin could be initialized"。
#   - 根因（不是 dms 的 bug）: session 结束/niri 重启时 wayland socket 先被删，而 dms.service 的
#     `Restart=on-failure` 立刻把它拉起来 → qs 抢在 niri 之前连 socket → 必崩 → 再被拉起一次。
#   - 修法: 给 dms.service 加**有界的 ExecStartPre 等 socket**（最多 5 秒），并把 RestartSec 设为 2。
#     这样 niri 回来后 dms 能自愈，而 socket 永不出现时也只是快速失败、由 systemd 的默认
#     StartLimitBurst 5 次/10s 判定放弃，不会无限刷崩溃日志。
#   - 冗余二进制: 服务实际跑包管理器的 /usr/bin/dms（dux-shell 2.1.2-1）；
#     /usr/local/bin/dms 与 /usr/local/bin/dms-distropkg 是 setup-desktop.sh 装的上游静态包，
#     没有任何 unit/desktop 引用，只靠 PATH 顺序遮蔽 —— 删掉不影响服务，省 ~160MB。
#
# 只动: /etc/systemd/user/dms.service.d/10-duo-restart.conf、可选删 /usr/local/bin/dms*。
# 不动: /usr/lib/systemd/user/dms.service 本体、/usr/bin/dms、niri、任何 brew/包管理器状态。
set -euo pipefail

DO_APPLY=0
KEEP_BINARIES=0
FORCE=0
RESTART_POLICY=wait   # wait | none
OVERRIDE=/etc/systemd/user/dms.service.d/10-duo-restart.conf
LOCAL_BINS=(/usr/local/bin/dms /usr/local/bin/dms-distropkg)

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m⚠\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
device-dms-repair.sh —— 修 dms 重启竞态（quickshell SIGABRT）+ 清理冗余 dms 二进制

用法:
  sudo bash device-dms-repair.sh [选项]

选项:
  --dry-run            只打印现状与计划（默认）
  --yes                真的应用
  --keep-binaries      不删 /usr/local/bin/dms 与 dms-distropkg
  --restart-policy wait|none
                       wait(默认)=等 wayland socket 再启动；none=Restart=no，彻底不自动重启
  --force              跳过机型 guard
  -h, --help           显示本帮助

会写:
  /etc/systemd/user/dms.service.d/10-duo-restart.conf（user unit 的 drop-in）
  /usr/local/bin/dms、/usr/local/bin/dms-distropkg 可能被删除（~160MB，--keep-binaries 可保留）

回滚:
  sudo rm /etc/systemd/user/dms.service.d/10-duo-restart.conf
  sudo -u brejce XDG_RUNTIME_DIR=/run/user/1000 systemctl --user daemon-reload
  sudo -u brejce XDG_RUNTIME_DIR=/run/user/1000 systemctl --user restart dms
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DO_APPLY=0; shift ;;
    --yes) DO_APPLY=1; shift ;;
    --keep-binaries) KEEP_BINARIES=1; shift ;;
    --restart-policy) RESTART_POLICY="${2:?}"; shift 2 ;;
    --restart-policy=*) RESTART_POLICY="${1#*=}"; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知选项: $1（--help 看用法）" ;;
  esac
done
case "$RESTART_POLICY" in wait|none) ;; *) die "--restart-policy 只接受 wait 或 none" ;; esac

# ---- 机型 guard（dry-run 允许在宿主机跑，方便先看计划）----
model="$(tr -d '\0' < /proc/device-tree/model 2>/dev/null || true)"
is_duo=0; [[ "$model" == *etroid* ]] && is_duo=1
if (( ! is_duo )); then
  if (( DO_APPLY )) && (( ! FORCE )); then
    die "当前不是目标机（model='${model:-未知}'），--yes 只能在掌机上跑；确认要硬来加 --force"
  fi
  warn "非目标机（model='${model:-未知}'）：只打印计划"
fi
if (( DO_APPLY )) && (( EUID != 0 )); then
  die "--yes 需要 root：sudo bash $0 --yes"
fi

U=$(id -u brejce 2>/dev/null || echo 1000)
XC="runuser -u brejce -- env XDG_RUNTIME_DIR=/run/user/$U DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$U/bus"
userctl() { $XC systemctl --user "$@"; }

say "现状"
printf '  机型        : %s\n' "${model:-未知}"
printf '  dms unit    : %s\n' "$( (userctl cat dms 2>/dev/null | head -1) || echo '取不到（niri 没在跑？）')"
printf '  NRestarts   : %s\n' "$(userctl show dms -p NRestarts --value 2>/dev/null || echo '?')"
printf '  ActiveState : %s / %s\n' \
  "$(userctl show dms -p ActiveState --value 2>/dev/null || echo '?')" \
  "$(userctl show dms -p SubState --value 2>/dev/null || echo '?')"
if [[ -f "$OVERRIDE" ]]; then
  printf '  已有 drop-in: %s\n' "$OVERRIDE"
else
  printf '  已有 drop-in: 无\n'
fi
for b in "${LOCAL_BINS[@]}"; do
  if [[ -e "$b" ]]; then
    printf '  冗余二进制  : %s (%s, %s)\n' "$b" "$(stat -c %s "$b")B" "$(sha256sum "$b" | cut -c1-12)…"
  else
    printf '  冗余二进制  : %s（已不存在）\n' "$b"
  fi
done
echo
say "近 2 分钟 dms 日志里的崩溃行"
journalctl --user-unit dms --since "-2min" --no-pager 2>/dev/null \
  | grep -iE "abort|fatal|platform plugin|wayland" | tail -5 || echo "  （无/取不到）"

# ---- 计划 ----
echo
say "计划"
printf '  1) 写 %s\n' "$OVERRIDE"
if [[ "$RESTART_POLICY" == wait ]]; then
  printf '     ExecStartPre=等 wayland socket（最多 5s）+ Restart=on-failure + RestartSec=2\n'
else
  printf '     Restart=no（不自动重启）+ RestartSec=2\n'
fi
if (( KEEP_BINARIES )); then
  printf '  2) 保留 /usr/local/bin/dms*（--keep-binaries）\n'
else
  printf '  2) 删 %s（先查无引用；约 160MB）\n' "${LOCAL_BINS[*]}"
fi
printf '  3) daemon-reload + restart dms，然后复核 NRestarts/ActiveState 与日志\n'

if (( ! DO_APPLY )); then
  echo
  warn "这是 dry-run。确认无误后加 --yes 真跑：sudo bash $0 --yes"
  exit 0
fi

# ---- 1) drop-in ----
say "写 drop-in"
install -d -m 0755 "$(dirname "$OVERRIDE")"
if [[ -f "$OVERRIDE" ]]; then
  bak="${OVERRIDE}.bak-$(date +%Y%m%d-%H%M%S)"
  cp -a "$OVERRIDE" "$bak"; say "旧 drop-in 已备份 → $bak"
fi
if [[ "$RESTART_POLICY" == wait ]]; then
  cat > "$OVERRIDE" <<'CONF'
# duo: session 结束/niri 重启时 wayland socket 先消失，dms(quickshell) 立刻被 Restart=on-failure
# 拉起 → Qt 找不到平台插件 qFatal（SIGABRT）→ 再重启一次。先有界等待 socket 再启动，
# 让 niri 回来后能自愈，socket 永不出现时 5s 后失败并交给 systemd 的 StartLimit 处理。
# 由 scripts/device-dms-repair.sh 写入（2026-11-26）。删掉本文件即可回滚。
[Service]
ExecStartPre=/bin/sh -c 'i=0; while [ $i -lt 50 ]; do ls "${XDG_RUNTIME_DIR:-/run/user/1000}"/wayland-* >/dev/null 2>&1 && exit 0; i=$((i+1)); sleep 0.1; done; exit 1'
Restart=on-failure
RestartSec=2
CONF
else
  cat > "$OVERRIDE" <<'CONF'
# duo: 收紧 dms 自动重启（不再因 wayland socket 消失而崩溃循环）。由 device-dms-repair.sh 写入。
[Service]
Restart=no
RestartSec=2
CONF
fi
chmod 0644 "$OVERRIDE"

# ---- 2) 冗余二进制 ----
if (( ! KEEP_BINARIES )); then
  say "清理冗余 dms 二进制"
  for b in "${LOCAL_BINS[@]}"; do
    [[ -e "$b" ]] || { say "$b 不存在，跳过"; continue; }
    refs="$(grep -rl -- "$b" /etc /usr/lib/systemd /usr/local/share /home/brejce/.config /home/brejce/.local/share 2>/dev/null | head -5 || true)"
    if [[ -n "$refs" ]]; then
      warn "$b 仍被引用，跳过删除："; printf '    %s\n' $refs
      continue
    fi
    rm -f -- "$b"; say "已删 $b"
  done
fi

# ---- 3) 生效 + 复核 ----
say "daemon-reload + restart dms"
userctl daemon-reload
userctl restart dms || die "dms 重启失败（看 journalctl --user -u dms）"
sleep 3

n1="$(userctl show dms -p NRestarts --value 2>/dev/null || echo '?')"
st="$(userctl show dms -p ActiveState --value 2>/dev/null || echo '?')"
printf '  ActiveState=%s  NRestarts=%s\n' "$st" "$n1"
for i in 1 2 3 4 5; do
  sleep 2
  st="$(userctl show dms -p ActiveState --value 2>/dev/null || echo '?')"
  [[ "$st" == active ]] && break
done
if [[ "$st" == active ]]; then
  say "dms 稳定运行（5 次 ×2s 采样内没有再次崩溃）"
else
  warn "dms 状态=$st；若仍崩溃请贴：journalctl --user -u dms -b | tail -40"
fi
say "生效配置"
userctl cat dms 2>/dev/null | sed -n '/10-duo-restart/,$p' | head -12
echo
say "提示：NRestarts 是累计计数，不会归零；看「之后有没有再涨」才准。"
say "回滚：sudo rm $OVERRIDE && sudo -u brejce XDG_RUNTIME_DIR=/run/user/$U systemctl --user daemon-reload && sudo -u brejce XDG_RUNTIME_DIR=/run/user/$U systemctl --user restart dms"
