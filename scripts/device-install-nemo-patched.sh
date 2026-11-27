#!/usr/bin/env bash
# 在掌机（Arch Linux ARM / aarch64）上构建并安装「隐藏文件淡显」版 Nemo
#
#   fork:   https://github.com/brejce/nemo   分支 hidden-dim-6.6.4（基于上游 6.6.4，4 个代码提交）
#   安装:   /usr/local（不经过 pacman，靠路径优先级遮蔽系统版 /usr/bin/nemo）
#
# 用法（在掌机上跑）：
#   bash ~/install-nemo-patched.sh --check      # 只检查环境（不需要 root）
#   sudo bash ~/install-nemo-patched.sh         # 全流程：装依赖 → clone → 编译 → 安装 → 桌面文件修正
#   bash ~/install-nemo-patched.sh --build-only # 只编译到 ~/nemo-src/build（不安装、不用 root）
#
# 依赖说明：
#   · 构建：meson / ninja / gobject-introspection，以及 nemo 的头文件依赖。
#     Arch 不拆 -devel 包：gtk3 / glib2 / json-glib / pango / libx11 / libexif 装主包即有头文件。
#   · 运行时：装系统 nemo 把 gvfs / cinnamon-desktop / xapp / libexif / libnotify / python 拉齐，
#     再用 /usr/local/bin/nemo 遮蔽系统二进制。
set -euo pipefail

BRANCH=${BRANCH:-hidden-dim-6.6.4}
REPO=${REPO:-https://github.com/brejce/nemo.git}
PREFIX=${PREFIX:-/usr/local}

MODE=full
case "${1:-}" in
  --check) MODE=check ;;
  --build-only) MODE=build ;;
  "" | --install) MODE=full ;;
  -h | --help) sed -n '1,20p' "$0"; exit 0 ;;
  *) echo "未知参数：$1（用 --help）" >&2; exit 2 ;;
esac

say() { printf '\033[36m> %s\033[0m\n' "$*"; }
die() { printf '\033[31m!! %s\033[0m\n' "$*" >&2; exit 1; }

[[ $(uname -m) == aarch64 ]] || die "需要在掌机上跑（aarch64），当前 $(uname -m)"
(( EUID == 0 )) && TARGET_USER=${SUDO_USER:-root} || TARGET_USER=$(id -un)
TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
[[ -n $TARGET_HOME ]] || die "找不到用户 $TARGET_USER 的家目录"
SRC=${SRC:-$TARGET_HOME/nemo-src}

as_user() { runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" PATH="/usr/local/bin:/usr/bin:/bin" "$@"; }

if [[ $MODE != check ]] && (( EUID != 0 )); then
  say "以普通用户运行：只编译不安装（等价 --build-only）"
  MODE=build
fi

say "目标：$PREFIX/bin/nemo（分支 $BRANCH），源码 $SRC，用户 $TARGET_USER"

# ── 1. 依赖 ────────────────────────────────────────────────────────────────
if [[ $MODE == check || $MODE == full ]]; then
  say "检查构建/运行依赖…"
  miss=()
  for t in meson ninja gcc pkg-config git g-ir-scanner gdbus-codegen intltool-merge; do command -v "$t" >/dev/null 2>&1 || miss+=("$t"); done
  for pc in gtk+-3.0 glib-2.0 gobject-introspection-1.0 cinnamon-desktop xapp json-glib-1.0 libexif libgsf-1 exempi-2.0; do
    pkg-config --exists "$pc" 2>/dev/null || miss+=("$pc")
  done
  if ((${#miss[@]})); then
    say "缺：${miss[*]}"
    [[ $MODE == check ]] && die "缺依赖；sudo bash $0 会自动装（meson ninja gobject-introspection intltool + 运行时库）"
    say "安装依赖（pacman，约 60–90 MB）…"  # glib2-devel 提供 /usr/bin/gdbus-codegen
    # 镜像 db 比文件新的问题（bfsu 上 xapp/python-markdown/nemo 的 tarball 404）：
    # 切到清华/中科大镜像并刷新 db。原 mirrorlist 自动备份，可随时还原。
    ML=/etc/pacman.d/mirrorlist
    if ! grep -q "mirrors.tuna.tsinghua.edu.cn/archlinuxarm" "$ML" 2>/dev/null; then
      cp -a "$ML" "$ML.bak-$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
      cat > "$ML" <<'ML_EOF'
# Arch Linux ARM 镜像（device-install-nemo-patched.sh 自动写入；原文件已备份为 mirrorlist.bak-*）
Server = https://mirrors.tuna.tsinghua.edu.cn/archlinuxarm/$arch/$repo
Server = https://mirrors.ustc.edu.cn/archlinuxarm/$arch/$repo
ML_EOF
      say "已切换 ALARM 镜像为 tuna/ustc（原 mirrorlist 已备份）"
    fi
    pacman -Syy --noconfirm || die "刷新 pacman 数据库失败"
    # 注意：不装系统 nemo 包（镜像里 6.8.4-3 的 tarball 常 404，而且我们要的是自己编的 6.6.4 补丁版）。
    # 只装「构建工具 + 补丁版 nemo 的运行时/头文件依赖」。
    pacman -S --needed --noconfirm \
      meson ninja gobject-introspection glib2-devel intltool \
      gvfs libexif exempi libnotify libgsf cinnamon-desktop xapp xapp-symbolic-icons python-gobject udisks2
  else
    say "依赖齐全，无需安装"
  fi
fi

# ── 2. 取源码（以目标用户身份，避免 root 拥有的源码树）──────────────────────
if [[ ! -d $SRC/.git ]]; then
  say "clone $REPO（分支 $BRANCH）→ $SRC"
  as_user git clone --depth 1 -b "$BRANCH" "$REPO" "$SRC"
else
  say "复用已有源码树 $SRC（更新到 origin/$BRANCH）"
  as_user git -C "$SRC" fetch --depth 1 origin "$BRANCH" >/dev/null 2>&1 || true
  as_user git -C "$SRC" checkout -q "$BRANCH"
  as_user git -C "$SRC" reset -q --hard "origin/$BRANCH" 2>/dev/null || true
fi
as_user git -C "$SRC" log --oneline -1

# ── 3. 编译（以目标用户身份）───────────────────────────────────────────────
BUILD=$SRC/build
if [[ ! -f $BUILD/build.ninja ]]; then
  say "meson setup（prefix=$PREFIX）…"
  as_user meson setup "$BUILD" "$SRC" --prefix="$PREFIX" --libdir=lib --buildtype=release
else
  say "复用已有 build 目录"
fi
say "ninja 编译（-j$(nproc)）…"
as_user ninja -C "$BUILD" -j"$(nproc)"

if [[ $MODE == build ]]; then say "编译完成：$BUILD/src/nemo（未安装）"; exit 0; fi

# ── 4. 安装到 /usr/local（root）────────────────────────────────────────────
say "安装到 $PREFIX（遮蔽 /usr/bin/nemo）…"
ninja -C "$BUILD" install

# ── 4.5 让动态链接器认识 /usr/local/lib ────────────────────────────────────
# Arch 默认的 ld.so.conf 不包含 /usr/local/lib（Debian 才包含），不处理会报
# "libnemo-extension.so.1: cannot open shared object file"。
if ! grep -rqs "^/usr/local/lib$" /etc/ld.so.conf /etc/ld.so.conf.d/ 2>/dev/null; then
  say "写入 /etc/ld.so.conf.d/zz-nemo-local.conf（/usr/local/lib）…"
  echo "/usr/local/lib" > /etc/ld.so.conf.d/zz-nemo-local.conf
fi
ldconfig
say "ldconfig 完成"

# ── 5. 桌面文件：Exec 用绝对路径 + 用户级副本 ─────────────────────────────
say "修正 desktop 文件（Exec=绝对路径，补用户级副本）…"
shopt -s nullglob
for f in "$PREFIX"/share/applications/nemo*.desktop; do
  sed -i -E "s#^Exec=nemo( |\$)#Exec=$PREFIX/bin/nemo\1#" "$f"
  install -d -o "$TARGET_USER" -g "$TARGET_USER" "$TARGET_HOME/.local/share/applications"
  install -o "$TARGET_USER" -g "$TARGET_USER" -m 644 "$f" "$TARGET_HOME/.local/share/applications/"
done

# ── 6. 验证 ────────────────────────────────────────────────────────────────
say "验证："
"$PREFIX/bin/nemo" --version || true
if ldd "$PREFIX/bin/nemo" | grep -q "not found"; then ldd "$PREFIX/bin/nemo" | grep "not found"; die "有缺库"; fi
say "ldd 无缺库"
say "桌面/菜单双击目录跑补丁版（desktop Exec=$PREFIX/bin/nemo）；终端敲 nemo 可能仍是 /usr/bin/nemo"
say "终端也想用补丁版：把 /usr/local/bin 放 PATH 前，或直接敲 $PREFIX/bin/nemo"
say "生效：nemo -q 后重新打开（或注销重登）"
say "完成。"
