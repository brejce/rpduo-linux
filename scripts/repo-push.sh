#!/usr/bin/env bash
# repo-push.sh —— 把本地仓库推到私有 git remote 前先做安全预检（宿主侧运行）。
#
# 用法:
#   ./scripts/repo-push.sh git@github.com:you/rpduo-linux.git                 # dry-run：只预检+打印命令
#   ./scripts/repo-push.sh git@github.com:you/rpduo-linux.git --yes           # 预检全过后真推
#   ./scripts/repo-push.sh <url> --name upstream --branch main --yes
#   ./scripts/repo-push.sh --help
#
# 为什么要这样写 / 踩过的坑:
#   - 这个仓库里有 154M 的 niri-duo ELF、几 GB 的 kernel/downloads 产物，但 .gitignore 已经排除；
#     真正要防的是「误把大文件或凭据 commit 进去再推走」——一推出去就收不回来了。
#     所以推之前逐项检查：工作树干净、已跟踪文件无 >20MB、已跟踪文本无 shell 密码哈希/私钥/psk。
#   - 凭据扫描分两级：`$6$…`（/etc/shadow 哈希）和 `BEGIN … PRIVATE KEY`（私钥）**直接拒绝**，
#     因为这两类一旦进了 git 历史就等于泄露；`psk=…` 只当警告（文档里可能有占位示例），
#     `--yes` 显式确认后才继续。
#   - 工作树不干净就拒绝：避免把还没准备好/半成品的改动一起推上去（也让 commit 范围可控）。
#   - `--force` 默认不加；真需要覆盖远端时用 `--force-with-lease`（会先确认远端没被别人改过），
#     绝不用裸 `--force`，也绝不隐式 `--all/--tags` 把本地所有 ref 一起推。
#   - 推送前先确认本地分支存在（detached HEAD 会推错东西），推送后拿 `git ls-remote` 对照本地 HEAD，
#     避免「以为推成功了其实推的是旧分支」。
#
# 退出码:
#   0 = dry-run 预检全过 / 真推成功
#   1 = 预检失败（不干净、大文件、硬凭据、fsck 失败、分支不存在）或 git push 本身失败
#   2 = 用法错误（没给 URL、未知参数等）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
if [ -z "$REPO_ROOT" ]; then
  echo "❌ 这个脚本必须放在 git 仓库里（$SCRIPT_DIR 找不到 repo root）" >&2
  exit 1
fi
cd "$REPO_ROOT"

DRY=1
YES=0
FORCE=0
NAME="origin"
BRANCH=""
URL=""
BIG_LIMIT=$((20 * 1024 * 1024))   # >20MB 的已跟踪文件直接拒绝
PRE_FAIL=0

say()  { printf '\n== %s ==\n' "$*"; }
ok()   { echo "  ✅ $*"; }
warn() { echo "  ⚠ $*"; }
bad()  { echo "  ❌ $*"; PRE_FAIL=1; }
die()  { echo "❌ $*" >&2; exit 1; }

usage() {
  cat <<'EOF'
repo-push.sh —— 推 git 到私有 remote 前的预检 + 推送（在宿主机跑）

用法:
  ./scripts/repo-push.sh <remote-url> [选项]

必填:
  <remote-url>              git remote 地址，如 git@github.com:you/rpduo-linux.git

选项:
  --name NAME               remote 名（默认 origin）
  --branch BRANCH           要推的分支（默认=当前分支；detached HEAD 必须显式给）
  --dry-run                 只预检 + 打印将执行的命令（默认）
  --yes                     预检全过后真的 add/set-url + push
  --force                   用 --force-with-lease 覆盖远端（默认不加）
  -h, --help                显示本帮助

预检项（任一硬失败 → 拒绝推送，exit 1）:
  1) git status --porcelain 为空（工作树干净；注释/未跟踪文件也算脏）
  2) 已跟踪文件没有 >20MB 的（ls-tree 看 size；大产物应进 .gitignore）
  3) 已跟踪文本无真凭据：
       - $6$…（/etc/shadow 哈希）、BEGIN … PRIVATE KEY（私钥）→ 硬失败
       - psk=… → 警告（--yes 确认后可继续）
  4) git fsck --no-progress 通过
  5) 打印 .git 体积、git count-objects、最近 3 条 log

推送行为:
  - remote 不存在则 git remote add，已存在但 URL 不同则 set-url
  - git push -u <name> <branch>（只有显式 --force 才加 --force-with-lease）
  - 推完打印 remote URL，并用 git ls-remote --heads 对照本地 HEAD
  - 绝不隐式推 --all/--tags

退出码: 0=通过/成功；1=预检或推送失败；2=用法错误
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --yes)     DRY=0; YES=1 ;;
    --force)   FORCE=1 ;;
    --name)    NAME="${2:?--name 需要一个值}"; shift ;;
    --branch)  BRANCH="${2:?--branch 需要一个值}"; shift ;;
    -h|--help) usage; exit 0 ;;
    -*)        echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
    *)
      if [ -n "$URL" ]; then
        echo "只接受一个 remote URL，多余参数: $1" >&2; usage >&2; exit 2
      fi
      URL="$1"
      ;;
  esac
  shift
done

if [ -z "$URL" ] || [ -z "${URL// /}" ]; then
  usage >&2
  exit 2
fi
case "$URL" in
  -*) echo "URL 不能以 - 开头（防参数注入）: $URL" >&2; exit 2 ;;
esac
case "$NAME" in
  ""|-*) echo "remote 名非法: $NAME" >&2; exit 2 ;;
esac

if [ -z "$BRANCH" ]; then
  BRANCH="$(git symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  if [ -z "$BRANCH" ]; then
    echo "当前是 detached HEAD，请用 --branch 显式指定分支" >&2
    exit 2
  fi
fi
git show-ref --verify --quiet "refs/heads/$BRANCH" || die "本地没有分支 $BRANCH"

echo "仓库    : $REPO_ROOT"
echo "remote  : $NAME → $URL"
echo "分支    : $BRANCH（本地 HEAD $(git rev-parse --short "$BRANCH")）"
echo "模式    : $( [ "$DRY" = 1 ] && echo 'dry-run（只预检）' || echo '真推' )$( [ "$FORCE" = 1 ] && echo '，--force-with-lease' )"

# ------------------------------------------------------------- 预检 1: 工作树干净
say "预检 1/5: 工作树干净"
DIRTY="$(git status --porcelain)"
if [ -z "$DIRTY" ]; then
  ok "工作树干净"
else
  bad "工作树不干净（commit 或 stash 后再推）："
  printf '%s\n' "$DIRTY" | head -20 | sed 's/^/      /'
  n="$(printf '%s\n' "$DIRTY" | wc -l)"
  [ "$n" -gt 20 ] && echo "      …（共 $n 条）"
fi

# ------------------------------------------------------------- 预检 2: 大文件
say "预检 2/5: 已跟踪文件大小（阈值 >20MB 拒绝）"
BIG="$(git ls-tree -r -l HEAD 2>/dev/null | awk -v lim="$BIG_LIMIT" '$4 ~ /^[0-9]+$/ && $4 > lim {printf "%.1f MB  %s\n", $4/1048576, $5}')"
if [ -z "$BIG" ]; then
  ok "没有 >20MB 的已跟踪文件"
else
  bad "有 >20MB 的已跟踪文件（把它们从 git 里去掉并 .gitignore）："
  printf '%s\n' "$BIG" | head -20 | sed 's/^/      /'
fi
TRACKED_N="$(git ls-files | wc -l)"
echo "      已跟踪文件数: $TRACKED_N"

# ------------------------------------------------------------- 预检 3: 凭据
say "预检 3/5: 已跟踪文本里的凭据"
# 排除脚本自身：它的正则/注释里必然含 $6$、psk=、PRIVATE KEY 这些字面量，不排除会永远自我命中。
SELF_REL="$(git -C "$SCRIPT_DIR" rev-parse --show-prefix 2>/dev/null || true)$(basename "${BASH_SOURCE[0]}")"
EXCLUDES=()
[ -n "$SELF_REL" ] && EXCLUDES+=(":(exclude)$SELF_REL")
CRED_HITS="$(git grep -nI -E '\$6\$[./A-Za-z0-9]{8,}|psk=[^_ ]+|BEGIN [A-Z ]*PRIVATE KEY' -- . ${EXCLUDES[@]+"${EXCLUDES[@]}"} 2>/dev/null || true)"
HARD_N=0
SOFT_N=0
if [ -n "$CRED_HITS" ]; then
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if printf '%s' "$line" | grep -qE '\$6\$|PRIVATE KEY'; then
      HARD_N=$((HARD_N + 1))
      echo "      ❌ 硬凭据: $line" | cut -c1-200
    else
      SOFT_N=$((SOFT_N + 1))
      echo "      ⚠ psk= 命中: $line" | cut -c1-200
    fi
  done <<< "$CRED_HITS"
fi
if [ "$HARD_N" -gt 0 ]; then
  bad "发现 $HARD_N 处硬凭据（密码哈希/私钥）——必须先从工作树与历史里清掉"
else
  ok '无 $6$ 哈希 / 私钥'
fi
if [ "$SOFT_N" -gt 0 ]; then
  warn "$SOFT_N 处 psk= 命中（文档示例可忽略；真凭据请删）——真推需 --yes 确认"
else
  ok "无 psk= 命中"
fi

# ------------------------------------------------------------- 预检 4: fsck
say "预检 4/5: git fsck"
if FSCK_OUT="$(git fsck --no-progress 2>&1)"; then
  if [ -n "$FSCK_OUT" ]; then
    warn "fsck 有非致命输出（dangling 等通常无害）："
    printf '%s\n' "$FSCK_OUT" | head -10 | sed 's/^/      /'
  else
    ok "fsck 通过，无异常输出"
  fi
else
  bad "git fsck 失败："
  printf '%s\n' "$FSCK_OUT" | head -20 | sed 's/^/      /'
fi

# ------------------------------------------------------------- 预检 5: 体积 + log
say "预检 5/5: 仓库体积与最近提交"
du -sh .git 2>/dev/null | awk '{printf "      .git   : %s\n", $1}' || true
git count-objects -vH 2>/dev/null | grep -E '^(count|size-pack):' | sed 's/^/      /' || true
echo "      最近提交:"
git log --oneline -3 | sed 's/^/        /' || true

# ------------------------------------------------------------- 推送计划
say "计划"
REMOTE_EXISTS=0
if git remote get-url "$NAME" >/dev/null 2>&1; then
  REMOTE_EXISTS=1
  CUR_URL="$(git remote get-url "$NAME")"
  echo "  remote $NAME 已存在: $CUR_URL"
  if [ "$CUR_URL" = "$URL" ]; then
    echo "  → URL 相同，不需要 set-url"
  else
    echo "  → git remote set-url $NAME $URL"
  fi
else
  echo "  → git remote add $NAME $URL"
fi
PUSH_CMD="git push -u $NAME $BRANCH"
[ "$FORCE" = 1 ] && PUSH_CMD="git push --force-with-lease -u $NAME $BRANCH"
echo "  → $PUSH_CMD"
echo "  → git remote get-url $NAME && git ls-remote --heads $NAME"

if [ "$DRY" = 1 ]; then
  say "dry-run 结束（没有改 remote、没有 push）"
  if [ "$PRE_FAIL" = 1 ]; then
    echo "  上面有 ❌：真跑会被拒绝。修好后再: ./scripts/repo-push.sh $URL --yes" >&2
    exit 1
  fi
  echo "  预检全过。真推: ./scripts/repo-push.sh $URL --yes$( [ "$FORCE" = 1 ] && echo ' --force' )"
  exit 0
fi

# ------------------------------------------------------------- 真推
[ "$PRE_FAIL" = 0 ] || die "预检未通过，拒绝推送（见上面 ❌ 项）"
[ "$YES" = 1 ] || die "真跑需要 --yes（默认 dry-run 不写任何东西）"

say "推送"
if [ "$REMOTE_EXISTS" = 1 ]; then
  if [ "$(git remote get-url "$NAME")" != "$URL" ]; then
    git remote set-url "$NAME" "$URL"
    ok "已更新 remote $NAME → $URL"
  else
    ok "remote $NAME 已是 $URL"
  fi
else
  git remote add "$NAME" "$URL"
  ok "已添加 remote $NAME → $URL"
fi

PUSH_ARGS=(-u "$NAME" "$BRANCH")
[ "$FORCE" = 1 ] && PUSH_ARGS=(--force-with-lease "${PUSH_ARGS[@]}")
if git push "${PUSH_ARGS[@]}"; then
  ok "git push 成功"
else
  die "git push 失败（看上面 git 的报错；网络/权限/被拒的 ref 都可能）"
fi

LOCAL_SHA="$(git rev-parse HEAD)"
REMOTE_SHA="$(git ls-remote --heads "$NAME" "$BRANCH" | awk '{print $1; exit}')"
echo
echo "  remote URL : $(git remote get-url "$NAME")"
echo "  本地 HEAD  : $LOCAL_SHA"
echo "  远端 $BRANCH : ${REMOTE_SHA:-（未取到）}"
if [ "$REMOTE_SHA" = "$LOCAL_SHA" ]; then
  ok "远端 $BRANCH 与本地 HEAD 一致"
  exit 0
else
  warn "远端 $BRANCH（${REMOTE_SHA:-空}）与本地 HEAD（$LOCAL_SHA）不一致——可能 push 的是别的 commit，检查一下"
  exit 1
fi
