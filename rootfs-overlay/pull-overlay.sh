#!/usr/bin/env bash
# pull-overlay.sh — 从 Retroid Pocket Duo 重新拉取 MANIFEST.tsv 里列出的配置层文件。
#
# 用途：设备上改过配置后跑一次，把 files/ 镜像与 MANIFEST 的 mode/sha256 刷新。
# 设备是**唯一真源**，本脚本只读设备（ssh + tar），绝不写设备。
#
# 用法：
#   ./pull-overlay.sh                 # 只刷新配置层（几十个 KB，秒级）
#   ./pull-overlay.sh --local-bin     # 附带刷新 local-bin/（niri-duo 161MB + niri-src 源码 tar，约 170MB）
#   ./pull-overlay.sh --dry-run       # 只打印将拉取的路径，不连设备
#   RP_DUO_SSH=rpduo ./pull-overlay.sh   # 覆盖 ssh 目标（默认 rpduo）
#
# MANIFEST.tsv 格式（4 列，TAB 分隔，无表头）：
#   <绝对路径>\t<8 进制模式>\t<sha256>\t<说明>
# 说明列的前缀决定文件归属与安装策略：
#   [stale]            → 存 files/stale/<路径>，apply 永不安装（陈旧/未 include 的文件）
#   [optional-secret]  → 存 files/optional/secrets/<路径>，apply 默认跳过（--install-secrets 才装）
#   其他               → 存 files/<路径>，apply 正常安装
# 符号链接行的 sha256 固定写 "-"，模式 777，说明列以 "symlink -> <目标>; " 开头。
#
# 新增要纳管的文件：在 MANIFEST.tsv 追加一行（mode 填 000、sha 填 -），再跑本脚本即可。
set -euo pipefail

REMOTE="${RP_DUO_SSH:-rpduo}"
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$HERE/MANIFEST.tsv"
FILES="$HERE/files"
LOCAL_BIN="$HERE/local-bin"

DRY_RUN=0
DO_LOCAL_BIN=0

die()  { printf '错误: %s\n' "$*" >&2; exit 1; }
step() { printf '\n== %s\n' "$*"; }
info() { printf '   %s\n' "$*"; }

usage() {
    sed -n '2,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while (($#)); do
    case "$1" in
        --local-bin) DO_LOCAL_BIN=1 ;;
        --dry-run)   DRY_RUN=1 ;;
        -h|--help)   usage; exit 0 ;;
        *)           die "未知参数: $1（--help 看用法）" ;;
    esac
    shift
done

[[ -f "$MANIFEST" ]] || die "找不到 $MANIFEST"
[[ -d "$FILES" ]] || die "找不到 $FILES（仓库损坏？）"

# ---- 0. 连通性（--dry-run 不联网） ----------------------------------------
if (( DRY_RUN == 0 )); then
    step "检查 ssh 连通性（$REMOTE）"
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$REMOTE" true \
        || die "ssh $REMOTE 不通（设备没开机/不在同一网络？）"
    info "ok"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ---- 1. 按 tag 分组 --------------------------------------------------------
awk -F'\t' 'NF >= 4 && $4 ~ /^\[stale\]/            {print "stale\t" $1; next}
           NF >= 4 && $4 ~ /^\[optional-secret\]/  {print "secret\t" $1; next}
           NF >= 4                                 {print "file\t" $1}' \
    "$MANIFEST" > "$TMP/rows.tsv"

paths_of() { awk -F'\t' -v t="$1" '$1 == t {print $2}' "$TMP/rows.tsv"; }
prefix_of() {
    case "$1" in
        stale)  printf '%s/stale' "$FILES" ;;
        secret) printf '%s/optional/secrets' "$FILES" ;;
        file)   printf '%s' "$FILES" ;;
    esac
}

# ---- 2. 一次 tar 传输拉一组（保留 symlink 与权限位，缺失文件不致命） ------
fetch_group() {
    local tag="$1" dest list
    dest="$(prefix_of "$tag")"
    list="$TMP/list.$tag"
    paths_of "$tag" | sed 's|^/||' > "$list"

    if [[ ! -s "$list" ]]; then
        info "$tag: 0 个，跳过"
        return 0
    fi

    step "拉取 $tag 组：$(wc -l < "$list") 个路径 → ${dest#"$HERE"/}/"
    mkdir -p "$dest"
    while IFS= read -r p; do info "+ /$p"; done < "$list"
    (( DRY_RUN == 0 )) || return 0

    # 远端 cd / 后按相对路径打包，NUL 分隔传给远端 tar（中文/空格文件名安全）；
    # --ignore-failed-read：个别文件读不到（如 root-only）不中断整批
    tr '\n' '\0' < "$list" |
        ssh -o BatchMode=yes "$REMOTE" 'cd / && tar --ignore-failed-read --null -cf - -T -' |
        tar --no-same-owner -xpf - -C "$dest"
}

# 注意：tr 生成 NUL 分隔，避免文件名里的空格/中文导致 tar 解析错位。
fetch_group file
fetch_group stale
fetch_group secret

# ---- 3. 重算 mode/sha256，原地重写 MANIFEST（保留顺序与说明） -------------
if (( DRY_RUN == 0 )); then
    step "重算 mode / sha256 并更新 MANIFEST.tsv"
    out="$TMP/MANIFEST.new"
    : > "$out"
    fetched=0
    links=0
    total=0
    missing=()

    while IFS=$'\t' read -r p mode sha desc; do
        [[ -n "${p:-}" ]] || continue
        case "$desc" in
            \[stale\]*)           src="$FILES/stale$p" ;;
            \[optional-secret\]*) src="$FILES/optional/secrets$p" ;;
            *)                    src="$FILES$p" ;;
        esac

        if [[ -L "$src" ]]; then
            mode="$(stat -c %a "$src")"
            sha="-"
            links=$(( links + 1 ))
        elif [[ -f "$src" ]]; then
            mode="$(stat -c %a "$src")"
            sha="$(sha256sum -- "$src" | cut -d' ' -f1)"
            total=$(( total + $(stat -c %s "$src") ))
        else
            missing+=("$p")
            printf '   ! 缺失，从 MANIFEST 移除: %s\n' "$p" >&2
            continue
        fi
        printf '%s\t%s\t%s\t%s\n' "$p" "$mode" "$sha" "$desc" >> "$out"
        fetched=$(( fetched + 1 ))
    done < "$MANIFEST"

    # 用临时文件 + mv，避免中途失败留下半个 MANIFEST
    mv -f "$out" "$MANIFEST"
    info "MANIFEST.tsv: $fetched 行（symlink $links 个 + 普通文件 $(( fetched - links )) 个）"
    info "files/ 净大小: $total 字节（$(( total / 1024 )) KiB）"
    if (( ${#missing[@]} )); then
        info "缺失/读不到（需 root？）: ${missing[*]}"
    fi
fi

# ---- 4. 可选：刷新 local-bin/（不进 git，但必须有，防 eMMC 坏） -----------
refresh_local_bin() {
    [[ -d "$LOCAL_BIN" ]] || mkdir -p "$LOCAL_BIN"

    step "拉取 /usr/local/bin/niri-duo（161MB，约 1 分钟）"
    if (( DRY_RUN == 1 )); then
        info "would: scp $REMOTE:/usr/local/bin/niri-duo $LOCAL_BIN/niri-duo"
    else
        scp -q "$REMOTE:/usr/local/bin/niri-duo" "$LOCAL_BIN/niri-duo.tmp"
        mv -f "$LOCAL_BIN/niri-duo.tmp" "$LOCAL_BIN/niri-duo"
        info "niri-duo: $(stat -c %s "$LOCAL_BIN/niri-duo") 字节 sha256 $(sha256sum "$LOCAL_BIN/niri-duo" | cut -d' ' -f1)"
    fi

    step "打包设备 ~/niri-src（排除 target/，含 .git 与未提交改动）"
    if (( DRY_RUN == 1 )); then
        info "would: ssh $REMOTE 'cd ~/niri-src && tar czf - --exclude=target .' > niri-src.tar.gz"
    else
        ssh -o BatchMode=yes "$REMOTE" 'cd ~/niri-src && tar czf - --exclude=target .' \
            > "$LOCAL_BIN/niri-src.tar.gz.tmp"
        mv -f "$LOCAL_BIN/niri-src.tar.gz.tmp" "$LOCAL_BIN/niri-src.tar.gz"
        info "niri-src.tar.gz: $(stat -c %s "$LOCAL_BIN/niri-src.tar.gz") 字节"
    fi

    if (( DRY_RUN == 0 )); then
        ( cd "$LOCAL_BIN" && sha256sum niri-duo niri-src.tar.gz > SHA256SUMS )
        step "local-bin/SHA256SUMS"
        sed 's/^/   /' "$LOCAL_BIN/SHA256SUMS"
    fi
}

if (( DO_LOCAL_BIN )); then
    refresh_local_bin
fi

step "完成"
(( DRY_RUN == 1 )) && info "（--dry-run：未连接设备、未改动任何文件）"
