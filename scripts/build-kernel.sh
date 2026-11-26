#!/usr/bin/env bash
# build-kernel.sh —— 从 kernel/ 源码树重建 Retroid Pocket Duo (SC8280XP) 的 Image.gz + DTB + 模块。
#
# 用法:
#   ./scripts/build-kernel.sh                 # 默认 --dry-run：只读检查 + 打印完整计划，不写文件
#   ./scripts/build-kernel.sh --build         # 真编（树内，约 10-20 分钟）
#   ./scripts/build-kernel.sh --build --apply-patches   # 补丁缺失时先应用（补丁通常已应用）
#   ./scripts/build-kernel.sh --help
#
# 设计要点 / 踩过的坑（改之前先读）:
#   - **必须是树内构建（in-tree）**。kbuild 的 outputmakefile 目标（kernel/Makefile:709）检测到
#     源树里有旧的 in-tree 产物（.config、include/config、vmlinux、*.ko）就拒绝 `O=` 出树构建，
#     报 "The source tree is not clean, please run make mrproper"。所以脚本就地 `make -C kernel`，
#     这也正是原来那份 Image.gz 的产生方式。
#   - 树内构建会覆盖这些 11-13 旧产物：vmlinux（470M）、System.map、Image.gz、dtb、树内 *.ko（磁盘上 1582 个是
#     11-13 旧配置与当前配置的并集，当前 .config 口径是 1580，以 modules.order / modules_install 结果为准）。
#     它们都是旧 .config 的遗留、不入库（/kernel/ 在 .gitignore 里），可以覆盖；
#     **kernel/.config 必须原样保留**：编前会再核一次 sha256，并另存 build/kernel-config.backup。
#   - kernel/.config（11-25，328197B，sha256 93e9185e…）与设备 /proc/config.gz 逐字节一致。
#     按它编出 1580 个模块（2026-11-26 实测）；树内 find 到的 1582 个 .ko 含 11-13 旧配置遗留，别用 find 计数判断配置对不对。
#   - CONFIG_CC_IS_CLANG=y + CONFIG_LLD_VERSION=230105 → 必须 `LLVM=1`（宿主 clang 23.1.5 + ld.lld 23.1.5）。
#     宿主 aarch64-linux-gnu-gcc 只作记录（文档写 16.1.1，实测 16.2.0，LLVM=1 下不参与编译），版本不符只警告。
#   - 两个扬声器补丁（sound/soc/qcom/sc8280xp.c、sound/soc/qcom/q6apm-dai.c）必须已应用。
#     本脚本用 `patch -p1 -R --dry-run` 反查，只读、不改源码；缺失就停，绝不带着旧代码编。
#   - CONFIG_LOCALVERSION_AUTO=y，但 kernel/ 是上级 git 仓库里的普通目录（没有自己的 .git），
#     setlocalversion 不会加 -g<sha> 后缀 → kernelrelease = 7.3.0，与 rootfs/usr/lib/modules/7.3.0 对得上。
#   - CONFIG_DEBUG_INFO_REDUCED=y 且无 CONFIG_DEBUG_INFO_BTF → 不需要 pahole/BTF。
#   - 只有 modules_install 是出树的：INSTALL_MOD_PATH=$STAGE（build/kernel-staging），
#     这样模块树是干净的 7.3.0/lib/modules，不会和树内旧模块混在一起。
#   - 产物收进 build/kernel-artifacts/：Image.gz、rpduo.dtb、System.map、SHA256SUMS、kernelrelease。
#     ESP 里的 dtb 名字是 /rpduo.dtb，内核树里叫 arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb。
#   - 设备 `uname -v` 是 #10 → 构建时固定 KBUILD_BUILD_VERSION=10（可用环境变量覆盖）；
#     KBUILD_BUILD_TIMESTAMP/USER/HOST 历史值没有文字记录，本脚本不猜，需要复现就自己 export。
#
# 退出码: 0 = dry-run 检查完成 / 构建成功；1 = 前置条件不满足或构建失败。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
K="$ROOT/kernel"

# ---- 记录值（2026-11-26 核实；不符只警告，不静默放过）----
KREL_EXPECT=7.3.0
CONF_SHA_EXPECT=93e9185eb822df747595ec7cb8dfe4477937e780e7a5d9acb0e44e045347ad8e
LLD_ENCODED_EXPECT=230105          # CONFIG_LLD_VERSION = 23.01.05
CLANG_EXPECT=23.1.5
GCC_DOC_EXPECT=16.1.1              # 文档记录值（LLVM=1 下不参与编译，仅提示）
EXPECT_KO=1580                     # 2026-11-26 Lead 真编实测：modules.order 1580 行、modules_install 出 1580 个 .ko（82M，strip 后）
KO_TOL=5                           # 实测与记录值偏差 >KO_TOL 才 warn（小于 5 属口径差异，不刷警告）

DEVICE="${RPUO_DEVICE:-rpduo}"
JOBS="${JOBS:-$(nproc)}"
STAGE="$ROOT/build/kernel-staging"
ART="$ROOT/build/kernel-artifacts"
CONF_BACKUP="$ROOT/build/kernel-config.backup"

# 设备 uname -v = #10；固定 build version 以便对照，别让它随构建次数漂移
KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-10}"

DRY=1
APPLY_PATCHES=0
USE_DEVICE=1

usage() {
  cat <<'EOF'
build-kernel.sh —— 重建 rpduo 内核（树内构建，会覆盖 kernel/ 里 11-13 的旧产物）

用法:
  ./scripts/build-kernel.sh [选项]

选项:
  --dry-run          只读检查 + 打印计划（默认）
  --build            真正执行构建（树内 make，会覆盖 kernel/ 里的旧 vmlinux/Image.gz/.ko）
  --apply-patches    补丁未应用时允许应用（仍需要 --build 才真的改源码）
  --no-device        dry-run 时跳过 `ssh rpduo` 只读核对
  -j, --jobs N       并发（默认 nproc）
  -h, --help         显示本帮助

环境变量:
  RPUO_DEVICE=rpduo  设备 ssh 别名（只用于只读核对）
  JOBS=8             同 --jobs
  KBUILD_BUILD_VERSION=10   uname -v 的 #N（默认 10，对齐设备现状）
  KBUILD_BUILD_TIMESTAMP / KBUILD_BUILD_USER / KBUILD_BUILD_HOST
                     历史值没有记录，需要逐字节复现时自己 export；不设则交给 kbuild

做什么:
  1) 检查工具链（clang/ld.lld/LLVM binutils/make/gzip/bc/flex/bison）
  2) 核对 .config sha256、关键 CONFIG_*、kernelrelease、两个扬声器补丁状态
  3) --build 时: 备份 .config 到 build/kernel-config.backup
     → make -C kernel ARCH=arm64 LLVM=1 -jN Image.gz dtbs modules（就地编）
     → modules_install（INSTALL_MOD_STRIP=1）到 build/kernel-staging → depmod -b
  4) 收产物到 build/kernel-artifacts/: Image.gz、rpduo.dtb、System.map、SHA256SUMS、kernelrelease

会被覆盖（旧产物，不入库，可覆盖）:
  kernel/vmlinux、kernel/System.map、kernel/arch/arm64/boot/Image.gz、
  kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb、树内 *.ko（会被覆盖，数量见第 2 节口径说明）
不会被覆盖:
  kernel/.config（备份到 build/kernel-config.backup）、源码、补丁

输出目录（可重建，不入库）:
  build/kernel-staging/lib/modules/7.3.0/  部署用模块树
  build/kernel-artifacts/  给 esp-update.sh 用的最终产物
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
    --dry-run)       DRY=1 ;;
    --build)         DRY=0 ;;
    --apply-patches) APPLY_PATCHES=1 ;;
    --no-device)     USE_DEVICE=0 ;;
    -j|--jobs)       JOBS="${2:?--jobs 需要一个数字}"; shift ;;
    -h|--help)       usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
case "$JOBS" in ''|*[!0-9]*) die "--jobs 必须是正整数（收到: $JOBS）";; esac

# ------------------------------------------------------------------ 1. 工具链
say "1. 工具链"
missing=()
for t in clang ld.lld llvm-ar llvm-nm llvm-strip llvm-objcopy llvm-objdump llvm-readelf \
         make gzip bc flex bison; do
  have "$t" || missing+=("$t")
done
if [ ${#missing[@]} -gt 0 ]; then
  bad "缺工具: ${missing[*]}"
  echo "   Arch: sudo pacman -S clang lld llvm make gzip bc flex bison"
  exit 1
fi
ok "clang/ld.lld/LLVM binutils/make/gzip/bc/flex/bison 都在"

CLANG_VER="$(clang --version | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
LLD_VER="$(ld.lld --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
GCC_VER="$(aarch64-linux-gnu-gcc -dumpfullversion 2>/dev/null || echo '缺失')"

if [ "$CLANG_VER" = "$CLANG_EXPECT" ]; then
  ok "clang $CLANG_VER"
else
  warn "clang 实测 ${CLANG_VER:-未知}，文档记录 $CLANG_EXPECT —— 大版本变了内核行为可能变，知道就行"
fi
if [ -n "$LLD_VER" ]; then
  enc="$(printf '%d%02d%02d' "${LLD_VER%%.*}" \
        "$(echo "$LLD_VER" | cut -d. -f2)" "$(echo "$LLD_VER" | cut -d. -f3)")"
  if [ "$enc" = "$LLD_ENCODED_EXPECT" ]; then
    ok "ld.lld $LLD_VER（对应 CONFIG_LLD_VERSION=$LLD_ENCODED_EXPECT）"
  else
    warn "ld.lld $LLD_VER（编码 $enc）≠ CONFIG_LLD_VERSION=$LLD_ENCODED_EXPECT —— 内核会记录实际版本，但配置是照 23.1.5 调的"
  fi
else
  warn "读不出 ld.lld 版本"
fi
if [ "$GCC_VER" = "缺失" ]; then
  warn "aarch64-linux-gnu-gcc 缺失（LLVM=1 构建不需要，但文档环境里有）"
else
  case "$GCC_VER" in
    "${GCC_DOC_EXPECT%.*}"*) ok "aarch64-linux-gnu-gcc $GCC_VER（记录 $GCC_DOC_EXPECT；LLVM=1 下不参与编译）" ;;
    *) warn "aarch64-linux-gnu-gcc $GCC_VER ≠ 文档 $GCC_DOC_EXPECT（LLVM=1 下不参与编译，仅提示）" ;;
  esac
fi

# ------------------------------------------------------------ 2. 源码与配置
say "2. 源码与配置"
[ -f "$K/Makefile" ] || die "找不到 $K/Makefile（kernel/ 源码树缺失）"
[ -f "$K/.config" ]  || die "找不到 kernel/.config"
if [ -f "$K/.config.old" ] || [ -f "$K/.config.orig" ]; then
  warn "kernel/ 里有 .config.old/.config.orig（历史备份，不影响）"
fi

CONF_SHA="$(sha256sum "$K/.config" | cut -d' ' -f1)"
if [ "$CONF_SHA" = "$CONF_SHA_EXPECT" ]; then
  ok ".config sha256=${CONF_SHA:0:16}…（与记录/设备 /proc/config.gz 一致）"
else
  warn ".config sha256=${CONF_SHA:0:16}… ≠ 记录值 ${CONF_SHA_EXPECT:0:16}…（配置被改过？会先备份再编）"
fi
for sym in 'CONFIG_CC_IS_CLANG=y' "CONFIG_LLD_VERSION=$LLD_ENCODED_EXPECT" 'CONFIG_MODULES=y'; do
  if grep -qxF "$sym" "$K/.config"; then ok "$sym"; else bad "缺 $sym（.config 与预期不符）"; fi
done
case "$(grep -E '^CONFIG_LOCALVERSION_AUTO=' "$K/.config" || true)" in
  *'=y') ok "CONFIG_LOCALVERSION_AUTO=y（kernel/ 无独立 .git → 版本仍为纯 7.3.0）" ;;
  *)     warn "CONFIG_LOCALVERSION_AUTO 非 y，kernelrelease 可能不带后缀" ;;
esac

# kernelrelease：优先读上次构建生成的权威文件，避免先跑 make
if [ -f "$K/include/config/kernel.release" ]; then
  KREL="$(tr -d ' \n' < "$K/include/config/kernel.release")"
else
  KREL="$(awk -F' = ' '/^VERSION =/{v=$2} /^PATCHLEVEL =/{p=$2} /^SUBLEVEL =/{s=$2} /^EXTRAVERSION =/{e=$2}
                      END{printf "%s.%s.%s%s", v, p, s, e}' "$K/Makefile")"
fi
[ -n "$KREL" ] || die "推不出 kernelrelease"
if [ "$KREL" = "$KREL_EXPECT" ]; then ok "kernelrelease = $KREL"; else warn "kernelrelease = $KREL（记录 $KREL_EXPECT）"; fi
if [ -d "$ROOT/rootfs/usr/lib/modules/$KREL" ]; then
  ok "rootfs 模块目录存在: rootfs/usr/lib/modules/$KREL"
else
  warn "rootfs/usr/lib/modules/$KREL 不存在（部署时模块路径可能对不上）"
fi

KO_STALE="$(find "$K" -name '*.ko' | wc -l)"
if [ -f "$K/arch/arm64/boot/Image.gz" ]; then
  IMG_OLD="$(stat -c '%s 字节, 修改于 %y' "$K/arch/arm64/boot/Image.gz")"
else
  IMG_OLD="（无）"
fi
VMLINUX_OLD="（无）"
[ -f "$K/vmlinux" ] && VMLINUX_OLD="$(stat -c '%s 字节, 修改于 %y' "$K/vmlinux")"
echo "  源树现状（11-13 旧 .config 的遗留，会被 --build 覆盖）:"
echo "    .ko: $KO_STALE 个；当前 .config 预期 $EXPECT_KO 个"
echo "    树内 Image.gz: $IMG_OLD"
echo "    树内 vmlinux : $VMLINUX_OLD"

# ---------------------------------------------------------------- 3. 补丁状态
say "3. 扬声器补丁状态（patch -R --dry-run 只读反查）"
PATCH_MISSING=0
PATCH_LIST=()
for p in "$ROOT"/patches/0001-*.patch "$ROOT"/patches/0002-*.patch; do
  [ -f "$p" ] || die "缺补丁文件: $p"
  PATCH_LIST+=("$p")
  if ( cd "$K" && patch -p1 -R --dry-run --silent < "$p" ) >/dev/null 2>&1; then
    ok "$(basename "$p") 已应用"
  else
    bad "$(basename "$p") 未应用（或上下文已变）"
    PATCH_MISSING=1
  fi
done
if [ "$PATCH_MISSING" = 1 ]; then
  echo "  修复: ( cd kernel && patch -p1 < ../patches/0001-…patch )"
  echo "    或: ./scripts/build-kernel.sh --build --apply-patches"
  if [ "$APPLY_PATCHES" = 1 ] && [ "$DRY" = 0 ]; then
    warn "--apply-patches：开始应用缺失补丁"
    for p in "${PATCH_LIST[@]}"; do
      ( cd "$K" && patch -p1 --silent < "$p" ) || die "应用补丁失败: $p"
      echo "  已应用 $(basename "$p")"
    done
  else
    die "补丁未应用，拒绝继续（不会带着旧代码编）"
  fi
fi

# ------------------------------------------------------- 4. 设备只读核对（可选）
say "4. 设备只读核对（失败不影响构建）"
DEV_OUT=""
if [ "$USE_DEVICE" = 1 ]; then
  DEV_OUT="$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$DEVICE" \
    'uname -r; zcat /proc/config.gz 2>/dev/null | sha256sum; find /usr/lib/modules -name "*.ko" 2>/dev/null | wc -l' 2>/dev/null || true)"
fi
if [ "$USE_DEVICE" = 0 ]; then
  echo "  已指定 --no-device，跳过设备核对"
elif [ -n "$DEV_OUT" ]; then
  DEV_KREL="$(printf '%s\n' "$DEV_OUT" | sed -n 1p)"
  DEV_CSHA="$(printf '%s\n' "$DEV_OUT" | sed -n 2p | cut -d' ' -f1)"
  DEV_KO="$(printf '%s\n' "$DEV_OUT" | sed -n 3p)"
  [ "$DEV_KREL" = "$KREL" ] && ok "设备运行内核 $DEV_KREL，与树一致" \
                            || warn "设备运行 $DEV_KREL ≠ 树 $KREL"
  [ "$DEV_CSHA" = "$CONF_SHA" ] && ok "设备 /proc/config.gz 与 kernel/.config 一致" \
                               || warn "设备 config sha=${DEV_CSHA:0:16}… ≠ 树 ${CONF_SHA:0:16}…"
  echo "  设备已装模块: ${DEV_KO:-?} 个"
else
  warn "ssh $DEVICE 不可达，跳过设备核对（不影响本地构建）"
fi

# ------------------------------------------------------------------ 5. 计划
say "5. 构建计划"
cat <<EOF
  构建方式: **树内**（make -C kernel），因为 kbuild 拒绝在脏源树上做 O= 出树构建
  并发     : -j$JOBS（JOBS=N 或 --jobs N 可调）
  版本戳   : KBUILD_BUILD_VERSION=$KBUILD_BUILD_VERSION（uname -v = #$KBUILD_BUILD_VERSION）
  环境戳   : KBUILD_BUILD_TIMESTAMP=${KBUILD_BUILD_TIMESTAMP:-<未设，kbuild 用当前时间>}
             KBUILD_BUILD_USER=${KBUILD_BUILD_USER:-<未设>}  HOST=${KBUILD_BUILD_HOST:-<未设>}
  ⚠ 会被覆盖（旧产物，不入库）:
      kernel/vmlinux（$VMLINUX_OLD）
      kernel/System.map、kernel/arch/arm64/boot/Image.gz（$IMG_OLD）
      kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb
      树内 $KO_STALE 个 *.ko（旧配置遗留；新配置预期 $EXPECT_KO 个）
  ✅ 不会动: kernel/.config（先备份到 build/kernel-config.backup）、源码、patches/
  步骤:
    1) cp kernel/.config → build/kernel-config.backup（并再核一次 sha256）
    2) make -C kernel ARCH=arm64 LLVM=1 -j$JOBS Image.gz dtbs modules
    3) make -C kernel ARCH=arm64 LLVM=1 -j$JOBS \\
         INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH="$STAGE" modules_install   # 出树装模块
    4) depmod -b "$STAGE" -a $KREL
    5) 收产物 → "$ART"/{Image.gz, rpduo.dtb, System.map, kernelrelease, SHA256SUMS}
  预期模块数: $EXPECT_KO（2026-11-26 实测；容差 ±$KO_TOL）
  产物路径  :
    kernel/arch/arm64/boot/Image.gz
    kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb
    $STAGE/lib/modules/$KREL/
  部署（在掌机上）:
    ./scripts/esp-update.sh --kernel "$ART/Image.gz" --dtb "$ART/rpduo.dtb"
EOF

if [ "$DRY" = 1 ]; then
  say "dry-run 结束：没有写任何文件。确认无误后加 --build 真编（约 10-20 分钟）"
  exit 0
fi

# ------------------------------------------------------------------ 6. 构建
say "6. 备份 .config"
mkdir -p "$ROOT/build" "$ART"
cp -f "$K/.config" "$CONF_BACKUP"
CONF_SHA_NOW="$(sha256sum "$K/.config" | cut -d' ' -f1)"
[ "$CONF_SHA_NOW" = "$CONF_SHA_EXPECT" ] \
  && ok "kernel/.config sha256=${CONF_SHA_NOW:0:16}… 未变，已备份 → build/kernel-config.backup" \
  || warn "kernel/.config sha256=${CONF_SHA_NOW:0:16}… ≠ 记录 ${CONF_SHA_EXPECT:0:16}…（已备份，编完可用它还原）"

say "7. 树内构建（失败即停；这一步会覆盖 kernel/ 里的旧产物）"
echo "  \$ make -C kernel ARCH=arm64 LLVM=1 -j$JOBS Image.gz dtbs modules"
# 固定 uname -v 的 #N；TIMESTAMP/USER/HOST 只在用户显式给出时传，脚本不猜历史值
BUILD_ENV=(env "KBUILD_BUILD_VERSION=$KBUILD_BUILD_VERSION")
[ -n "${KBUILD_BUILD_TIMESTAMP:-}" ] && BUILD_ENV+=("KBUILD_BUILD_TIMESTAMP=$KBUILD_BUILD_TIMESTAMP")
[ -n "${KBUILD_BUILD_USER:-}" ]      && BUILD_ENV+=("KBUILD_BUILD_USER=$KBUILD_BUILD_USER")
[ -n "${KBUILD_BUILD_HOST:-}" ]      && BUILD_ENV+=("KBUILD_BUILD_HOST=$KBUILD_BUILD_HOST")
"${BUILD_ENV[@]}" make -C "$K" ARCH=arm64 LLVM=1 -j"$JOBS" Image.gz dtbs modules

echo "  \$ make -C kernel … modules_install（INSTALL_MOD_STRIP=1，出树到 build/kernel-staging）"
"${BUILD_ENV[@]}" make -C "$K" ARCH=arm64 LLVM=1 -j"$JOBS" \
     INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH="$STAGE" modules_install

KREL="$(tr -d ' \n' < "$K/include/config/kernel.release")"
[ -n "$KREL" ] || die "构建后读不到 kernel/include/config/kernel.release"
echo "  \$ depmod -b $STAGE -a $KREL"
depmod -b "$STAGE" -a "$KREL"

IMG="$K/arch/arm64/boot/Image.gz"
DTB="$K/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb"
[ -s "$IMG" ] || die "构建结束但缺 $IMG"
[ -s "$DTB" ] || die "构建结束但缺 $DTB（检查 CONFIG_ARCH_QCOM / dtb-y 是否还在）"
gzip -t "$IMG" || die "$IMG 不是有效 gzip"
cp -f "$IMG" "$ART/Image.gz"
cp -f "$DTB" "$ART/rpduo.dtb"
[ -s "$K/System.map" ] || die "缺 kernel/System.map（depmod/调试都要用）"
cp -f "$K/System.map" "$ART/System.map"
printf '%s\n' "$KREL" > "$ART/kernelrelease"
KO_BUILT="$(find "$STAGE/lib/modules/$KREL" -name '*.ko' 2>/dev/null | wc -l)"

( cd "$ART" && sha256sum Image.gz rpduo.dtb System.map > SHA256SUMS )

say "8. 结果"
ls -lh "$ART/Image.gz" "$ART/rpduo.dtb" "$ART/System.map"
cat "$ART/SHA256SUMS"
echo "  kernelrelease : $KREL（uname -v = #$KBUILD_BUILD_VERSION）"
echo "  模块          : $KO_BUILT 个（记录值 $EXPECT_KO，容差 ±$KO_TOL）"
DIFF=$(( KO_BUILT > EXPECT_KO ? KO_BUILT - EXPECT_KO : EXPECT_KO - KO_BUILT ))
if [ "$DIFF" -gt "$KO_TOL" ]; then
  warn "模块数 $KO_BUILT 与记录值 $EXPECT_KO 偏差 $DIFF > $KO_TOL —— .config 没变的话说明有驱动没编出来，先查 make 日志"
else
  ok "模块数 $KO_BUILT 与记录值 $EXPECT_KO 偏差 $DIFF（≤$KO_TOL，口径差异范围内）"
fi
echo "  模块树        : $STAGE/lib/modules/$KREL"
echo "  .config 备份  : build/kernel-config.backup（sha256=$CONF_SHA_NOW）"
echo
echo "下一步（在掌机上）: ./scripts/esp-update.sh --kernel \"$ART/Image.gz\" --dtb \"$ART/rpduo.dtb\""
