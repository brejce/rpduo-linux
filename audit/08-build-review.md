# 08 内核构建可复现性复核 + build-kernel.sh 评审

- 范围：从 `kernel/` 树重建 `Image.gz` + `eliza-retroidpocket-rpduo.dtb`（+ 模块）的准确配方；`scripts/build-kernel.sh` **v4（359 行 / 18,661B / 12:23:58）**已逐行审（v3 356 行/12:19:45 是上版），见 §9。
- 结论一句话：**配置与工具链都能钉死到可重建出功能等价的 Image.gz/DTB；但 12:19-12:23 的真编实测（同 4 个 `KBUILD_BUILD_*`、同 `LLVM=1`）产出 `Image.gz` `1a6d780f…` ≠ 设备版 `736ad80a…`，位级一致未能复现，需干净树对照定位（§4.1.1）**；模块数不是任务书说的 1578，而是 **1580**（真编后 `modules.order` 已实测 1580 行；`find *.ko` 仍数出 1582 是旧 `zstd.ko`/`zstd_compress.ko` 残留造成的假象）。仓库只补了 `build-kernel.sh` 还不足以覆盖"补丁 + 两处未记录手改 + config 合并"三件事。

---

## 1. 工具链判定：纯 `LLVM=1`，不需要 `CROSS_COMPILE`

| 证据 | 内容 |
|---|---|
| `kernel/.config` / `include/config/auto.conf` | `CONFIG_CC_IS_CLANG=y`、`CONFIG_CLANG_VERSION=230105`、`CONFIG_LD_IS_LLD=y`、`CONFIG_LLD_VERSION=230105`、`CONFIG_GCC_VERSION=0` |
| `include/generated/compile.h` | `LINUX_COMPILER "clang version 23.1.5, LLD 23.1.5"` |
| `vmlinux` 的 `.comment` | `Linker: LLD 23.1.5` / `clang version 23.1.5` |
| 实际命令残留 | `.vmlinux.cmd`、`.Image.cmd`、`.version-timestamp.o.cmd` 全部是 `llvm-objcopy` / `clang --target=aarch64-linux-gnu`，无 `aarch64-linux-gnu-gcc` |
| `kernel/Makefile:535` | `STRIP = $(LLVM_PREFIX)llvm-strip$(LLVM_SUFFIX)`（LLVM=1 时）；`CROSS_COMPILE` 分支在 :547，未使用 |
| 宿主 | clang 23.1.5、ld.lld 23.1.5、llvm-strip/llvm-objcopy 均在 PATH；`aarch64-linux-gnu-gcc 16.2.0` 虽装了但与本内核无关 |

**配方必须写 `LLVM=1`，不要写 `CROSS_COMPILE=aarch64-linux-gnu-`**（写了也不生效，反而可能误导后来者以为用 GCC 编的）。`.config` 里 `CONFIG_GCC_VERSION=0` 是判别 GCC 路线的硬指纹。

---

## 2. 精确目标名与产物

| 产物 | 目标 | 实际文件 | 现有 sha256 / 大小 |
|---|---|---|---|
| 内核 | `Image.gz`（`arch/arm64/Makefile:172` `KBUILD_IMAGE=$(boot)/Image.gz`；`Image.%: Image` 规则；`all: Image.gz`） | `arch/arm64/boot/Image.gz` | `736ad80a…6bf352`，17,495,650B |
| 解压内核 | `Image`（`arch/arm64/boot/Makefile:28`） | `arch/arm64/boot/Image` | `dbd661cc…`，48,122,368B |
| DTB | `dtbs`（单独目标，**不是** `Image.gz` 的依赖） | `arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb` | `6eceb25f…f4d1de`，96,520B |
| DTB 源 | `arch/arm64/boot/dts/qcom/Makefile:19` `dtb-$(CONFIG_ARCH_QCOM) += eliza-retroidpocket-rpduo.dtb` | `eliza-retroidpocket-rpduo.dts` + `eliza-retroidpocket-common.dtsi` | — |

> ⚠️ 表内 `736ad80a…` / `dbd661cc…` 是 **12:19 真编前**的原始值。12:19-12:23 的树内重编已把它们覆盖为：`Image.gz` `1a6d780f0dcd3db84bffc67749417d15977b6a839c171e4c072ac1264c5f378a`（17,495,530B / mtime 12:22:36）、`Image` `306bafb39e2ed89285d89b30d9e7fa7b9ee74011be7ae13002bf152629aa8e50`（48,122,368B / 12:22:32）、`vmlinux` 重链于 12:22:31。DTB 未被重编（mtime 22:55:35 / sha `6eceb25f…` 不变）。原产物**未备份**，现在只能凭本文件记录的大小/sha 与 mtime 对照（见 §4.1.1、P0-1）。

注意两个易错点：
1. **DTB 名字是 `eliza-…`，不是 `sc8280xp-…`**（DTS 文件名同理）。ESP 里它被**重命名为 `/rpduo.dtb`**，BLS `arch.conf` 里写 `devicetree /rpduo.dtb`。
2. **`make Image.gz` 不编 DTB**。现有产物 mtime 也证明是两条命令：DTB 22:55:35 → Image.gz 22:57:02。配方必须显式带 `dtbs`。

ESP（safe.img p1，只读可见）布局：`/Image.gz`、`/rpduo.dtb`、`/initramfs-linux.img`（22,184,299B）、`/loader/loader.conf`、`/loader/entries/arch.conf`（`linux /Image.gz` / `initrd /initramfs-linux.img` / `devicetree /rpduo.dtb`）。initramfs 由 `scripts/make-gpt-image.sh` 生成（losetup --sector-size 512 + cpio+gzip），不在 kernel 树里。

---

## 3. 从 `kernel/` 树重建 Image.gz 的准确配方

> 前提：**绝对不要原地编**。原地 `make` 会改写 `kernel/.version`（`scripts/build-version` 写文件）、覆盖 `Image/Image.gz/DTB` 与模块产物，破坏审核基准。推荐**从 tarball 解压一份干净源码树**再编：既不动仓库树，也避免"源码树里混着旧产物"（9.5G 里有 5 万多个构建产物）导致 Kbuild 复用陈旧对象。`O=` 分离输出目录也可行，但在一片已 in-tree 构建过的源码树上用 `O=` 容易踩到 Kbuild 的"源码树不干净"检查，不如干净解压稳妥。

```bash
# 0) 干净源码树（推荐；1.8G，需要 ~3G 空闲）
cd /tmp && rm -rf rpduo-src && mkdir rpduo-src && cd rpduo-src
tar -xzf /home/brejce/Project/rpduo-linux/kernel-v7.3.tar.gz
SRC=/tmp/rpduo-src/linux-retroidpocket-v7.3

# 1) 源码差异：应用 2 个补丁 + 补 2 处未记录手改（见 §7）
cd "$SRC"
patch -p1 < /home/brejce/Project/rpduo-linux/patches/0001-ASoC-qcom-duo-speaker-s32-backend.patch
patch -p1 < /home/brejce/Project/rpduo-linux/patches/0002-ASoC-qcom-q6apm-allow-s32-playback.patch
#    BT MAC：从现 kernel/ 拷贝该 dtsi（或手工加 8 行，见 §7）
cp /home/brejce/Project/rpduo-linux/kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-common.dtsi \
   arch/arm64/boot/dts/qcom/eliza-retroidpocket-common.dtsi
#    mgmt.c：用 tarball 原版（现树里那处空白损坏不必保留）
#    （即不拷 kernel/net/bluetooth/mgmt.c）

# 2) 配置：直接复制现有 .config（不要跑 duo-arch.config 的"merge"——那个 merge 脚本不存在，且清单有损）
cp /home/brejce/Project/rpduo-linux/kernel/.config .config
sha256sum .config   # 应为 93e9185eb822df747595ec7cb8dfe4477937e780e7a5d9acb0e44e045347ad8e

# 3) 版本身份：固定到设备上那次的 #10 与时间戳（否则默认 scripts/build-version 会自增成 #11）
export KBUILD_BUILD_USER=brejce
export KBUILD_BUILD_HOST=brejce-linux-game
export KBUILD_BUILD_VERSION=10
export KBUILD_BUILD_TIMESTAMP="Wed Nov 25 22:56:49 CST 2026"
export LC_ALL=C

# 4) 编译（Image.gz；DTB 必须单独一条 dtbs）
make ARCH=arm64 LLVM=1 -j$(nproc) Image.gz
make ARCH=arm64 LLVM=1 -j$(nproc) dtbs

# 5) 模块（当前 .config 下应为 1580 个，见 §5）
make ARCH=arm64 LLVM=1 -j$(nproc) modules

# 6) 安装模块到 rootfs（Arch merged-usr：INSTALL_MOD_PATH 要给到 usr 前缀）
#    否则会装到 $R/rootfs/lib/modules 而不是 $R/rootfs/usr/lib/modules；必须带 strip
make ARCH=arm64 LLVM=1 \
     INSTALL_MOD_PATH=/home/brejce/Project/rpduo-linux/rootfs/usr \
     INSTALL_MOD_STRIP=1 modules_install

# 7) 部署（由 make-gpt-image.sh 做或手工）
#    arch/arm64/boot/Image.gz -> ESP /Image.gz
#    arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb -> ESP /rpduo.dtb（改名）
#    initramfs 由 scripts/make-gpt-image.sh 生成
```

等价的最小"只重建内核"命令（手册 §9.5 / §10 的版本，但**少了 dtbs 和版本固定**）：

```bash
cd kernel && make ARCH=arm64 LLVM=1 Image.gz -j16
```

这条能编出内核，但：(a) 产物不是设备上的 `#10`（会变成 `#N`）；(b) 不产出 DTB；(c) 原地编译会改写 `.version`/覆盖产物。

---

## 4. 位级一致的条件与核对方法

### 4.1 理论上可以位级一致

- `Image.gz` 的生成命令是 `cat arch/arm64/boot/Image | gzip -n -f -9`（`.Image.gz.cmd`），`-n` 不写文件名/时间戳，gzip 1.15 对固定输入确定。
- `Image` 由 `llvm-objcopy -O binary -R .note -R .note.gnu.build-id -R .comment -S vmlinux` 得到（`.Image.cmd`）：build-id、`.comment` 被去掉；**在 `Image` 中 grep 构建路径命中 0 次**，即不依赖绝对构建目录；BTF 段不存在（`readelf -S vmlinux | grep .BTF` 无输出），无 BTF 路径/时间戳。
- 版本串全部来自可控输入：`include/generated/utsversion.h` = `#define UTS_VERSION "#10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026"`，其生成规则（`init/Makefile:32-58`）：
  - `build-version = $(or $(KBUILD_BUILD_VERSION), $(build-version-auto))`，未设置时执行 `scripts/build-version` 把 `.version` 从 10 自增成 11 → **必须显式 `KBUILD_BUILD_VERSION=10`**；
  - `build-timestamp = $(or $(KBUILD_BUILD_TIMESTAMP), $(shell LC_ALL=C date))` → **必须显式传与 `LC_ALL=C date` 同格式的字符串**（本机就是 `Wed Nov 25 22:56:49 CST 2026`）。
- `UNAME`/主机名：`KBUILD_BUILD_USER=brejce`、`KBUILD_BUILD_HOST=brejce-linux-game` 与现有 `compile.h` 一致（本机恰好同名，仍建议固定，换机才可复现）。
- `LOCALVERSION_AUTO=y` 但源码树无 `.git`：`scripts/setlocalversion` 输出空，`kernelrelease` = `7.3.0`（实测 `make -s kernelrelease` 返回 `7.3.0`）。**若从带 `.git` 的副本构建，会在版本串后加 `-g<hash>`，破坏位级一致**。
- DTB 由树内 `scripts/dtc` 编译，无时间戳；只要源文件（含 `common.dtsi` 的 BT MAC 8 行）和 dtc 版本一致，也应位级一致。

### 4.1.1 实测结果：位级一致未复现（2026-11-26 12:19-12:23）

按 §3 的版本身份变量，**在现树内**实际执行了一次构建（由 Lead/scripts-fixer 执行，我全程只读观察）：

```bash
KBUILD_BUILD_VERSION=10 KBUILD_BUILD_TIMESTAMP="Wed Nov 25 22:56:49 CST 2026" \
KBUILD_BUILD_USER=brejce KBUILD_BUILD_HOST=brejce-linux-game \
make -C kernel ARCH=arm64 LLVM=1 -j16 Image.gz dtbs modules
```

结果与原始产物的对照：

| 产物 | 原始（22:56-22:57） | 12:22 重编 | 判定 |
|---|---|---|---|
| `Image.gz` | `736ad80a…6bf352`，17,495,650B | `1a6d780f…c5f378a`，**17,495,530B**（12:22:36） | ❌ 差 120B，sha 不同 |
| `Image` | `dbd661cc…`，48,122,368B | `306bafb3…`，48,122,368B（12:22:32） | ❌ 大小相同但**内容不同** |
| DTB | `6eceb25f…`，96,520B | 未重编，`6eceb25f…`，96,520B | ✅ 不变 |
| 版本串 | `#10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026` | 逐字符相同（utsversion.h/compile.h/Image banner 均一致） | ✅ 版本身份对 |
| `.config` | sha `93e9185e…` | 未变（脚本/构建均未改） | ✅ |

关键推断：

- 差异**不是**版本串、配置、DTB、clang/LLD 版本造成的（这些全部核对为一致），而在 **`vmlinux` 的重链**：12:22:31 重新生成了 `vmlinux`、`vmlinux.unstripped`、`.tmp_vmlinux*`、`Module.symvers`、`modules.builtin.modinfo`、`scripts/module.lds`、`init/utsversion-tmp.h` 等。
- 原因**已缩小到"对象来源/构建状态"，可排除 4 个 `KBUILD_BUILD_*` 本身**：真编后 `include/generated/compile.h`（mtime 仍 16:08）与 `include/generated/utsversion.h`（mtime 仍 22:56:49）**都没有被重写**、内容与原始一致——这 4 个变量只喂这两个文件，不可能解释 Image 的代码/数据差异。实际被重编的是 **4,775 个 base `.o` + 1,580 个 `.mod.o`**（多为 11-13 旧配置遗留对象），并触发 `vmlinux` 重链（12:22:31）。即**原始 #10 Image 是从"11-13 旧对象 ∪ 11-25 新对象"的混合对象树链接出来的，这套对象状态现已不存在**；原始 sha 很可能无法由任何干净树构建复现。
- 对照实验仍值得做：用 §3 的**干净树**（tarball + 0001/0002 + BT MAC + 原版 `mgmt.c` + 原 `.config`）在同一组 4 变量下从零编一次，比 `Image.gz` sha256——它验证的是"能否造出一个自洽、可审计的 7.3.0 内核"，而不是找回 `736ad80a…`。本次未做（不在只读审核权限内，且会再写盘）。**结论：设备内核可被"功能等价地重建"，但其原始 `Image.gz` 位级不可复现（至少不是靠对齐 4 个环境变量），根因指向 22:56 那次增量构建的对象来源不可追溯。**

### 4.2 位级不一致时怎么核对（按强度排序）

1. `include/generated/utsversion.h` 字符串必须逐字符等于 `#10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026`；
2. `make -C kernel -s ARCH=arm64 LLVM=1 kernelrelease` = `7.3.0`；
3. `.config` sha256 = `93e9185e…347ad8e`（或与设备 `/proc/config.gz` `diff` 为 0）；
4. `vmlinux` `.comment` = clang/LLD 23.1.5；
5. DTB 语义比对：`dtc -I dtb -O dts 新dtb` vs 现有 dtb 反编译结果；至少确认 `compatible="retroidpocket,rpduo"`、`local-bd-address=[a5 a5 87 ec 06 b0]`、双 panel/双触控/`qcom,eliza-sndcard`；
6. `System.map` 符号计数（README 的 54/32/36/32/44/12/12）与 `nm` 关键符号；
7. 模块：`modules.order` 行数（应 1580）、`modules.builtin` 与设备安装树差异应为 0、`modinfo -F vermagic x.ko` = `7.3.0 SMP preempt mod_unload aarch64`；
8. 最后才是 `sha256sum Image.gz`：原始值 `736ad80a…`。**注意**：现树重编已实测不复现该值（§4.1.1），所以它只能作为"干净树 + 同环境"的位级判定指标，不能单独作为"构建失败"的判据。

### 4.3 不能位级一致的主要残余风险

- `KBUILD_BUILD_TIMESTAMP` 格式若写成 RFC3339（`2026-11-25T22:56:49+08:00`），`UTS_VERSION` 字符串会不同 → 不位级一致（功能无影响）；
- gzip / clang / LLD 版本哪怕小版本不同，压缩流或代码生成都可能变；
- 构建时 `-j` 并行度不影响结果（Kbuild 依赖固定），但 `make` 版本、`LC_ALL`（`mkcompile_h` 用 `LC_ALL=C`）会影响 `LINUX_COMPILER`/日期格式；
- 源码树若带 `.git`（`LOCALVERSION_AUTO`）或存在 `.scmversion`，版本串会变。

**建议**：把 `KBUILD_BUILD_VERSION`/`KBUILD_BUILD_TIMESTAMP`/`KBUILD_BUILD_USER`/`KBUILD_BUILD_HOST` 四个变量写进 `build-kernel.sh`（或至少文档），否则"重建出设备内核"只能做到功能等价、无法复现 sha。

---

## 5. 模块数修正：不是 1578，是 1580

任务书/上一轮结论说"当前 .config 应编 1578 = 1582 − 4（zstd/zram/zstd_compress/zsmalloc）"，**这个减 4 是错的**。证据：

| 事实 | 证据 |
|---|---|
| 树内 1582 个 `.ko`，其中与 zstd/zram/zsmalloc 相关只有 2 个：`crypto/zstd.ko`、`lib/zstd/zstd_compress.ko` | `find . -name '*.ko'`；**不存在** `drivers/block/zram/zram.ko`、`mm/zsmalloc.ko` |
| `modules.builtin`（当前配置，1510 行）比设备旧安装树（1506 行）多 4 行：`crypto/zstd.ko`、`drivers/block/zram/zram.ko`、`lib/zstd/zstd_compress.ko`、`mm/zsmalloc.ko` | `diff <(sort kernel/modules.builtin) <(sort 设备/modules.builtin)` |
| 把两文件规范化路径后：**由旧 `.ko` 转为 builtin 的恰好 2 个**（`crypto/zstd.ko`、`lib/zstd/zstd_compress.ko`）；**旧配置里既非模块也非 builtin、现在变 builtin 的恰好 2 个**（`drivers/block/zram/zram.ko`、`mm/zsmalloc.ko`，说明旧配置是 `=n`） | `comm -12` / `comm -13` 结果；`.config.old` 里 `ZRAM=y`、`ZSMALLOC=y`（22:08 时已改） |
| 旧设备模块列表（1582 个）里没有 zram/zsmalloc 条目 | `grep -E 'zram|zsmalloc' rootfs/usr/lib/modules/7.3.0/modules.order` 无输出 |

→ **当前配置模块数 = 1582 − 2 = 1580**（zram/zsmalloc 变内置不减少模块数，只是 `modules.builtin` 多两行）。**12:23 真编实测：`kernel/modules.order` 重生成后正好 1580 行，本判断已用实测确认**（原树 1582 行是 11-13 旧配置）。

**实测陷阱（重要）**：真编之后 `find kernel -name '*.ko' | wc -l` 仍然是 **1582**——`crypto/zstd.ko` 与 `lib/zstd/zstd_compress.ko` 这两个旧配置产物 make 不会主动删除，残留原地。判断模块数必须看 `kernel/modules.order` 行数（1580）、`build/kernel-staging` 里的实际安装数，或 `find` 后按 `modules.order`/`modules.builtin` 过滤，**不能直接数 `.ko`**。

补充：`.config.old`（22:08）与 `.config` 只差 35 行，其中就把 `ZSTD_COMPRESS m→y`；`CRYPTO_ZSTD` 在 `.config.old` 里已是 `=y`（更早改的）。所以"4 个模块全变内置"是误解——`crypto/zstd.ko` 与 `zstd_compress.ko` 是 11-13 旧模块，另外两个从来没编成模块。

**安装实测（Lead，12:20）**：`make … modules_install INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH=/tmp/stage-test` + `depmod -b /tmp/stage-test -a 7.3.0` 全过，产出 **1,580 个 .ko / 82M**——与设备 82M 同量级（设备是旧配置 1,582 个），且证实"当前配置 = 1580"这一口径在安装侧同样成立（脚本 v4 的 `EXPECT_KO=1580` 有实测支撑）。

---

## 6. `INSTALL_MOD_STRIP=1` 与 `depmod -b` 的必要性

- **`INSTALL_MOD_STRIP=1`**：`scripts/Makefile.modinst:76-85` 明确：定义后调用 `$(STRIP) --strip-debug $@`（`STRIP` 在 LLVM=1 下 = `llvm-strip`）。树内未 strip 的 1582 个 `.ko` 合计 **1,302,696,560B ≈ 1242MiB**；设备安装后 82MB。不 strip 会让 rootfs/镜像多出 ~1.1GB，且 debug 段对运行毫无用处。设备模块正是 `--strip-debug` 后的产物（无 `.debug_info`；`ath12k.ko` 设备 743,456B vs 树 13,524,288B 可作对照）。
- **`depmod`**：`make modules_install` 会自动跑 `scripts/depmod.sh`，它执行 `depmod -ae -F <objtree>/System.map -b $INSTALL_MOD_PATH <KERNELRELEASE>`（`scripts/depmod.sh:24-36`）。因此：
  - 必须给 `INSTALL_MOD_PATH`（`-b` 的目标根），否则 `depmod` 会按宿主 `/lib/modules` 算依赖，装进 rootfs 的模块树就没有正确的 `modules.dep`；
  - 必须存在 `System.map`，否则脚本只打印 warning 并 **跳过 depmod**（`depmod.sh:14-17`），结果是 `modules.dep` 缺失/过期，`ath12k=m` 这类模块在真机上 modprobe 解析不到依赖；
  - 如果把模块手工 `cp` 到镜像/rootfs（`make-gpt-image.sh` 现在就是 `cp -r rootfs/usr/lib/modules`），就必须自己补一次 `depmod -b <rootfs根> 7.3.0`，或者干脆用 `modules_install` 安装。
- 安装路径细节：Arch 是 merged-usr，模块在 `/usr/lib/modules`；`INSTALL_MOD_PATH=$ROOT/rootfs/usr` 才会落到 `rootfs/usr/lib/modules/7.3.0`。若给 `INSTALL_MOD_PATH=$ROOT/rootfs`，会落到 `rootfs/lib/modules/7.3.0`（在 merged-usr 上通常被 `/usr/lib` 符号链接掩盖，但镜像直接拷文件时容易出错）。

---

## 7. 两个补丁之外还有哪些未记录手改（重建会引入/丢失的差异）

全量 sha256 对比 `kernel-v7.3.tar.gz` 解压树后发现**只有 4 个文件不同**，其中 2 个是补丁，2 个是未记录手改：

| 文件 | 改动 | 影响 |
|---|---|---|
| `arch/arm64/boot/dts/qcom/eliza-retroidpocket-common.dtsi` | +8 行：bluetooth 节点加注释 + `local-bd-address = [a5 a5 87 ec 06 b0];`（BLT MAC，手册 §4.12 有同片段，但无补丁文件） | **必须保留**。不写则控制器上报占位地址 → `HCI_UNCONFIGURED` → mgmt 隐藏适配器 → bluetoothd 看不到设备 |
| `net/bluetooth/mgmt.c` | 455-458 行空白损坏：把 `hci_dev_test_flag(d, HCI_USER_CHANNEL))` 与 `continue;` 合成一行（中间 ` \t\t`） | 语义不变，但文件少一行 → `__LINE__`/调试信息偏移；**建议重建时还原为原始格式**（从 tarball 取原文件），没必要把这次手滑固化进仓库。12:19-12:23 的真编没有改回该文件（仍是 22:56:43 的损坏版），所以重编出的 Image 也带这处行号偏移 |
| `sound/soc/qcom/sc8280xp.c` | 补丁 0001（已应用，`-R --dry-run` rc=0） | 保留 |
| `sound/soc/qcom/qdsp6/q6apm-dai.c` | 补丁 0002（已应用，`-R --dry-run` rc=0） | 保留 |

**重建时的一致性处理**：
- 用 tarball 重新解压 → 应用 0001/0002 → 手工加 BT MAC 8 行（或从现 `kernel/` 拷该文件）→ `mgmt.c` 用 tarball 原版；
- 这样得到的源码树更干净，DTB 应与现有 `6eceb25f…` 一致（DTB 只受 common.dtsi 影响）。**Image.gz 的位级一致尚未证明**：12:22 的树内重编（带着这处 `mgmt.c` 行号偏移）已产出不同的 `1a6d780f…`（§4.1.1），所以"用现树原样构建保 sha"这条也不成立；唯一能判定的是干净树 + tarball 原版 `mgmt.c` 的从零构建（§3），若它也不等于 `736ad80a…`，则原始 #10 构建还有未记录的环境差异。
- 建议把 BT MAC 也落成 `patches/0003-…-bt-mac.patch`，否则"重建脚本"无法自动恢复这项（脚本只 application 0001/0002 就会丢蓝牙）。

---

## 8. 真机/ESP 取证边界（未验证项）

- 设备 `uname` = `7.3.0 #10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026`，与树内 `vmlinux` 内嵌串、`utsversion.h` 完全一致；设备 `/proc/config.gz` 与 `kernel/.config` 位级一致 → **运行中的内核就是本树这版 .config/源码构建的**。
- 但 **ESP 当前内容无法只读取证**：ESP `/dev/loop0p1` 是 root:disk 660，普通用户不可读，未 mount（审核纪律）。三份 Image.gz 大小不同：树 17,495,650B（22:57，对应启动中的 #10）、设备 `/boot` 陈旧副本 17,344,460B（21:29）、safe.img 的 ESP 副本 17,344,435B（18:04，`/rpduo.dtb` 96,483B 也是旧 DTB）。**若 safe.img 的 ESP 就是当前 ESP，则与运行内核矛盾**——更可能 safe.img 是旧备份镜像，不能当作"当前 ESP"证据。这条保持"未验证"。
- 另注意设备 `/boot`（rootfs 内的普通目录）不是 ESP 挂载点，其内容明显陈旧，**不能当启动来源**；手册/后来者若据此比对会被误导。

---

## 9. build-kernel.sh 逐行评审

评审对象：`scripts/build-kernel.sh` **v4，359 行 / 18,661B，mtime 2026-11-26 12:23:58**（v1 14997B/314 行、v2 15686B/321 行、v3 18,473B/356 行先后被覆盖；`bash -n` 通过）。本版最大变化：**放弃 `O=` 出树构建，改为树内（in-tree）构建**——这是在当前脏树上的唯一可行方式（P0-1 证据成立）。v4 相比 v3 已修：`EXPECT_KO` 改 1580（:47-48）、`scripts/esp-update.sh` 已落地（12,376B/12:21，配 `esp-mount.sh`）、`.gitignore` 加 `/build/`、`find -maxdepth` 已改对。**仍未修**：P0-1（旧产物无备份、无 `--from-scratch`）、P1-1（TIMESTAMP/USER/HOST 仍不固定，且 :33 注释仍称"历史值没有文字记录"）。评审期间（12:19-12:23）有真实构建进程在 `kernel/` 内执行，命令为 `KBUILD_BUILD_VERSION=10 KBUILD_BUILD_TIMESTAMP="Wed Nov 25 22:56:49 CST 2026" KBUILD_BUILD_USER=brejce KBUILD_BUILD_HOST=brejce-linux-game make ARCH=arm64 LLVM=1 -j16 Image.gz dtbs modules`；本次评审只读观察、未参与，其结果已回填 §4.1.1/§9.4。

### 9.1 必须改（P0/P1）

| # | 位置（v4 行号） | 问题 | 证据 | 修法 |
|---|---|---|---|---|
| P0-1 | 11-17、269、282、310-317 | 树内构建**覆盖** `kernel/` 里 11-13 旧产物；且树内是增量构建，**不能证明从零可复现** | ① 覆盖范围：`vmlinux`(470M)、`System.map`、`Image.gz`、DTB、1582 个旧 `.ko`——这是仓库里唯一的旧配置产物证据（§5/§7 引用它），一旦覆盖失败/结构变化无法回退。**且已实际发生**：12:22 的重编把 `vmlinux`/`Image`/`Image.gz`/`System.map`/`Module.symvers` 覆盖掉了，原始 `Image.gz` `736ad80a…` 现在只剩本文件记录，无法再取回对照（同见 §4.1.1）。② 增量：当前 `Image.gz` 22:57 已是最新、`.config` 22:08 早于 `auto.conf` 22:08:07、对象均不旧，再跑一次大概率 `Nothing to be done`，脚本会"成功"却什么都没重编；只有本次因传了 4 个 `KBUILD_BUILD_*`（compile.h/utsversion 变化）才触发重编。③ `O=` 不可行是对的：`kernel/Makefile:678-716` 在 `building_out_of_srctree` 下由 `outputmakefile` 检查 `$(srctree)/.config`、`$(srctree)/include/config`、`$(srctree)/arch/$(SRCARCH)/include/generated`，`kernel/` 三者全有 → `*** The source tree is not clean … mrproper`；该目标被 `config/%config/archprepare/prepare` 依赖（`kernel/Makefile:762、765、1418、2221`）。 | ① 构建前把旧产物备份到 `build/kernel-old-artifacts/`（至少 `vmlinux`、`Image.gz`、`System.map`、DTB；`.ko` 可不备），并记录 sha；② 增加 `--from-scratch`：用 `kernel-v7.3.tar.gz` 解压到 `build/kernel-src`（干净树）+ 补 0001/0002 + BT MAC + `cp kernel/.config`，在干净树上做 `O=` 构建，专门用于可复现性验证（当前已证明树内重编不能复现原始 sha，见 §4.1.1）；③ 文档写明"树内增量构建 = 可操作重建，不等于可复现性证明"。 |
| P1-1 | 24-25、31-32、81-82、186、271-273、312-316 | 仍未固定 `KBUILD_BUILD_TIMESTAMP/USER/HOST`，仍称"历史值没有文字记录" | 记录就在树里：`kernel/include/generated/utsversion.h` = `#define UTS_VERSION "#10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026"`；`kernel/include/generated/compile.h` = user `brejce`、host `brejce-linux-game`。正在跑的那次构建正是手动传了这 4 个变量；脚本默认只固定 `VERSION`（行 56）→ 默认 `uname -v` 日期变当天，无法位级复现。 | 写死默认值（env 可覆盖）：`TIMESTAMP="Wed Nov 25 22:56:49 CST 2026"`、`USER=brejce`、`HOST=brejce-linux-game`、`VERSION=10`；注释改为"记录在 include/generated/*"。 |
| P1-2 | 19、46-48、215、287、350-355 | ~~`EXPECT_KO=1578`~~ → **v4 已修为 `EXPECT_KO=1580`**；剩余问题：`KO_TOL=5` 仍偏宽（"少了 3 个模块"会静默通过） | v4 :46-48 = 1580/±5；12:23 真编 `kernel/modules.order` = 1580 行、`modules_install` 出 1580 个 .ko（Lead 实测 82M），口径已对 | 把 `KO_TOL` 收紧到 0（或 1）；注释保留"不要用 `find *.ko` 计数（旧 zstd/zstd_compress .ko 残留会得 1582）"的提醒（v4 :16/:20 已有）。 |
| P1-3 | 22-23、293、359 | ~~引用不存在的 `./scripts/esp-update.sh`~~ → **v4 已落地** `scripts/esp-update.sh`（12,376B/12:21）；`scripts/esp-mount.sh` 也在 | 文件存在，头部注释说明 ESP 布局/备份/校验/回滚流程；与本审计 §2 的 `/Image.gz` `/rpduo.dtb` `/loader/entries/arch.conf` 一致 | 保留；建议本审计之外再单独审 esp-update.sh（本次未逐行审，不在 task-13 范围）。 |

### 9.2 建议改（P2）

| # | 位置 | 建议 |
|---|---|---|
| S-1 | 128-129 | 工具检查漏 **`depmod`**（行 326 直接用；宿主已装 kmod 34.3）。缺它会在构建最后一步 `command not found` 退出（set -e）。 |
| S-2 | 235-240 | `--apply-patches` 直接 `patch -p1 --silent <`，应用前无正向 dry-run 预检；失败可能留半应用源码。建议先 `patch -p1 --dry-run` 正向确认再应用。 |
| S-3 | 284、291、319、353 | 模块只落 `build/kernel-staging/lib/modules/7.3.0`，脚本没有"进 rootfs/设备模块树"的步骤；设备/rootfs 是 merged-usr 的 `/usr/lib/modules/7.3.0`。esp-update 只覆盖 ESP 不覆盖 rootfs。建议加开关或明确打印 `cp -a $STAGE/lib/modules/$KREL "$ROOT/rootfs/usr/lib/modules/"` 及设备同步方式。 |
| S-4 | 325-326 | 手工 `depmod -b "$STAGE" -a` 与 `modules_install` 内建的 `scripts/depmod.sh`（`-ae -F $OUT/System.map -b $INSTALL_MOD_PATH`）重复；幂等无害，可删或注明"保险"。 |
| S-5 | 51-53、306 | ~~`.gitignore` 无 `/build/`~~ → **v4 已加**（`/build/` 与 `/.build/` 均在 .gitignore 末尾） | ✅ 已修 |
| S-6 | 191-196 | `KREL` 读缓存 `kernel/include/config/kernel.release`（当前 7.3.0 正确）；dry-run 时可能陈旧。建议与 Makefile 版本不一致时回退计算并提示。 |
| S-7 | 172 | ~~`find -maxdepth` 位置 warning~~ → **v4 已改**（当前脚本无该行，改用 `[ -f ... ]` 直接判断） | ✅ 已修 |
| S-8 | 123 | `JOBS` 校验允许 0（`make -j0` 报错）；建议 `[ "$JOBS" -ge 1 ]`。 |
| S-9 | 340 | 只存 `SHA256SUMS`，未与期望值比较。固定 4 个 `KBUILD_BUILD_*` 后 `Image.gz` 期望 `736ad80a…`、DTB 期望 `6eceb25f…`（DTB 只受 common.dtsi 影响，确定性高；Image 位级一致性待真编验证）。建议加可选 `--expect-sha` 作为验收。 |
| S-10 | 182-184 | 关键 CONFIG 只查 `CC_IS_CLANG/LLD_VERSION/MODULES`；建议加 `QCOM_OCMEM=y`、`ATH12K=m`、`DRM_MSM=y`（README §1 的两个坑，配错会静默降级/链接失败）。 |

### 9.3 评审门槛逐条对照（v4）

| 门槛 | 结果 |
|---|---|
| `LLVM=1`，非 GCC/CROSS_COMPILE，注释版本 | ✅ 行 20-21、317；`aarch64-linux-gnu-gcc` 只记录不参与 |
| 校验 `.config`（sha/关键项） | ⚠️ sha ✅（行 176-181），关键 CONFIG 只查 3 项（S-10） |
| 固定 `VERSION/TIMESTAMP/USER/HOST` | ❌ 只固定 VERSION（P1-1） |
| 补丁方向正确（`patch -R --dry-run`） | ✅ 行 225，只读；与 §3 实测一致 |
| 覆盖 BT MAC 未记录手改 | ✅ 树内构建保留 `kernel/...common.dtsi`（MAC 在树里）；⚠️ 若做 `--from-scratch` 必须补，否则 DTB 丢 MAC → `HCI_UNCONFIGURED` 蓝牙不可见 |
| 目标 `Image.gz` + `dtbs` 分开、DTB 名/部署改名 | ✅ 行 282、328-334 |
| `INSTALL_MOD_STRIP=1`、`INSTALL_MOD_PATH`、`System.map`/depmod | ⚠️ strip ✅（行 321）、depmod ✅（行 326）、System.map ✅（行 335）；`INSTALL_MOD_PATH=$STAGE` 不是 `rootfs/usr`（S-3） |
| `-j $(nproc)` | ✅ 行 50/317 |
| 避免原地构建污染 | ❌ 已改为树内（P0-1 的取舍：可行但破坏旧产物、无法证明从零可复现） |
| 成功后核对 sha/模块数（1580） | ✅ 模块数常量已改 1580、打印与容差检查（行 347-355，S-9 的"与期望 sha 比较"仍未做）；`modules.order`/staging 计数口径正确 |
| dry-run 是否写盘 | ✅ 无写盘副作用：`DRY=1` 在行 299-301 直接 exit，早于 `mkdir -p build`（行 306）与任何 `cp`；只做 `patch -R --dry-run`、`find`、`stat` 和可选 `ssh rpduo` 只读查询（BatchMode/5s 超时，`--no-device` 可跳过）。唯一注意：dry-run 不创建 `build/`，`base/build/` 不存在时 `ls build` 会让人误以为构建过 |

### 9.4 小结

- v4 把"不可行的 `O=` 方案"改成"可行的树内方案"，方向正确，并已修 P1-2（1580）、P1-3（esp-update.sh 落地）、S-5/S-7；仍未修 P0-1（旧产物无备份、无 `--from-scratch`）、P1-1（TIMESTAMP/USER/HOST 不固定，:33 注释仍称"历史值没有文字记录"）、S-1（depmod 不在工具检查里）、S-3（模块不进 rootfs/usr/lib/modules）。树内增量构建靠 mtime 判定，无法从头证明可复现，并已实际覆盖仓库里唯一的旧产物证据（vmlinux/Image.gz/System.map/DTB，§4.1.1）。
- 评审期间（12:19 起）的真实构建已完成，结果见 §4.1.1：`Image.gz` = `1a6d780f…`（17,495,530B）**≠ 原始 `736ad80a…`**，`Image` `306bafb3…` 也 ≠ 原始；版本串/配置/DTB 全部一致。→ **即使 4 个 `KBUILD_BUILD_*` 全对齐，树内增量构建也不能复现原 sha**，P0-1 的"树内增量 ≠ 可复现性证明"从推断变为实测证据。要判定是树脏还是原始环境未记录，必须做 `--from-scratch` 干净树对照。
- `modules.order` 已实测 **1580** 行（P1-2 定稿依据）；但 `find kernel -name '*.ko'` 仍 1582，脚本若按 `.ko` 计数会误报，必须按 `modules.order`/staging 计数（§5 陷阱）。
- 结论：脚本修完 **P1-1（固定 4 个版本戳默认值）+ P0-1（旧产物备份 / --from-scratch）+ S-3（模块进 rootfs/usr/lib/modules）+ S-1（depmod 检查）+ S-2（--apply-patches 正向预检）**后可作为配方入口；当前 v4 对"能重建出功能等价 Image.gz + 模块"已够用，对"审计级可复现性"不够。
- 本次审核**未亲自执行任何构建**（纪律：不 make/不写 kernel/）；12:19-12:23 的构建由 Lead/scripts-fixer 执行，我只读核对产物（`sha256sum`、`stat`、`modules.order`、`utsversion.h`、源码 mtime）。位级 sha 一致**未复现**，现为"待干净树验证"，不再是纯理论（§4.1.1）。
