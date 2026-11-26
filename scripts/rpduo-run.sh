#!/usr/bin/env bash
# rpduo-run.sh —— 把「设备侧脚本」送到掌机上、以 root 跑（宿主机侧用这个，别再手抄命令）。
#
# 用法:
#   ./scripts/rpduo-run.sh scripts/device-dms-repair.sh            # 透传参数（默认只 dry-run 的那个就还是 dry-run）
#   ./scripts/rpduo-run.sh scripts/device-dms-repair.sh --yes      # 真跑
#   ./scripts/rpduo-run.sh --host rpduo --no-sudo scripts/x.sh
#   ./scripts/rpduo-run.sh --print scripts/device-ssh-harden.sh --yes   # 只打印将执行的命令
#
# 设计要点 / 踩过的坑:
#   - 设备侧脚本（device-*.sh、esp-*.sh）假设「在掌机上以 root 跑」：它们要读 /proc/device-tree、
#     /dev/loop0p1、/etc/systemd/user，这些在宿主机上都不存在。所以本脚本只做三件事：
#     scp 到 /tmp → `ssh -t` 分配 tty（sudo 要口令提示）→ 跑完删远端临时文件（trap）。
#   - `ssh -t` 是必须的：不分配 tty 时 sudo 无法读口令，会直接报 "a terminal is required"。
#   - 远端临时名带本地 basename，避免覆盖设备上别的脚本；跑完即删，不留垃圾。
#   - 不做确认交互：确认交给被调脚本自己的 `--yes`（默认 dry-run 的脚本不加 --yes 就不会写）。
#   - 退出码透传：ssh 返回代码就是远端脚本的代码（set -e 下别用 || true 吞掉）。
#
# 退出码: 0 = 远端脚本成功；1 = 本地检查失败 / ssh 失败；远端脚本自身退出码原样透传。
set -euo pipefail

HOST="${RPUO_HOST:-rpduo}"
USE_SUDO=1
PRINT_ONLY=0
SCRIPT=""
ARGS=()

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m⚠\033[0m %s\n' "$*" >&2; }
die() { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
rpduo-run.sh —— 在掌机上（以 root）运行设备侧脚本

用法:
  ./scripts/rpduo-run.sh [选项] <脚本> [脚本参数...]

选项:
  --host NAME       ssh 主机名（默认 rpduo，也可用 RPUO_HOST）
  --no-sudo         不用 sudo（脚本自己已 root 时）
  --print           只打印将执行的命令，不连设备
  -h, --help        显示本帮助

例子:
  ./scripts/rpduo-run.sh scripts/device-dms-repair.sh                 # dry-run
  ./scripts/rpduo-run.sh scripts/device-dms-repair.sh --yes           # 应用
  ./scripts/rpduo-run.sh scripts/device-ssh-harden.sh --yes --no-lock-root
  ./scripts/rpduo-run.sh scripts/device-esp-verify.sh --yes

注意:
  - 设备侧脚本默认 dry-run，不加 --yes 不会写任何东西。
  - sshd 加固那类脚本会提示「别关当前窗口」，照提示做。
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?--host 需要参数}"; shift 2 ;;
    --host=*) HOST="${1#*=}"; shift ;;
    --no-sudo) USE_SUDO=0; shift ;;
    --print) PRINT_ONLY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) die "未知选项: $1（--help 看用法）" ;;
    *) SCRIPT="$1"; shift; break ;;
  esac
done
[[ -n "$SCRIPT" ]] || { usage >&2; exit 2; }
ARGS=("$@")

[[ -f "$SCRIPT" ]] || die "找不到本地脚本: $SCRIPT"
[[ -r "$SCRIPT" ]] || die "读不了本地脚本: $SCRIPT"

base="$(basename "$SCRIPT")"
remote="/tmp/rpduo-run-${base}"
prefix=""
(( USE_SUDO )) && prefix="sudo "

say "目标机    : $HOST"
say "本地脚本  : $SCRIPT"
say "远端路径  : $remote"
say "参数      : ${ARGS[*]:-(无)}"

if (( PRINT_ONLY )); then
  say "将执行:"
  printf '  scp %q %s:%s\n' "$SCRIPT" "$HOST" "$remote"
  printf '  ssh -t %s '\''%sbash %s %s; rc=$?; rm -f %s; exit $rc'\''\n' \
      "$HOST" "$prefix" "$remote" "${ARGS[*]}" "$remote"
  exit 0
fi

say "拷贝到设备…"
scp -q "$SCRIPT" "${HOST}:${remote}" || die "scp 失败（先确认 ssh $HOST 能通）"

remote_cmd="${prefix}bash ${remote}"
for a in "${ARGS[@]+"${ARGS[@]}"}"; do
  remote_cmd+=" $(printf '%q' "$a")"
done
# 跑完无论如何删远端临时文件，并透传远端退出码
remote_cmd="set +e; ${remote_cmd}; rc=\$?; rm -f ${remote}; exit \$rc"

say "在设备上执行（sudo 可能提示口令）…"
rc=0
ssh -t "$HOST" "$remote_cmd" || rc=$?
if (( rc == 0 )); then
  say "完成（远端 exit 0）"
else
  warn "远端脚本 exit $rc —— 按上面的输出处理，必要时看 /var/log/journal"
fi
exit "$rc"
