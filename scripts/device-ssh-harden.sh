#!/usr/bin/env bash
# device-ssh-harden.sh —— 关掉「局域网内用口令登 brejce」这个唯一暴露面，并处置 root 口令。
#
# 用法（在掌机上，root）:
#   sudo bash device-ssh-harden.sh                 # dry-run：打印现状 + 计划
#   sudo bash device-ssh-harden.sh --yes           # 写 drop-in + 锁 root 口令 + reload sshd
#   sudo bash device-ssh-harden.sh --yes --no-lock-root   # 只关密码登录，不锁 root 口令
#   sudo bash device-ssh-harden.sh --yes --allow-password # 显式保留口令登录（基本别用）
#
# 为什么这么修（2026-11-26 只读核对结论）:
#   - 实际暴露面比审核报告初版写的窄：`PermitRootLogin` 未显式设置 → OpenSSH 默认
#     `prohibit-password`（root 没装 authorized_keys，等于登不进）；`KbdInteractiveAuthentication no`
#     （Arch 的 99-archlinux.conf）；root 有真实 SHA-512 口令哈希，但口令值未知。
#   - 真正缺的只有一条：`PasswordAuthentication` 未显式设置 → OpenSSH 默认 yes，
#     即同一局域网内任何人可以对 brejce 试口令（brejce 在 wheel，且 sudo 要口令）。
#   - 我们的 ssh 全程 `BatchMode=yes` 能连 → 密钥登录已被证明可用，这是改动安全的依据。
#   - 锁 root 口令（passwd -l root）不影响 sudo：sudo 验的是 brejce 自己的口令。
#
# 只动: /etc/ssh/sshd_config.d/10-hardening.conf（新建/覆盖，旧的会备份）；root 口令锁定状态。
# 不动: /etc/ssh/sshd_config、99-archlinux.conf、authorized_keys、brejce 的口令。
#
# ⚠ 跑完**不要立刻关当前 ssh 窗口**：先另开一个窗口验证密钥能登（下面会打印命令）。
#   万一被锁，掌机物理键盘 Ctrl+Alt+F2 进 getty@tty2 登录后执行打印的回滚命令。
set -euo pipefail

DO_APPLY=0
LOCK_ROOT=1
ALLOW_PASSWORD=0
FORCE=0
CONF=/etc/ssh/sshd_config.d/10-hardening.conf

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m⚠\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
device-ssh-harden.sh —— 关 sshd 口令登录 + 处置 root 口令

用法:
  sudo bash device-ssh-harden.sh [选项]

选项:
  --dry-run          只打印现状与计划（默认）
  --yes              真的应用（写 drop-in、锁 root 口令、reload sshd）
  --no-lock-root     不执行 passwd -l root（只关 sshd 密码登录）
  --allow-password   显式保留 PasswordAuthentication yes（仅在确认不要密钥时用）
  --force            跳过机型 guard
  -h, --help         显示本帮助

写入的配置:
  /etc/ssh/sshd_config.d/10-hardening.conf
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PermitRootLogin no

回滚:
  sudo rm /etc/ssh/sshd_config.d/10-hardening.conf && sudo sshd -t && sudo systemctl reload sshd
  （root 口令若已锁：sudo passwd -u root 可解锁）
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DO_APPLY=0; shift ;;
    --yes) DO_APPLY=1; shift ;;
    --no-lock-root) LOCK_ROOT=0; shift ;;
    --allow-password) ALLOW_PASSWORD=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知选项: $1（--help 看用法）" ;;
  esac
done

# ---- 机型 guard ----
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

# ---- 前置检查：必须有可用的密钥登录，否则不能关口令 ----
say "前置检查"
ak=/home/brejce/.ssh/authorized_keys
if [[ -f "$ak" ]] && [[ -s "$ak" ]]; then
  keys=$(grep -cE '^(ssh-|ecdsa-|sk-)' "$ak" || true)
  printf '  brejce authorized_keys: %s 个密钥（%s）\n' "${keys:-0}" "$ak"
  (( keys > 0 )) || { warn "authorized_keys 里没有可用密钥 → 绝不能再关口令登录"; ALLOW_PASSWORD=1; }
else
  warn "找不到 $ak 或为空 → 不解口令登录会把你自己锁在外面"
  ALLOW_PASSWORD=1
fi
printf '  authorized_keys 权限: %s（应为 600）\n' "$(stat -c %a "$ak" 2>/dev/null || echo '?')"

# 当前有效配置（sshd -T 需要 root；dry-run 非 root 时跳过）
if (( EUID == 0 )); then
  say "当前 sshd 有效配置"
  sshd -T 2>/dev/null | grep -iE '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|pubkeyauthentication|authorizedkeysfile) ' | sed 's/^/  /'
else
  warn "非 root：跳过 sshd -T，仅按配置文件推断（dry-run 建议用 sudo 跑）"
  grep -rhiE '^(passwordauthentication|permitrootlogin)' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null | sed 's/^/  静态配置: /' || true
fi
printf '  root 口令状态: %s（locked 即已锁）\n' "$(passwd -S root 2>/dev/null | cut -d' ' -f2 || echo '需 root')"
printf '  现有 drop-in: %s\n' "$(ls /etc/ssh/sshd_config.d/ 2>/dev/null | tr '\n' ' ')"
printf '  当前会话来源: %s\n' "${SSH_CONNECTION:-（不是 ssh 会话）}"

# ---- 计划 ----
echo
say "计划"
if (( ALLOW_PASSWORD )); then
  warn "保持口令登录开启（--allow-password 或前置检查未通过）—— 本次只处理 root 口令"
  printf '  1) 不写 %s\n' "$CONF"
else
  printf '  1) 写 %s：PasswordAuthentication no / KbdInteractiveAuthentication no / PermitRootLogin no\n' "$CONF"
fi
if (( LOCK_ROOT )); then
  printf '  2) passwd -l root（锁 root 口令；sudo 仍用 brejce 口令，不受影响）\n'
else
  printf '  2) 不锁 root 口令（--no-lock-root）\n'
fi
printf '  3) sshd -t 预检 → systemctl reload sshd（不断开现有连接）\n'
printf '  4) 复核 sshd -T，并打印新窗口验证命令\n'

if (( ! DO_APPLY )); then
  echo
  warn "这是 dry-run。确认无误后：sudo bash $0 --yes"
  exit 0
fi

# ---- 写配置（带备份与回滚）----
wrote_conf=0
if (( ! ALLOW_PASSWORD )); then
  say "写 $CONF"
  install -d -m 0755 "$(dirname "$CONF")"
  if [[ -f "$CONF" ]]; then
    cp -a "$CONF" "${CONF}.bak-$(date +%Y%m%d-%H%M%S)"
    say "旧文件已备份"
  fi
  cat > "$CONF" <<'CONFEOF'
# duo: 只允许密钥登录（2026-11-26 由 scripts/device-ssh-harden.sh 写入）。
# 依据：我们的 ssh 全程 BatchMode=yes 可用 → 密钥登录已验证；关掉口令登录后
# 局域网内对 brejce(wheel) 的口令爆破面消失。删掉本文件即可回滚。
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
CONFEOF
  chmod 0644 "$CONF"
  wrote_conf=1
fi

# ---- 预检：配置必须能通过，否则立即回滚并退出 ----
say "sshd -t 预检"
if ! sshd -t; then
  if (( wrote_conf )); then
    rm -f "$CONF"; warn "sshd -t 失败 → 已删除新配置，未做任何改动"
  fi
  die "sshd 配置不合法，已中止（原配置未动）"
fi
say "配置合法"

# ---- 锁 root 口令 ----
if (( LOCK_ROOT )); then
  say "锁 root 口令（passwd -l root）"
  if passwd -S root 2>/dev/null | grep -q '^root L'; then
    say "root 口令已是 locked 状态，跳过"
  else
    passwd -l root
    printf '  root 口令状态: %s\n' "$(passwd -S root 2>/dev/null | cut -d' ' -f2 || echo '?')"
  fi
fi

# ---- reload ----
say "reload sshd（现有连接不受影响）"
systemctl reload sshd || die "reload 失败（配置已通过 sshd -t，可能是 sshd 没在跑：systemctl status sshd）"

echo
say "生效配置复核"
sshd -T 2>/dev/null | grep -iE '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|pubkeyauthentication) ' | sed 's/^/  /'
echo
say "现在请在**另一个窗口**验证密钥登录（成功后再关本窗口）:"
printf '  ssh -o BatchMode=yes %s true && echo OK\n' "${RPUO_HOST:-rpduo}"
echo
warn "如果新窗口连不上：别关当前窗口，执行回滚 ——"
printf '  sudo rm %s && sudo sshd -t && sudo systemctl reload sshd\n' "$CONF"
printf '  （root 口令解锁：sudo passwd -u root）\n'
warn "已无 ssh 可用时：掌机物理键盘 Ctrl+Alt+F2 进 getty@tty2 登录（该 tty 一直开着就是为这个）。"
