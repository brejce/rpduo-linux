#!/usr/bin/env bash
# build-kernel.sh —— 从 kernel/ 源码树重建 Retroid Pocket Duo (SC8280XP) 的 Image.gz + DTB + 模块。
#
# 用法:
#   ./scripts/build-kernel.sh                 # 默认 --dry-run：只读检查 + 打印完整计划，不写文件
#   ./scripts/build-kernel.sh --build         # 真编（树内，增量约 1-3 分钟，全量 10-20 分钟）
#   ./scripts/build-kernel.sh --build --apply-patches   # 补丁缺失时先应用（补丁通常已应用）
#   ./scripts/build-kernel.sh --build --from-scratch    # 先 make clean 再全量编（可复现性验证用）
#   ./scripts/build-kernel.sh --build --stage-rootfs    # 顺带把模块同步进 rootfs/usr/lib/modules/
#   ./scripts/build-kernel.sh --help
#
# 设计要点 / 踩过的坑（改之前先读）:
#   - **必须是树内构建（in-tree）**。kbuild 的 outputmakefile 目标（kernel/Makefile:709）检测到
#     源树里有旧的 in-tree 产物（.config、include/config、vmlinux、*.ko）就拒绝 `O=` 出树构建，
#     报 "The source tree is not clean, please run make mrproper"。所以脚本就地 `make -C kernel`，
#     这也正是原来那份 Image.gz 的产生方式。
#   - 树内构建会覆盖这些旧产物：kernel/vmlinux（470M）、System.map、arch/arm64/boot/{Image,Image.gz}、
#     DTB、树内 *.ko（磁盘上 1582 个是 11-13 旧配置与当前配置的并集，当前 .config 口径是 1580，
#     以 modules.order / modules_install 结果为准）。**增量 --build 不会清理旧的 *.ko**（实测两次真跑后仍 1582），
#     只有 --from-scratch 的 clean 才归零；所以别用 `find kernel -name '*.ko'` 判断配置/成败。
#     它们都是旧 .config 的遗留、不入库（/kernel/ 在 .gitignore 里），可以覆盖；
#     **kernel/.config 必须原样保留**：编前再核一次 sha256，另存 build/kernel-config.backup。
#   - 默认**构建前先把旧产物备份**到 build/kernel-artifacts/prev-<时间戳>/（arch/arm64/boot/{Image,Image.gz} + DTB
#     + System.map + .config.old；保留最近 --keep-prev 份），
#     并生成 SHA256SUMS.prev；这样 --from-scratch 的 clean 或任何覆盖都可回退。--no-backup 可跳过。
#     （注：2026-11-26 12:22 Lead 的一次真编已经覆盖过原始产物，原始 Image.gz sha 736ad80a… 无法再取回，
#       此处备份只防"从今往后"的覆盖。）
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
#     ！注意：esp-update.sh 只写 ESP（Image.gz+DTB），**模块不在 ESP 里**。如果换内核后没同步模块，
#     重刷会得到"新 Image + 旧模块树"，模块会拒绝加载（vermagic 不符）。--stage-rootfs 会把
#     staging 同步到 rootfs/usr/lib/modules/$KREL 并 mayor depmod，重刷镜像前必须做这一步（或手工做）。
#   - 产物收进 build/kernel-artifacts/：Image.gz、rpduo.dtb、System.map、kernelrelease、SHA256SUMS。
#     真实产物路径（v4 曾错写成 kernel/*.gz，kernel/Image.gz 根本不存在）：
#       kernel/arch/arm64/boot/Image.gz                   （当前 17,495,530 B）
#       kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb（96,520 B）
#       kernel/arch/arm64/boot/Image（未压缩，不收集）
#     ESP 里的 dtb 名字是 /rpduo.dtb，内核树里叫 eliza-retroidpocket-rpduo.dtb。
#     「原始」Image.gz 记录：sha 736ad80a…6bf352 / 17,495,650 B / mtime 11-25 22:57；12:22 一次重编后变成
#     1a6d780f…c5f378a / 17,495,530 B，**原件已不可复现**（audit/08 §4.1.1）。后来者别把 1a6d780f 当原始值引用。
#   - 版本戳：《2026-11-26 记录值》（有文字记录，不是猜的）
#       kernel/include/generated/utsversion.h: UTS_VERSION "#10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026"
#       kernel/include/generated/compile.h:   LINUX_COMPILE_BY "brejce" / LINUX_COMPILE_HOST "brejce-linux-game"
#     所以默认 KBUILD_BUILD_VERSION=10、TIMESTAMP="Wed Nov 25 22:56:49 CST 2026"、USER=brejce、HOST=brejce-linux-game，
#     环境变量可覆盖。注意：对齐这 4 个变量**仍不能**位级复现原始 Image.gz（audit/08 §4.1.1 实测），
#     树内增量编=可操作重建，不等于可复现性证明；要验证就得 --from-scratch。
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
EXPECT_IMG_BYTES=17495530          # 参考值：当前树内增量产物（12:22 那次）；随工具链/版本戳变化，不是可复现目标
EXPECT_DTB_BYTES=96520             # 2026-11-26 实测 eliza-retroidpocket-rpduo.dtb
ORIG_IMG_REF="736ad80a…6bf352 / 17,495,650 B / 11-25 22:57"   # 原件（12:22 重编后不可复现，仅作记录）
KO_TOL="${KO_TOL:-0}"              # 默认 0：1580 是精确实测值。只有已知口径差异时才用 KO_TOL=N 放宽
KEEP_PREV="${KEEP_PREV:-5}"        # 旧产物备份保留最近 N 份（每份约 64MB）

DEVICE="${RPUO_DEVICE:-rpduo}"
JOBS="${JOBS:-$(nproc)}"
STAGE="$ROOT/build/kernel-staging"
ART="$ROOT/build/kernel-artifacts"
CONF_BACKUP="$ROOT/build/kernel-config.backup"

# 版本戳：默认值来自 kernel/include/generated/{utsversion.h,compile.h}（见头部注释），env 可覆盖
KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-10}"
KBUILD_BUILD_TIMESTAMP="${KBUILD_BUILD_TIMESTAMP:-Wed Nov 25 22:56:49 CST 2026}"
KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-brejce}"
KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-brejce-linux-game}"

DRY=1
APPLY_PATCHES=0
USE_DEVICE=1
FROM_SCRATCH=0
DO_BACKUP=1
STAGE_ROOTFS=0

usage() {
  cat <<'EOF'
build-kernel.sh —— 重建 rpduo 内核（树内构建，会覆盖 kernel/ 里 11-13 的旧产物）

用法:
  ./scripts/build-kernel.sh [选项]

选项:
  --dry-run          只读检查 + 打印计划（默认）
  --build            真正执行构建（树内 make，会覆盖 kernel/ 里的旧 Image.gz/DTB/.ko）
  --from-scratch     --build 前先 `make ARCH=arm64 LLVM=1 clean` 再全量编；
                     用于验证"从零可复现"，耗时 10-20 分钟。不会跑 mrproper（.config 必须保留）
  --apply-patches    补丁未应用时允许应用（正向预检 + 备份 .orig，失败自动回滚；需 --build）
  --no-backup        不备份旧产物（默认备份到 build/kernel-artifacts/prev-<时间戳>/）
  --keep-prev N      旧产物备份保留份数（默认 5；每份约 64MB）
  --stage-rootfs     --build 后把 build/kernel-staging/lib/modules/$KREL 同步到
                     rootfs/usr/lib/modules/$KREL 并 depmod -b rootfs；重刷镜像前必须（esp-update 不写模块）
  --no-device        dry-run 时跳过 `ssh rpduo` 只读核对
  -j, --jobs N       并发（默认 nproc）
  -h, --help         显示本帮助

环境变量:
  RPUO_DEVICE=rpduo  设备 ssh 别名（只用于只读核对）
  JOBS=8             同 --jobs
  KO_TOL=0           模块数容差（默认 0：1580 是精确实测值；只有已知口径差异才放宽）
  KBUILD_BUILD_VERSION=10   uname -v 的 #N（默认 10，对齐设备现状/utsversion.h）
  KBUILD_BUILD_TIMESTAMP="Wed Nov 25 22:56:49 CST 2026"
  KBUILD_BUILD_USER=brejce
  KBUILD_BUILD_HOST=brejce-linux-game
                     以上 4 个版本戳默认值取自 kernel/include/generated/{utsversion.h,compile.h}，

做什么:
  1) 检查工具链（clang/ld.lld/LLVM binutils/make/gzip/bc/flex/bison/depmod）
  2) 核对 .config sha256、关键 CONFIG_*、kernelrelease、版本戳记录源、两个扬声器补丁状态
  3) --build 时: 备份旧产物（arch/arm64/boot/{Image,Image.gz}+DTB+System.map+.config.old）→ 备份 .config
     → [--from-scratch: make clean]
     → make -C kernel ARCH=arm64 LLVM=1 -jN Image.gz dtbs modules（就地编）
     → modules_install（INSTALL_MOD_STRIP=1）到 build/kernel-staging → depmod -b
     → [--stage-rootfs: 同步到 rootfs/usr/lib/modules/$KREL]
  4) 收产物到 build/kernel-artifacts/: Image.gz、rpduo.dtb、System.map、kernelrelease、SHA256SUMS

会被覆盖（旧产物，不入库，可覆盖）:
  kernel/vmlinux、kernel/System.map、kernel/arch/arm64/boot/{Image,Image.gz}、
  kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb、树内 *.ko
  （旧产物默认先备份到 build/kernel-artifacts/prev-<时间戳>/）
不会被覆盖:
  kernel/.config（备份到 build/kernel-config.backup）、源码、补丁

输出目录（可重建，不入库）:
  build/kernel-staging/lib/modules/7.3.0/  部署用模块树
  build/kernel-artifacts/  给 esp-update.sh 用的最终产物
  build/kernel-artifacts/prev-<时间戳>/    构建前旧产物备份
  build/patch-backup/<时间戳>/              --apply-patches 前的源码 .orig 备份

确定性与基线：同源码连续两次 --from-scratch 应得 Image.gz 94f7fd7f…（17,495,528B）；
  对照副本 build/kernel-artifacts/Image-baseline-94f7fd7f.bin（未压缩 Image，sha256 40dc45db…ffe1a8）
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
    --from-scratch)  FROM_SCRATCH=1 ;;
    --no-backup)     DO_BACKUP=0 ;;
    --keep-prev)     KEEP_PREV="${2:?--keep-prev 需要一个数字}"; shift ;;
    --stage-rootfs)  STAGE_ROOTFS=1 ;;
    -j|--jobs)       JOBS="${2:?--jobs 需要一个数字}"; shift ;;
    -h|--help)       usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
case "$JOBS" in ''|*[!0-9]*) die "--jobs 必须是正整数（收到: $JOBS）";; esac
case "$KO_TOL" in ''|*[!0-9]*) die "KO_TOL 必须是非负整数（收到: $KO_TOL）";; esac
case "$KEEP_PREV" in ''|*[!0-9]*) die "--keep-prev 必须是非负整数（收到: $KEEP_PREV）";; esac
[ "$KEEP_PREV" -ge 1 ] || die "--keep-prev 至少为 1"

# ------------------------------------------------------------------ 1. 工具链
say "1. 工具链"
missing=()
for t in clang ld.lld llvm-ar llvm-nm llvm-strip llvm-objcopy llvm-objdump llvm-readelf \
         make gzip bc flex bison depmod; do
  have "$t" || missing+=("$t")
done
if [ ${#missing[@]} -gt 0 ]; then
  bad "缺工具: ${missing[*]}"
  echo "   Arch: sudo pacman -S clang lld llvm make gzip bc flex bison kmod"
  exit 1
fi
ok "clang/ld.lld/LLVM binutils/make/gzip/bc/flex/bison/depmod 都在"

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
  *'=y')
    if [ -e "$K/.git" ]; then
      die "kernel/.git 存在：kernel/scripts/setlocalversion:73 会给 kernelrelease 加 -g<hash>，
      模块路径就变成 $KREL-g<hash>，与 rootfs/设备对不上；删掉 kernel/.git 再编"
    fi
    ok "CONFIG_LOCALVERSION_AUTO=y 且 kernel/ 无 .git → 版本保持纯 7.3.0
        （依据 kernel/scripts/setlocalversion:73：git rev-parse --show-cdup 非空即提前 return）" ;;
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

# 版本戳记录源交叉核对（只读）：确认默认值与上一次构建记录一致
UTSV="$K/include/generated/utsversion.h"
COMPILEH="$K/include/generated/compile.h"
if [ -f "$UTSV" ]; then
  UTS_LINE="$(grep -o '"[^"]*"' "$UTSV" | head -1 | tr -d '"' || true)"
  # 精确比较：#N 前缀 + 以 TIMESTAMP 结尾（不用子串，避免前缀相同但值不同时误通过）
  uts_ok=1
  case "$UTS_LINE" in "#$KBUILD_BUILD_VERSION "*) : ;; *) uts_ok=0 ;; esac
  case "$UTS_LINE" in *" $KBUILD_BUILD_TIMESTAMP") : ;; *) uts_ok=0 ;; esac
  if [ "$uts_ok" = 1 ]; then
    ok "版本戳与 utsversion.h 记录逐字一致：#$KBUILD_BUILD_VERSION … $KBUILD_BUILD_TIMESTAMP"
  else
    warn "utsversion.h 记录「$UTS_LINE」≠ 期望「#$KBUILD_BUILD_VERSION … $KBUILD_BUILD_TIMESTAMP」"
  fi
fi
if [ -f "$COMPILEH" ]; then
  CBY="$(grep -E 'LINUX_COMPILE_BY' "$COMPILEH" | grep -o '"[^"]*"' | head -1 | tr -d '"' || true)"
  CHOST="$(grep -E 'LINUX_COMPILE_HOST' "$COMPILEH" | grep -o '"[^"]*"' | head -1 | tr -d '"' || true)"
  if [ "$CBY" = "$KBUILD_BUILD_USER" ] && [ "$CHOST" = "$KBUILD_BUILD_HOST" ]; then
    ok "版本戳 user/host 与 compile.h 记录一致：$CBY@$CHOST"
  else
    warn "compile.h 记录 $CBY@$CHOST，默认 $KBUILD_BUILD_USER@$KBUILD_BUILD_HOST（不一致就自己 export）"
  fi
fi

KO_STALE="$(find "$K" -name '*.ko' | wc -l)"
if [ -f "$K/arch/arm64/boot/Image.gz" ]; then
  IMG_OLD="$(stat -c '%s 字节, 修改于 %y' "$K/arch/arm64/boot/Image.gz")"
else
  IMG_OLD="（无）"
fi
VMLINUX_OLD="（无）"
[ -f "$K/vmlinux" ] && VMLINUX_OLD="$(stat -c '%s 字节, 修改于 %y' "$K/vmlinux")"
echo "  源树现状（11-13 旧 .config 的遗留）:"
echo "    .ko: $KO_STALE 个（增量 --build 不清理旧 .ko，只有 --from-scratch 的 clean 才归零；别用 find 计数判断）"
echo "    当前 .config 预期: $EXPECT_KO 个（以 modules.order / modules_install 为准）"
echo "    树内 Image.gz: $IMG_OLD"
echo "    树内 vmlinux : $VMLINUX_OLD"

# ---------------------------------------------------------------- 3. 补丁状态
say "3. 内核补丁状态（0001/0002 扬声器 + 0003 BT MAC；patch -R --dry-run 只读反查）"
PATCH_MISSING=0
PATCH_LIST=()
for p in "$ROOT"/patches/0001-*.patch "$ROOT"/patches/0002-*.patch "$ROOT"/patches/0003-*.patch; do
  [ -f "$p" ] || die "缺补丁文件: $p"
  PATCH_LIST+=("$p")
  if ( cd "$K" && patch -p1 -R --dry-run --silent < "$p" ) >/dev/null 2>&1; then
    ok "$(basename "$p") 已应用"
  else
    bad "$(basename "$p") 未应用（或上下文已变）"
    PATCH_MISSING=1
  fi
done
if [ "$PATCH_MISSING" = 0 ] && [ "$APPLY_PATCHES" = 1 ]; then
  echo "  提示: 三个补丁均已应用，--apply-patches 无需动作（已忽略）"
fi

# 应用补丁：正向预检 → 备份被改文件到 build/patch-backup/<ts>/ → 应用；失败回滚
apply_patches() {
  local ts pdir p f rc=0
  ts="$(date +%Y%m%d-%H%M%S)"
  pdir="$ROOT/build/patch-backup/$ts"
  echo "  1) 正向预检（patch -p1 --dry-run，只读）"
  for p in "${PATCH_LIST[@]}"; do
    if ( cd "$K" && patch -p1 --dry-run --silent < "$p" ) >/dev/null 2>&1; then
      ok "$(basename "$p") 正向 --dry-run 通过"
    else
      die "补丁正向预检失败: $(basename "$p")（上下文已变？先手工看 kernel 源码，别硬来）"
    fi
  done
  echo "  2) 备份将被修改的文件 → build/patch-backup/$ts/"
  mkdir -p "$pdir"
  for p in "${PATCH_LIST[@]}"; do
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      f="${f#b/}"; f="${f%%$'\t'*}"
      [ -f "$K/$f" ] || die "补丁目标不存在: $f"
      mkdir -p "$pdir/$(dirname "$f")"
      cp -a "$K/$f" "$pdir/$f"
    done < <(grep -E '^\+\+\+ ' "$p" | sed -E 's/^\+\+\+ //')
  done
  echo "  3) 应用"
  for p in "${PATCH_LIST[@]}"; do
    if ( cd "$K" && patch -p1 --silent < "$p" ); then
      echo "  已应用 $(basename "$p")"
    else
      rc=1; break
    fi
  done
  if [ "$rc" -ne 0 ]; then
    warn "应用补丁失败 → 从 build/patch-backup/$ts/ 回滚源码"
    ( cd "$pdir" && find . -type f | while IFS= read -r f; do cp -a "$f" "$K/${f#./}"; done )
    die "补丁应用失败，已回滚（备份在 build/patch-backup/$ts）"
  fi
  ok "补丁全部应用成功（源码 .orig 备份在 build/patch-backup/$ts/）"
}

if [ "$PATCH_MISSING" = 1 ]; then
  echo "  修复: ( cd kernel && patch -p1 < ../patches/0001-…patch；0001/0002 扬声器 + 0003 BT MAC )"
  echo "    或: ./scripts/build-kernel.sh --build --apply-patches"
  if [ "$APPLY_PATCHES" = 1 ] && [ "$DRY" = 0 ]; then
    warn "--apply-patches：开始应用缺失补丁（先预检备份，失败回滚）"
    apply_patches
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
             KBUILD_BUILD_TIMESTAMP=$KBUILD_BUILD_TIMESTAMP
             KBUILD_BUILD_USER=$KBUILD_BUILD_USER  KBUILD_BUILD_HOST=$KBUILD_BUILD_HOST
             （默认值取自 kernel/include/generated/{utsversion.h,compile.h}；env 可覆盖）
  模式     : $([ "$FROM_SCRATCH" = 1 ] && echo 'from-scratch（先 make clean 再全量编）' || echo '增量（不 clean）')
  旧产物   : $([ "$DO_BACKUP" = 1 ] && echo "构建前备份到 build/kernel-artifacts/prev-<时间戳>/（Image/Image.gz、DTB、System.map、.config.old；保留最近 $KEEP_PREV 份）" || echo '--no-backup：不备份，覆盖即丢失')
  ⚠ 会被覆盖（旧产物，不入库）:
      kernel/vmlinux（$VMLINUX_OLD）
      kernel/System.map、kernel/arch/arm64/boot/Image、Image.gz（$IMG_OLD）
      kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb
      树内 $KO_STALE 个 *.ko（旧配置遗留；新配置预期 $EXPECT_KO 个）
  ✅ 不会动: kernel/.config（先备份到 build/kernel-config.backup）、源码（除 --apply-patches 会写 3 个补丁）、patches/
  步骤:
    1) （默认）备份旧产物 → build/kernel-artifacts/prev-<时间戳>/ + SHA256SUMS.prev（保留最近 $KEEP_PREV 份）
    2) cp kernel/.config → build/kernel-config.backup（并再核一次 sha256）
    3) [--from-scratch] make -C kernel ARCH=arm64 LLVM=1 clean   # 不跑 mrproper
    4) make -C kernel ARCH=arm64 LLVM=1 -j$JOBS Image.gz dtbs modules
    5) make -C kernel ARCH=arm64 LLVM=1 -j$JOBS \\
         INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH="$STAGE" modules_install   # 出树装模块
    6) depmod -b "$STAGE" -a $KREL
    7) [--stage-rootfs] 旧 rootfs 模块树先 mv 到 build/rootfs-modules-prev-<ts>/（可回滚），
       再同步 $STAGE/lib/modules/$KREL → rootfs/usr/lib/modules/$KREL + depmod -b rootfs
    8) 收产物 → "$ART"/{Image.gz, rpduo.dtb, System.map, kernelrelease, SHA256SUMS}
  预期模块数: $EXPECT_KO（2026-11-26 实测；容差 ±$KO_TOL）
  产物路径  :
    kernel/arch/arm64/boot/Image.gz                                  （参考 $EXPECT_IMG_BYTES B）
    kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb   （预期 $EXPECT_DTB_BYTES B）
    $STAGE/lib/modules/$KREL/
  原始记录  : Image.gz 原件 $ORIG_IMG_REF（不可复现；本树当前产物见第 2 节，别把当前值当原始值）
  备份保留  : 最近 $KEEP_PREV 份 prev-*（build/kernel-artifacts/prev-<时间戳>/，每份约 64MB）
  部署（在掌机上）:
    ./scripts/esp-update.sh --kernel "$ART/Image.gz" --dtb "$ART/rpduo.dtb"
EOF

if [ "$DRY" = 1 ]; then
  say "dry-run 结束：没有写任何文件。确认无误后加 --build 真编（增量 1-3 分钟 / 全量 10-20 分钟）"
  exit 0
fi

# ------------------------------------------------------------------ 6. 备份
say "6. 备份旧产物 + .config"
mkdir -p "$ROOT/build" "$ART"
if [ "$DO_BACKUP" = 1 ]; then
  TS="$(date +%Y%m%d-%H%M%S)"
  PREV="$ART/prev-$TS"
  n=0
  for f in "arch/arm64/boot/Image" "arch/arm64/boot/Image.gz" \
           "arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb" \
           "System.map" ".config.old"; do
    if [ -f "$K/$f" ]; then
      mkdir -p "$PREV/$(dirname "$f")"
      cp -a "$K/$f" "$PREV/$f"
      n=$((n+1))
    fi
  done
  if [ "$n" -gt 0 ]; then
    ( cd "$PREV" && find . -type f ! -name 'SHA256SUMS.prev' -print0 | xargs -0 sha256sum > SHA256SUMS.prev )
    ok "旧产物已备份 → build/kernel-artifacts/prev-$TS/（$n 个文件 + SHA256SUMS.prev）"
    echo "     若真编出问题，恢复: cp -a build/kernel-artifacts/prev-$TS/arch build/kernel-artifacts/prev-$TS/System.map kernel/   （注意会覆盖新产物）"
    # 只保留最近 KEEP_PREV 份（每份约 64MB，别无限增长）
    mapfile -t PREV_DIRS < <(ls -1dt "$ART"/prev-* 2>/dev/null | tail -n +$((KEEP_PREV + 1)) || true)
    if [ "${#PREV_DIRS[@]}" -gt 0 ]; then
      rm -rf "${PREV_DIRS[@]}"
      echo "     已清理更早的旧产物备份 ${#PREV_DIRS[@]} 份（保留最近 $KEEP_PREV 份）"
    fi
  else
    rmdir "$PREV" 2>/dev/null || true
    warn "没有可备份的旧产物（首次构建 / 刚 clean 过？）"
  fi
else
  echo "  --no-backup：跳过旧产物备份（覆盖即丢失）"
fi

cp -f "$K/.config" "$CONF_BACKUP"
CONF_SHA_NOW="$(sha256sum "$K/.config" | cut -d' ' -f1)"
[ "$CONF_SHA_NOW" = "$CONF_SHA_EXPECT" ] \
  && ok "kernel/.config sha256=${CONF_SHA_NOW:0:16}… 未变，已备份 → build/kernel-config.backup" \
  || warn "kernel/.config sha256=${CONF_SHA_NOW:0:16}… ≠ 记录 ${CONF_SHA_EXPECT:0:16}…（已备份，编完可用它还原）"

# ------------------------------------------------------------------ 7. 构建
say "7. 树内构建（失败即停；这一步会覆盖 kernel/ 里的旧产物）"
if [ "$FROM_SCRATCH" = 1 ]; then
  echo "  \$ make -C kernel ARCH=arm64 LLVM=1 clean   （--from-scratch；不跑 mrproper，.config 保留）"
  make -C "$K" ARCH=arm64 LLVM=1 clean
  ok "clean 完成（.config 未动；旧 .o/.ko/Image/DTB 已删）"
fi

echo "  \$ make -C kernel ARCH=arm64 LLVM=1 -j$JOBS Image.gz dtbs modules"
# 版本戳 4 个变量总是显式传：设备 uname -v=#10，且 compile.h/utsversion.h 记录了 2026-11-25 那次构建的值
BUILD_ENV=(env
  "KBUILD_BUILD_VERSION=$KBUILD_BUILD_VERSION"
  "KBUILD_BUILD_TIMESTAMP=$KBUILD_BUILD_TIMESTAMP"
  "KBUILD_BUILD_USER=$KBUILD_BUILD_USER"
  "KBUILD_BUILD_HOST=$KBUILD_BUILD_HOST")
"${BUILD_ENV[@]}" make -C "$K" ARCH=arm64 LLVM=1 -j"$JOBS" Image.gz dtbs modules

echo "  \$ make -C kernel … modules_install（INSTALL_MOD_STRIP=1，出树到 build/kernel-staging）"
"${BUILD_ENV[@]}" make -C "$K" ARCH=arm64 LLVM=1 -j"$JOBS" \
     INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH="$STAGE" modules_install

KREL="$(tr -d ' \n' < "$K/include/config/kernel.release")"
[ -n "$KREL" ] || die "构建后读不到 kernel/include/config/kernel.release"
echo "  \$ depmod -b $STAGE -a $KREL"
depmod -b "$STAGE" -a "$KREL"

if [ "$STAGE_ROOTFS" = 1 ]; then
  say "7b. 同步模块到 rootfs（--stage-rootfs）"
  RF_MOD="$ROOT/rootfs/usr/lib/modules/$KREL"
  [ -d "$ROOT/rootfs" ] || die "rootfs/ 不存在，无法 --stage-rootfs"
  TS_RF="$(date +%Y%m%d-%H%M%S)"
  RF_PREV="$ROOT/build/rootfs-modules-prev-$TS_RF"
  mkdir -p "$ROOT/build"
  if [ -d "$RF_MOD" ]; then
    mv "$RF_MOD" "$RF_PREV"
    warn "旧 rootfs 模块树已移到 build/rootfs-modules-prev-$TS_RF（rootfs/ 被 git 忽略，这是唯一回滚副本）"
  fi
  mkdir -p "$ROOT/rootfs/usr/lib/modules"
  if ! cp -a "$STAGE/lib/modules/$KREL" "$ROOT/rootfs/usr/lib/modules/"; then
    [ -d "$RF_PREV" ] && mv "$RF_PREV" "$RF_MOD"
    die "cp -a 模块失败：已回滚旧 rootfs 模块树"
  fi
  if ! depmod -b "$ROOT/rootfs" -a "$KREL"; then
    rm -rf "$RF_MOD"
    [ -d "$RF_PREV" ] && mv "$RF_PREV" "$RF_MOD"
    die "depmod -b rootfs 失败：已回滚旧 rootfs 模块树"
  fi
  ok "模块已同步: rootfs/usr/lib/modules/$KREL（merged-usr）"
  # rootfs 模块备份也只留最近 2 份（每份 82MB）
  mapfile -t RF_PREVS < <(ls -1dt "$ROOT"/build/rootfs-modules-prev-* 2>/dev/null | tail -n +3 || true)
  if [ "${#RF_PREVS[@]}" -gt 0 ]; then
    rm -rf "${RF_PREVS[@]}"
    echo "     已清理更早的 rootfs 模块备份（保留最近 2 份）"
  fi
  echo "  ⚠ 重刷镜像前必须做这一步（或等价操作）：esp-update.sh 只写 ESP(Image.gz+DTB)，不写模块。"
else
  echo "  提示: 模块只在 build/kernel-staging，没进 rootfs/。重刷镜像前需要同步模块"
  echo "        （用 --stage-rootfs 或手工 cp -a ... rootfs/usr/lib/modules/$KREL && depmod -b rootfs）"
fi

# ------------------------------------------------------------ 8. 收产物 + 结果
say "8. 收产物 + 结果"
IMG="$K/arch/arm64/boot/Image.gz"
IMG_RAW="$K/arch/arm64/boot/Image"
DTB="$K/arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb"
SYS="$K/System.map"
[ -s "$IMG" ]     || die "构建结束但缺 $IMG"
[ -s "$IMG_RAW" ] || die "构建结束但缺 $IMG_RAW"
[ -s "$DTB" ]     || die "构建结束但缺 $DTB（检查 CONFIG_ARCH_QCOM / dtb-y 是否还在）"
[ -s "$SYS" ]     || die "缺 $SYS（depmod/调试都要用）"
gzip -t "$IMG" || die "$IMG 不是有效 gzip"

IMG_BYTES="$(stat -c %s "$IMG")"
DTB_BYTES="$(stat -c %s "$DTB")"
if [ "$IMG_BYTES" != "$EXPECT_IMG_BYTES" ]; then
  if [ "$FROM_SCRATCH" = 1 ]; then
    echo "  Image.gz 大小 $IMG_BYTES B（参考值 $EXPECT_IMG_BYTES；--from-scratch 全量编不按参考值验收）"
  else
    warn "Image.gz 大小 $IMG_BYTES B ≠ 参考 $EXPECT_IMG_BYTES B（版本戳/工具链不同会变；若差很多先查内容）"
  fi
fi
if [ "$DTB_BYTES" != "$EXPECT_DTB_BYTES" ]; then
  warn "rpduo.dtb 大小 $DTB_BYTES B ≠ 记录 $EXPECT_DTB_BYTES B（源文件改过？）"
fi

cp -f "$IMG" "$ART/Image.gz"
cp -f "$DTB" "$ART/rpduo.dtb"
cp -f "$SYS" "$ART/System.map"
printf '%s\n' "$KREL" > "$ART/kernelrelease"
KO_BUILT="$(find "$STAGE/lib/modules/$KREL" -name '*.ko' 2>/dev/null | wc -l)"

( cd "$ART" && sha256sum Image.gz rpduo.dtb System.map > SHA256SUMS )

ls -lh "$ART/Image.gz" "$ART/rpduo.dtb" "$ART/System.map"
cat "$ART/SHA256SUMS"
echo "  Image.gz size : $IMG_BYTES B（参考 $EXPECT_IMG_BYTES）"
echo "  原始记录      : $ORIG_IMG_REF（不可复现；当前 sha 见上，别当原始值引用）"
echo "  rpduo.dtb size: $DTB_BYTES B（记录 $EXPECT_DTB_BYTES）"
echo "  kernelrelease : $KREL（uname -v = #$KBUILD_BUILD_VERSION, $KBUILD_BUILD_TIMESTAMP）"
echo "  模块          : $KO_BUILT 个（记录值 $EXPECT_KO，容差 ±$KO_TOL）"
DIFF=$(( KO_BUILT > EXPECT_KO ? KO_BUILT - EXPECT_KO : EXPECT_KO - KO_BUILT ))
if [ "$DIFF" -gt "$KO_TOL" ]; then
  warn "模块数 $KO_BUILT 与记录值 $EXPECT_KO 偏差 $DIFF > $KO_TOL —— .config 没变的话说明有驱动没编出来，先查 make 日志"
else
  ok "模块数 $KO_BUILT 与记录值 $EXPECT_KO 偏差 $DIFF（≤$KO_TOL）"
fi
echo "  模块树        : $STAGE/lib/modules/$KREL"
echo "  .config 备份  : build/kernel-config.backup（sha256=$CONF_SHA_NOW）"
echo
echo "下一步（在掌机上）: ./scripts/esp-update.sh --kernel \"$ART/Image.gz\" --dtb \"$ART/rpduo.dtb\""
[ "$STAGE_ROOTFS" = 1 ] || echo "  别忘了模块：重刷镜像前同步 rootfs/usr/lib/modules/$KREL（--stage-rootfs）"
