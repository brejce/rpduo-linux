#!/usr/bin/env bash
# build-mesa.sh —— 交叉编译 duo 用的 mesa（freedreno GL + Turnip Vulkan，26.3.0）。
#
# 用法:
#   ./scripts/build-mesa.sh                # 默认 --dry-run：检查依赖 + 打印 meson 计划
#   ./scripts/build-mesa.sh --build        # 真编（解包 downloads/mesa-26.3.0.tar.xz 到 .build/mesa）
#   ./scripts/build-mesa.sh --build --install   # 编完把产物按 FHS 布局放进 build/mesa-stage
#   ./scripts/build-mesa.sh --clean        # 删掉 .build/mesa 后退出
#   ./scripts/build-mesa.sh --help
#
# 设计要点 / 踩过的坑（改之前先读）:
#   - **必须 -Dprefix=/usr、-Dlibdir=lib**。meson 默认 prefix=/usr/local，生成的
#     /usr/local/share/vulkan/icd.d/freedreno_icd.json 里 library_path 指向 /usr/local/lib，
#     设备上 EGL/Vulkan loader 按 /usr/share 找就会找不到库。
#   - **必须 -Dplatforms=wayland,x11 -Dglx=dri**。mesa-26.3.0/src/meson.build:420:
#       if with_glx == 'dri' or with_platform_x11: subdir('gallium/targets/dril')
#     纯 wayland 不产 dri/msm_dri.so，EGL/GBM 直接挂。脚本编完**断言**
#     build/src/gallium/targets/dril/msm_dri.so 存在，不存在 exit 1（不允许"编完了但没 DRI"）。
#     代价：x11 路径需要 sysroot 里有 X11/XCB 开发包（见下），缺了就 --build 直接拒绝。
#   - sysroot 缺 X11/XCB .pc 时脚本会列清单并在 --build 时 exit 1（--dry-run 只 ⚠）。
#     需要的 aarch64（ALARM）包：libx11 libxcb libxext libxfixes libxdamage libxrandr
#     libxshmfence libxxf86vm xorgproto —— 注意要装进 sysroot（aarch64），不是宿主 x86。
#   - -Dvulkan-manifest-per-architecture=false：icd 清单不分架构，直接落 /usr/share/vulkan/icd.d。
#   - 产物落位表（--install 时按这个放进 build/mesa-stage/，再从掌机 rsync 到 /）:
#       libgallium-26.3.0.so                       → /usr/lib
#       targets/dril/{libdril_dri.so,msm_dri.so}   → /usr/lib/dri
#       libvulkan_freedreno.so                     → /usr/lib
#       libEGL*.so                                 → /usr/lib
#       libgbm*.so, gbm/dri_gbm.so                 → /usr/lib, /usr/lib/gbm
#       freedreno_icd.json                         → /usr/share/vulkan/icd.d
#       50_mesa.json                               → /usr/share/glvnd/egl_vendor.d
#   - 定位：真机已是发行版 mesa 1:26.3.1-3（eglinfo 正常），自编 26.3.0 属于**降级**，
#     默认只构建不安装，--install 也只是放进 build/mesa-stage（不碰 sysroot、不碰设备）。
#     这是补丁/实验用途，不要拿去替换发行版包。
#   - 解包/编译工作目录固定在仓库内 .build/mesa（不写 /tmp、不写 sysroot）。
#
# 退出码: 0 = dry-run 完成 / 构建成功；1 = 缺依赖、构建失败或产物断言不过。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAR="$ROOT/downloads/mesa-26.3.0.tar.xz"
WORK="$ROOT/.build/mesa"
SRC="$WORK/mesa-26.3.0"
BUILD="$WORK/build"
STAGE="$ROOT/build/mesa-stage"
SYSROOT="$ROOT/sysroot"
CROSS="$ROOT/aarch64-cross.ini"
MESA_VER=26.3.0

DRY=1
DO_INSTALL=0
DO_CLEAN=0

# meson 参数（照 audit/07-firmware-mesa.md 的结论抄；改之前先读本文件头部注释）
MESON_ARGS=(
  --cross-file "$CROSS"
  --prefix=/usr
  --libdir=lib
  -Dplatforms=wayland,x11
  -Dglx=dri
  -Dgbm=enabled
  -Degl=enabled
  -Dgles1=disabled
  -Dgles2=enabled
  -Dgallium-drivers=freedreno
  -Dvulkan-drivers=freedreno
  -Dfreedreno-kmds=msm
  -Dllvm=disabled
  -Dvulkan-manifest-per-architecture=false
  -Dvalgrind=disabled
  -Dlibunwind=disabled
  -Dbuildtype=release
  -Db_lto=false
)

# sysroot 里必须有的 pkg-config 模块
PC_BASE=(libdrm wayland-client wayland-protocols wayland-egl expat zlib libzstd libxml-2.0 libelf)
PC_X11=(x11 xcb xext xfixes xdamage xrandr xshmfence xxf86vm xproto)

usage() {
  cat <<'EOF'
build-mesa.sh —— 交叉编译 rpduo 用 mesa（freedreno GL + Turnip Vulkan，纯 wayland 需要 x11 兜底）

用法:
  ./scripts/build-mesa.sh [选项]

选项:
  --dry-run    只读检查依赖 + 打印 meson 计划（默认）
  --build      真编：解包 → meson setup → ninja（约 10-15 分钟）
  --install    编完把产物按 FHS 布局放进 build/mesa-stage/（需 --build；不碰设备/sysroot）
  --clean      删掉 .build/mesa 后退出
  -h, --help   显示本帮助

前置（缺了 --build 会拒绝）:
  meson ninja pkg-config clang ld.lld tar xz
  sysroot: 见下清单（aarch64/ALARM 包，装进 sysroot 而不是宿主）
    基础: libdrm wayland-client wayland-protocols wayland-egl expat zlib libzstd libxml-2.0 libelf
    x11 : libx11 libxcb libxext libxfixes libxdamage libxrandr libxshmfence libxxf86vm xorgproto

产物落位（--install 后 build/mesa-stage/ 内）:
  usr/lib/libgallium-26.3.0.so
  usr/lib/dri/{libdril_dri.so, msm_dri.so}
  usr/lib/libvulkan_freedreno.so
  usr/lib/libEGL.so*  usr/lib/libgbm.so*
  usr/share/vulkan/icd.d/freedreno_icd.json
  usr/share/glvnd/egl_vendor.d/50_mesa.json

注意:
  - 必须 -Dplatforms=wayland,x11 -Dglx=dri，否则没有 msm_dri.so（mesa-26.3.0/src/meson.build:420），
    EGL/GBM 会挂；脚本编完会硬断言该文件存在。
  - 真机是发行版 mesa 26.3.1-3，这是降级实验包，默认只编不装。
  - 部署示例（掌机上）: sudo rsync -a build/mesa-stage/usr/ /usr/  然后 ldconfig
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
    --clean)   DO_CLEAN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
if [ "$DO_INSTALL" = 1 ] && [ "$DRY" = 1 ]; then die "--install 需要配合 --build"; fi

if [ "$DO_CLEAN" = 1 ]; then
  [ -d "$WORK" ] && rm -rf "$WORK" && echo "已删除 $WORK" || echo "$WORK 不存在，无需清理"
  exit 0
fi

# ------------------------------------------------------------------ 1. 宿主工具
say "1. 宿主工具链"
missing=()
for t in meson ninja pkg-config clang ld.lld llvm-ar llvm-strip; do have "$t" || missing+=("$t"); done
have tar && have xz || missing+=("tar/xz")
[ ${#missing[@]} -gt 0 ] && die "缺工具: ${missing[*]}（Arch: sudo pacman -S meson ninja clang lld llvm）"
ok "meson $(meson --version)、ninja $(ninja --version)、clang $(clang --version | head -1 | grep -oE '[0-9.]+' | head -1)"
[ -f "$TAR" ] || die "缺源码包 $TAR"
ok "源码包 $(basename "$TAR")（$(stat -c %s "$TAR") 字节）"
[ -f "$CROSS" ] || die "缺交叉配置 $CROSS"
ok "交叉配置 aarch64-cross.ini"
[ -d "$SYSROOT" ] || die "缺 sysroot: $SYSROOT"
grep -q "sys_root = '$SYSROOT'" "$CROSS" || warn "aarch64-cross.ini 里的 sys_root 不是 $SYSROOT（路径对不上会全程编错）"
[ -d "$SYSROOT/usr/lib/gcc/aarch64-unknown-linux-gnu/16.1.1" ] && ok "sysroot gcc 16.1.1 目录在" \
  || warn "sysroot 里没有 usr/lib/gcc/aarch64-unknown-linux-gnu/16.1.1（cross file 的 -B 路径会失效）"

# --------------------------------------------------------- 2. sysroot pkg-config
say "2. sysroot pkg-config 依赖（aarch64）"
export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig"
MISS_BASE=(); MISS_X11=()
for p in "${PC_BASE[@]}"; do
  if pkg-config --exists "$p"; then
    ok "$p $(pkg-config --modversion "$p")"
  else
    bad "$p 缺失"
    MISS_BASE+=("$p")
  fi
done
for p in "${PC_X11[@]}"; do
  if pkg-config --exists "$p"; then
    ok "$p $(pkg-config --modversion "$p")"
  else
    MISS_X11+=("$p")
  fi
done
if [ ${#MISS_BASE[@]} -gt 0 ]; then
  bad "sysroot 缺基础依赖 .pc: ${MISS_BASE[*]}"
  echo "   装进 sysroot（aarch64/ALARM 包，不是宿主 x86）:"
  echo "     pacman 包名参考: libdrm wayland wayland-protocols expat zlib zstd libxml2 elfutils"
fi
if [ ${#MISS_X11[@]} -gt 0 ]; then
  warn "sysroot 缺 X11/XCB 开发包 .pc: ${MISS_X11[*]}"
  echo "   -Dplatforms=wayland,x11 -Dglx=dri 需要这些（否则没有 msm_dri.so，EGL/GBM 挂）："
  echo "     pacman 包名: libx11 libxcb libxext libxfixes libxdamage libxrandr libxshmfence libxxf86vm xorgproto"
  echo "     要装 aarch64 版进 $SYSROOT，装到宿主不会生效。"
  echo "   （如果只想先验证 wayland-only: 去掉 -Dplatforms 的 x11 与 -Dglx=dri，但产物没有 msm_dri.so，EGL 用不了）"
else
  ok "X11/XCB 依赖齐全（可以走 wayland,x11 + glx=dri 路径）"
fi
DEPS_OK=1
[ ${#MISS_BASE[@]} -gt 0 ] && DEPS_OK=0
[ ${#MISS_X11[@]} -gt 0 ] && DEPS_OK=0

# ------------------------------------------------------------------ 3. 计划
say "3. 构建计划"
cat <<EOF
  源码     : $TAR → 解包到 $WORK（已解包则复用）
  构建目录 : $BUILD（每次重新 setup，避免旧缓存串味）
  meson    : meson setup "$BUILD" "$SRC" ${MESON_ARGS[*]}
  ninja    : ninja -C "$BUILD"（-j$(nproc)）
  断言产物 : src/gallium/targets/dril/msm_dri.so（不存在 → exit 1）
             libgallium-*.so / libvulkan_freedreno.so / libEGL* / libgbm* / freedreno_icd.json / 50_mesa.json
  --install: 按 FHS 布局放进 $STAGE/（不碰设备、不碰 sysroot）
  依赖状态 : $([ "$DEPS_OK" = 1 ] && echo "✅ 齐全" || echo "❌ 缺（见第 2 节）")
EOF

if [ "$DRY" = 1 ]; then
  if [ "$DEPS_OK" != 1 ]; then
    warn "dry-run：依赖不全，--build 会被拒绝（这正是 dry-run 要暴露的）"
  fi
  say "dry-run 结束：没有写任何文件。依赖齐全后加 --build（约 10-15 分钟）"
  exit 0
fi

[ "$DEPS_OK" = 1 ] || die "sysroot 依赖不全，拒绝构建（见第 2 节清单；补齐后重跑）"

# ------------------------------------------------------------------ 4. 解包
say "4. 解包"
if [ -f "$SRC/meson.build" ]; then
  ok "已解包: $SRC（复用；要重来先 --clean）"
else
  mkdir -p "$WORK"
  echo "  \$ tar -xJf $TAR -C $WORK"
  tar -xJf "$TAR" -C "$WORK" || die "解包失败"
  [ -f "$SRC/meson.build" ] || die "解包后找不到 $SRC/meson.build（tar 顶层目录名变了？）"
  ok "解包完成 → $SRC"
fi

# --------------------------------------------------------------- 5. meson setup
say "5. meson setup"
rm -rf "$BUILD"
mkdir -p "$BUILD"
echo "  \$ meson setup $BUILD $SRC ${MESON_ARGS[*]}"
env PKG_CONFIG_SYSROOT_DIR="$SYSROOT" \
    PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig" \
    meson setup "$BUILD" "$SRC" "${MESON_ARGS[@]}" || die "meson setup 失败（看上面 meson-log.txt）"

# ------------------------------------------------------------------ 6. ninja
say "6. ninja 编译（约 10-15 分钟）"
START_S=$(date +%s)
ninja -C "$BUILD" -j"$(nproc)" || die "ninja 失败"
ok "编译完成，耗时 $(( $(date +%s) - START_S ))s"

# ------------------------------------------------------------- 7. 产物断言
say "7. 产物断言"
find_one() { find "$BUILD" -name "$1" -type f 2>/dev/null | head -1; }
DRIL="$BUILD/src/gallium/targets/dril/msm_dri.so"
if [ ! -s "$DRIL" ]; then
  bad "没有 src/gallium/targets/dril/msm_dri.so —— EGL/GBM 无法在 freedreno 上工作"
  echo "  原因通常是 platforms 里没有 x11 / glx 不是 dri（mesa-26.3.0/src/meson.build:420）"
  echo "  当前参数: -Dplatforms=wayland,x11 -Dglx=dri -Dgallium-drivers=freedreno"
  exit 1
fi
ok "src/gallium/targets/dril/msm_dri.so（$(stat -c %s "$DRIL") 字节）"

GALLIUM="$(find_one 'libgallium-*.so')"
[ -n "$GALLIUM" ] && ok "libgallium: ${GALLIUM#"$BUILD"/}" || bad "缺 libgallium-*.so"
VK="$(find_one 'libvulkan_freedreno.so')"
[ -n "$VK" ] && ok "libvulkan_freedreno.so: ${VK#"$BUILD"/}" || bad "缺 libvulkan_freedreno.so"
DRILIB="$(find_one 'libdril_dri.so')"
[ -n "$DRILIB" ] && ok "libdril_dri.so: ${DRILIB#"$BUILD"/}" || bad "缺 libdril_dri.so"
ICD="$(find_one 'freedreno_icd.json')"
[ -n "$ICD" ] && ok "freedreno_icd.json: ${ICD#"$BUILD"/}" || bad "缺 freedreno_icd.json"
GLVND="$(find_one '50_mesa.json')"
[ -n "$GLVND" ] && ok "50_mesa.json: ${GLVND#"$BUILD"/}" || bad "缺 50_mesa.json"

# ------------------------------------------------------------------ 8. 安装
if [ "$DO_INSTALL" = 1 ]; then
  say "8. 安装到 staging（FHS 布局）"
  rm -rf "$STAGE"
  mkdir -p "$STAGE/usr/lib/dri" "$STAGE/usr/lib/gbm" \
           "$STAGE/usr/share/vulkan/icd.d" "$STAGE/usr/share/glvnd/egl_vendor.d"
  cp -f "$GALLIUM" "$STAGE/usr/lib/"
  cp -f "$DRIL" "$STAGE/usr/lib/dri/"
  [ -n "$DRILIB" ] && cp -f "$DRILIB" "$STAGE/usr/lib/dri/"
  cp -f "$VK" "$STAGE/usr/lib/"
  find "$BUILD" -maxdepth 6 -name 'libEGL.so*' -type f -exec cp -f {} "$STAGE/usr/lib/" \; 2>/dev/null || true
  find "$BUILD" -maxdepth 6 -name 'libgbm.so*' -type f -exec cp -f {} "$STAGE/usr/lib/" \; 2>/dev/null || true
  find "$BUILD" -maxdepth 6 -name 'dri_gbm.so' -type f -exec cp -f {} "$STAGE/usr/lib/gbm/" \; 2>/dev/null || true
  cp -f "$ICD" "$STAGE/usr/share/vulkan/icd.d/freedreno_icd.json"
  [ -n "$GLVND" ] && cp -f "$GLVND" "$STAGE/usr/share/glvnd/egl_vendor.d/50_mesa.json"
  ok "staging: $STAGE"
  find "$STAGE" -type f | sort | sed "s|$STAGE/|    |"
  echo
  echo "  部署（掌机上，先备份发行版 mesa）:"
  echo "    sudo cp -a /usr/lib/libgallium*.so /usr/lib/dri /usr/lib/libvulkan_freedreno.so /root/mesa-backup/"
  echo "    sudo rsync -a $STAGE/usr/ /usr/ && sudo ldconfig"
  echo "  回滚: 把 /root/mesa-backup/ 里的文件拷回"
  exit 0
fi

say "8. 结果"
echo "  构建成功但未安装（默认安全路径）。产物在: $BUILD"
echo "  按 FHS 收进 staging: ./scripts/build-mesa.sh --build --install"
echo "  注意: 真机是发行版 mesa 26.3.1-3，自编 26.3.0 是降级实验包"
