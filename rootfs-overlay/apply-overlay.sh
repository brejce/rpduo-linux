#!/usr/bin/env bash
# apply-overlay.sh — 把 rootfs-overlay/files/ 里的配置层安装到目标 rootfs（或本机 /）。
#
# 只安装 MANIFEST.tsv 里列出的路径，逐条校验 sha256；symlink 按 MANIFEST 里的目标重建。
# 说明列带 [stale] 的永不安装（陈旧/未被 include 的文件），带 [optional-secret] 的默认跳过。
#
# 用法：
#   sudo ./apply-overlay.sh                              # 装到本机 /（Arch 新装/救援盘里重建）
#   sudo ./apply-overlay.sh --root /mnt/rootfs           # 装到挂载好的目标 rootfs
#   ./apply-overlay.sh --root /tmp/ovtest --dry-run      # 只打印，不写盘（不需要 root）
#   sudo ./apply-overlay.sh --enable-units               # 装完顺带 daemon-reload + 重建 .wants 链接
#   sudo ./apply-overlay.sh --install-secrets            # 连 files/optional/secrets/ 也装（默认不装）
#   sudo ./apply-overlay.sh --force                      # sha256 不匹配也照装（源文件被改过时）
#
# 幂等：可反复跑。文件用 install -D -m <MANIFEST 模式> 覆盖安装，symlink 用 ln -sfn 重建。
# 注意：本脚本只碰 MANIFEST 内路径，绝不删除目标 rootfs 里的其它文件。
set -euo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$HERE/MANIFEST.tsv"
ROOT="/"
DRY_RUN=0
ENABLE_UNITS=0
INSTALL_SECRETS=0
FORCE=0

die()  { printf '错误: %s\n' "$*" >&2; exit 1; }
step() { printf '\n== %s\n' "$*"; }
info() { printf '   %s\n' "$*"; }

usage() { sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while (($#)); do
    case "$1" in
        --root)              [[ -n "${2:-}" ]] || die "--root 需要参数"; ROOT="$2"; shift ;;
        --root=*)            ROOT="${1#--root=}" ;;
        --dry-run)           DRY_RUN=1 ;;
        --enable-units)      ENABLE_UNITS=1 ;;
        --install-secrets)   INSTALL_SECRETS=1 ;;
        --force)             FORCE=1 ;;
        -h|--help)           usage; exit 0 ;;
        *)                   die "未知参数: $1（--help 看用法）" ;;
    esac
    shift
done

[[ -f "$MANIFEST" ]] || die "找不到 $MANIFEST"
if [[ ! -d "$ROOT" ]]; then
    (( DRY_RUN == 1 )) || die "--root 目录不存在: $ROOT"
    printf '提示: --dry-run 且 --root 目录不存在，仅打印将写入的路径\n' >&2
fi
ROOT="${ROOT%/}"                       # "/" → ""；/mnt/rootfs → /mnt/rootfs

run() { # 包一层，--dry-run 时只打印
    if (( DRY_RUN == 1 )); then
        printf '   would: %s\n' "$*"
    else
        "$@"
    fi
}

# 目标 rootfs 下的绝对路径 → 实际写入路径
dest_of() { printf '%s%s' "$ROOT" "$1"; }

# /home/brejce/... 这类路径：root 下装完把属主改回该用户（用户不存在就跳过）
fix_owner() {
    local p="$1"
    [[ $EUID -eq 0 && -z "$ROOT" ]] || return 0
    [[ "$p" == /home/*/* ]] || return 0
    local u="${p#/home/}"; u="${u%%/*}"
    id -u "$u" &>/dev/null || return 0
    run chown "$u:$u" "$(dest_of "$p")"
}

# ---- 0. 收集并检查源文件 ---------------------------------------------------
step "读取 MANIFEST.tsv 并校验源文件（$MANIFEST）"
n_file=0; n_link=0; n_stale=0; n_secret=0; bad=0; missing=0
while IFS=$'\t' read -r p mode sha desc; do
    [[ -n "${p:-}" ]] || continue
    [[ "$p" == /* && "$p" != *"/../"* ]] || die "MANIFEST 路径非法（必须是 / 开头且不含 ..）: $p"

    case "$desc" in
        \[stale\]*)           n_stale=$((n_stale+1)); continue ;;
        \[optional-secret\]*)
            if (( INSTALL_SECRETS == 0 )); then n_secret=$((n_secret+1)); continue; fi
            src="$HERE/files/optional/secrets$p" ;;
        *)                    src="$HERE/files$p" ;;
    esac

    if [[ ! -e "$src" && ! -L "$src" ]]; then
        printf '   ! 源文件缺失，跳过: %s\n' "$src" >&2
        missing=$((missing+1)); continue
    fi

    if [[ -L "$src" ]]; then
        n_link=$((n_link+1))
    else
        n_file=$((n_file+1))
        if (( FORCE == 0 )) && [[ "$sha" != "-" ]]; then
            actual="$(sha256sum -- "$src" | cut -d' ' -f1)"
            if [[ "$actual" != "$sha" ]]; then
                printf '   ! sha256 不匹配（本地文件被改过？）: %s\n' "$p" >&2
                printf '     MANIFEST=%s 实际=%s（确认真身无误后加 --force）\n' "$sha" "$actual" >&2
                bad=$((bad+1))
            fi
        fi
    fi
done < "$MANIFEST"

info "待安装：$n_file 个文件 + $n_link 个 symlink；跳过 stale $n_stale 个、secret $n_secret 个（--install-secrets 才装）"
(( missing == 0 )) || info "源文件缺失 $missing 个（见上）"
(( bad == 0 )) || { (( FORCE == 1 )) || die "有 $bad 个文件 sha256 与 MANIFEST 不一致，中止（加 --force 强制）"; }

# ---- 1. 先装普通文件（保证 symlink 目标先就位） ----------------------------
step "安装文件 → ${ROOT:-/}"
while IFS=$'\t' read -r p mode sha desc; do
    [[ -n "${p:-}" ]] || continue
    case "$desc" in
        \[stale\]*) continue ;;
        \[optional-secret\]*) (( INSTALL_SECRETS == 1 )) || continue; src="$HERE/files/optional/secrets$p" ;;
        *) src="$HERE/files$p" ;;
    esac
    [[ -f "$src" && ! -L "$src" ]] || continue
    d="$(dest_of "$p")"
    run install -D -m "$mode" -- "$src" "$d"
    fix_owner "$p"
done < "$MANIFEST"

# ---- 2. 再装 symlink ------------------------------------------------------
step "重建 symlink"
while IFS=$'\t' read -r p mode sha desc; do
    [[ -n "${p:-}" ]] || continue
    case "$desc" in
        \[stale\]*) continue ;;
        \[optional-secret\]*) (( INSTALL_SECRETS == 1 )) || continue; src="$HERE/files/optional/secrets$p" ;;
        *) src="$HERE/files$p" ;;
    esac
    [[ -L "$src" ]] || continue
    target="$(readlink "$src")"
    d="$(dest_of "$p")"
    # 覆盖旧的普通文件/symlink：先删再建，避免 ln -sfn 往目录里塞
    run mkdir -p -- "$(dirname -- "$d")"
    if (( DRY_RUN == 0 )) && [[ -e "$d" && ! -L "$d" ]]; then rm -f -- "$d"; fi
    run ln -sfn -- "$target" "$d"
    fix_owner "$p"
    printf '   %s -> %s\n' "$p" "$target"
done < "$MANIFEST"

# ---- 3. --enable-units ----------------------------------------------------
# 说明：开机启用状态本身就是 .wants/ 里的 symlink，上面第 2 步已经重建了；
# 这一步额外做 daemon-reload / udev reload，并对 .wants 条目再跑一次 systemctl enable（幂等）。
if (( ENABLE_UNITS == 1 )); then
    step "启用 systemd 单元（--enable-units）"
    units=()
    while IFS=$'\t' read -r p mode sha desc; do
        [[ -n "${p:-}" ]] || continue
        case "$desc" in \[stale\]*|\[optional-secret\]*) continue ;; esac
        case "$p" in
            *".wants/"*|*".requires/"*) units+=("$(basename -- "$p")") ;;
        esac
    done < "$MANIFEST"

    for u in "${units[@]}"; do
        case "$u" in
            # 用户会话单元无法在系统级 enable，交给登录后的 systemctl --user
            duopad.service|dms.service)
                info "用户单元 $u：由 /home/<user>/.config/systemd/user/graphical-session.target.wants/ 里的 symlink 启用"
                continue ;;
        esac
        if [[ -z "$ROOT" ]]; then
            run systemctl enable "$u"
        else
            run systemctl --root="$ROOT" enable "$u"
        fi
    done

    if [[ -z "$ROOT" ]]; then
        run systemctl daemon-reload
        run udevadm control --reload
        info "已 daemon-reload / udev reload；改动要在下次启动或对应服务重启后生效"
    else
        info "目标 rootfs 不是当前运行的系统：首次启动时会自动 daemon-reload"
    fi
fi

# ---- 4. 收尾 --------------------------------------------------------------
step "完成"
if (( DRY_RUN == 1 )); then
    info "（--dry-run：未写入任何文件）"
else
    info "已安装到 ${ROOT:-/}：文件 $n_file 个 + symlink $n_link 个"
    if (( n_file + n_link > 0 )); then
        cat <<'EOF'
   生效方式：
     - 桌面/输入/音频：注销重登或 restart 对应服务
     - 风扇/背光/unit 改动：sudo systemctl restart <unit>，或直接重启
     - niri 配置：niri validate -c ~/.config/niri/config-duo.kdl（先验证再重登）
EOF
    fi
fi
