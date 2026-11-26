# 08 内核构建可复现性复核 + build-kernel.sh 评审

- 范围：从 `kernel/` 树重建 `Image.gz` + `eliza-retroidpocket-rpduo.dtb`（+ 模块）的准确配方；`scripts/build-kernel.sh` **v4（359 行 / 18,661B / 12:23:58）**已逐行审（v3 356 行/12:19:45 是上版），见 §9。
- 结论一句话：**设备内核可被「功能等价 + 同源码位级确定」地重建：`.config`（sha `93e9185e…`）与设备 `/proc/config.gz` 位级一致、纯 `LLVM=1`；同源码（上游 + 0001/0002/0003 + 原版 `mgmt.c`）连续两次 `--from-scratch`（clean 全量）编出同一个 `Image.gz` `94f7fd7f…` / 17,495,528B（`Image` `40dc45db…`，两次 `cmp` 0 差异），登记为**可审计新基线**（§4.1.1 补测、§9.5.6）。但原始设备版 `736ad80a…` 位级不可复现（22:56 那次是混合对象树产物），且换源码后的**第一次** clean 编曾漂一次（`aaaf29b7…` / 17,495,532B）——所以口径是「同源码连续两次一致 ⇒ 确定性成立；单次构建不能声称可复现」，不是「完全可复现」**；模块数不是任务书说的 1578，而是 **1580**（真编后 `modules.order` 与 staging 均已实测 1580；`find *.ko` 数出 1582 是旧 `zstd.ko`/`zstd_compress.ko` 残留造成的假象）。仓库只补了 `build-kernel.sh` 还不足以覆盖"补丁 + 两处未记录手改 + config 合并"三件事。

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

> ⚠️ 表内 `736ad80a…` / `dbd661cc…` 是 **12:19 真编前**的原始值。12:19-12:23 的树内重编已把它们覆盖为：`Image.gz` `1a6d780f0dcd3db84bffc67749417d15977b6a839c171e4c072ac1264c5f378a`（17,495,530B / mtime 12:22:36）、`Image` `306bafb39e2ed89285d89b30d9e7fa7b9ee74011be7ae13002bf152629aa8e50`（48,122,368B / 12:22:32）、`vmlinux` 重链于 12:22:31。DTB 未被重编（mtime 22:55:35 / sha `6eceb25f…` 不变）。原产物**未备份**，现在只能凭本文件记录的大小/sha 与 mtime 对照（见 §4.1.1、P0-1）。之后 Lead 又用 `--from-scratch` 做了干净全量编（12:45 完成，Image.gz `44c4e70c…` / 17,495,532B，见 §4.1.1 补充），增量与 clean 两套产物分别保存在 `build/kernel-artifacts/prev-20261126-123826/` 与 `build/kernel-artifacts/`（前者是 §4.1.1 表内 12:22 增量值），原始 `736ad80a…` 仍无副本。**2026-11-26 13:12 又得到「同源码连续两次 clean 全量」的稳定基线：`Image.gz` `94f7fd7f…` / 17,495,528B、`Image` `40dc45db…` / 48,122,368B，登记为可审计新基线（§4.1.1 补测、§9.5.6）；原始 `736ad80a…` 仍不可复现。**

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

# 1) 源码差异：应用 3 个补丁（0003 已于 2026-11-26 12:48 落地，见 §7）
cd "$SRC"
patch -p1 < /home/brejce/Project/rpduo-linux/patches/0001-ASoC-qcom-duo-speaker-s32-backend.patch
patch -p1 < /home/brejce/Project/rpduo-linux/patches/0002-ASoC-qcom-q6apm-allow-s32-playback.patch
patch -p1 < /home/brejce/Project/rpduo-linux/patches/0003-eliza-bt-mac.patch
#    mgmt.c：用 tarball 原版（现树里那处空白损坏已在 12:48 还原，不必也不应保留）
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
- `LOCALVERSION_AUTO=y` 但 `kernel/` 自身没有 `.git`：`scripts/setlocalversion` 输出空，`kernelrelease` = `7.3.0`（实测 `make -s kernelrelease` 返回 `7.3.0`）。**注意项目根 `/home/brejce/Project/rpduo-linux` 现在有 `.git`（12:48 前出现的仓库级 git），但 `kernel/scripts/setlocalversion:73` 在 `git rev-parse --show-cdup` 非空（即 srctree 不是仓库根）时提前 return，所以仍未加 `-g<hash>`。** 这条依赖"kernel/ 不单独 git 化"；建议脚本显式检查 `[ -e kernel/.git ]` 并在存在时 die（v5.1 已加，见 §9.5.5）。**若从带 `.git` 的副本构建，会在版本串后加 `-g<hash>`，破坏位级一致**。
- DTB 由树内 `scripts/dtc` 编译，无时间戳；只要源文件（含 `common.dtsi` 的 BT MAC 8 行）和 dtc 版本一致，也应位级一致。

### 4.1.1 实测结果：原始产物位级未复现；同源码确定性经补测成立（12:19-13:12）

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
- 对照实验：Lead 已用 `--from-scratch`（树内 `make clean` + 全量编，**不是** tarball 干净树）在同 4 变量下从零编了一次（12:45 完成），结果见下；tarball 干净树对照（§3）仍未做。**结论：设备内核可被"功能等价地重建"，但其原始 `Image.gz` 位级不可复现（至少不是靠对齐 4 个环境变量），根因指向 22:56 那次增量构建的对象来源不可追溯。**

**补充：12:45 `--from-scratch` 干净全量编 vs 12:22 增量编**（Lead 执行，我只读核对产物；源码同为「0001/0002 + 树内 BT MAC + 损坏版 mgmt.c」，环境同为 4 个 `KBUILD_BUILD_*`）：

| 产物 | 12:22 增量 | 12:45 clean 全量 | 判定 |
|---|---|---|---|
| `Image.gz` | `1a6d780f…`，17,495,530B | `44c4e70c661738b35e765a9c96e9d9a37ebc740c66c319c3dc8cbcbdb7a13609`，17,495,532B | ❌ 不同（干净全量编 ≠ 增量编，差 2B） |
| `Image` | `306bafb3…`，48,122,368B | `1f2f9fee239d797d5882a3b6640375de4e399f05d23b022a2d8c4fe74311a1f2`，48,122,368B | ❌ 内容不同、大小相同 |
| `System.map` | `852642e2…`，10,200,339B | `852642e2…`，10,200,339B | ✅ 相同（符号布局确定） |
| DTB | `6eceb25f…`，96,520B | `6eceb25f…`，96,520B（未重编） | ✅ 相同（确定性） |
| 版本串 / `.config` | `#10 … 22:56:49` / `93e9185e…` | 同左 | ✅ 一致 |

结论：① `clean` 全量编与增量编产物不同，**再次证明增量构建不可重复**（结果由残留对象状态决定），§3 的"别原地编、从干净树起"是硬要求；② `System.map`/DTB 在两套构建下完全一致，说明符号布局与 DTB 是确定性的，可作为低成本核对项；③ 新的 `Image.gz` `44c4e70c…` 当时只是"干净全量编基线候选"；**后续补测已确认**：还原 `mgmt.c`/落 0003 后，同一源码连续两次 clean 全量编稳定在 `94f7fd7f…`（见下"补充二"）；④ 它仍 ≠ 原始 `736ad80a…`，因为源码状态（mgmt.c 行号偏移、BT MAC 手改方式）与原始构建不同，且原始产物已无副本。

**补充二：13:04-13:12 run2/run3 —— 同源码连续两次 clean 全量，位级确定性成立（Lead 执行，我只读核对 sha）**

源码固定为 **上游 tarball + 0001/0002/0003 + 原版 `mgmt.c`**（`0f06ed1b…`，即 12:48 还原后的状态）；`.config` sha `93e9185e…` 全程未变；四次构建的版本戳/工具链/`-j` 相同。

| 产物 | 换源码后**首次** clean 全量（run2a） | 后续 clean 全量（run2/run3 稳定值） | 判定 |
|---|---|---|---|
| `Image.gz` | **`aaaf29b7…`**（Lead 报告），17,495,532B | **`94f7fd7fc4052d99629698866dabfdf6f3d2578befba528679098721d707a30e`**，17,495,528B（13:12） | ⚠️ 首编漂移；此后两次一致 |
| `Image` | `fe4eb5bf…`（Lead 报告） | `40dc45db7938bfdf29f9f8fdd97f6da7ca715e7612d8968352c9d2f16cffe1a8`，48,122,368B（13:11） | ✅ 后两次 `cmp` **0 差异** |
| `rpduo.dtb` | `6eceb25f…`，96,520B | `6eceb25f…`，96,520B | ✅ 三次全同 |
| `System.map` | `852642e2…`，10,200,339B | `852642e2…`，10,200,339B | ✅ 三次全同 |
| `modules.order` / staging | — | **1580** / 1580 `.ko` / 82M（strip 后） | ✅ |

**可审计新基线：`Image.gz` = `94f7fd7f…` / 17,495,528B、`Image` = `40dc45db…`。** `build/kernel-artifacts/` 现存的正是这套（13:12），另有 48MB 的 `Image-baseline-94f7fd7f.bin`（sha 即 `40dc45db…`，`build/` 被 gitignore，不入库）。

**必须同时记录的 caveat（不能写成"完全可复现"）**：换源码/换配置后的**第一次** clean 全量编产出 `aaaf29b7…` / 17,495,532B（`Image` `fe4eb5bf…`），第二次起才稳定到 `94f7fd7f…`。同一 log 里版本戳、工具链、`.config`、DTB、`System.map` 全部一致，**只有 Image 的数据段不同**；原因未定位。最可疑的解释是：`make clean` 不会清掉上一轮（12:45 `44c4e70c…`，用损坏版 `mgmt.c`）遗留的全部生成物/中间对象，首次全量链接仍混入了这些残留，第二次起才收敛。该 `aaaf29b7…` 产物**无副本**（仅 Lead 报告值）。→ 口径：**同一源码状态连续两次 clean 全量编位级一致 ⇒ 同源码确定性成立；单次构建不能用来声称可复现。** 原始 `736ad80a…` 仍不可复现且无副本（那次源码状态含已还原的 `mgmt.c` 空白损坏与手改 BT MAC，不可追溯）。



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

**clean 全量编（Lead 12:45）后的模块侧状态**：
- `kernel/modules.order` = **1580 行**（clean 编后重生成）；`build/kernel-staging/lib/modules/7.3.0` = **1580 个 .ko / 82M**（strip 后，mtime 12:46:47）；`--stage-rootfs` 已把 staging 同步到 `rootfs/usr/lib/modules/7.3.0`（1580，`modules.order` sha `b35eaa9f…`，与 staging 逐字节一致）。
- **旧 1582 模块树未丢失**：`build/modules-7.3.0-prev1582/`（82M、1582 个 .ko、`modules.order` sha `718d6e3f…`、`modules.builtin` sha `d371ddbf…`，`cp -a` 保留 11-13 mtime）。`build/rootfs-modules-prev-20261126-124649/` 是 12:46 同步前的 **1580** 树备份（`modules.order` 同为 `b35eaa9f…`），不是最初的 1582 旧树，两者不要混淆。
- ✅ **run2/run3 已完成（13:04-13:12，clean 全量；源码 = 上游 + 0001/0002/0003 + 原版 `mgmt.c`）**：`build/kernel-artifacts/` = `Image.gz` `94f7fd7f…` / 17,495,528B、`rpduo.dtb` `6eceb25f…` / 96,520B、`System.map` `852642e2…` / 10,200,339B、`kernelrelease` 7.3.0；staging = **1580 `.ko` / 82M**；`kernel/modules.order` = **1580 行**；`.config` sha 仍 `93e9185e…`。后两次 clean 全量的 `Image.gz` 同 sha（`Image` `40dc45db…`，`cmp` 0 差异）→ **新可审计基线 `94f7fd7f…`**，副本见 `build/kernel-artifacts/Image-baseline-94f7fd7f.bin`（gitignore）。首编漂移 caveat 见 §4.1.1 补测二与 §9.5.6。
- 构建期间（12:49-13:12）树内 `.ko` 曾是中间态（瞬时 1265 / 0），**任何时刻取树内 `.ko` 计数都不作结论**；以 `build/kernel-staging` 或最终 `modules.order` 为准。clean 之后 stale `crypto/zstd.ko`、`lib/zstd/zstd_compress.ko` 才被清掉。


---

## 6. `INSTALL_MOD_STRIP=1` 与 `depmod -b` 的必要性

- **`INSTALL_MOD_STRIP=1`**：`scripts/Makefile.modinst:76-85` 明确：定义后调用 `$(STRIP) --strip-debug $@`（`STRIP` 在 LLVM=1 下 = `llvm-strip`）。树内未 strip 的 1582 个 `.ko` 合计 **1,302,696,560B ≈ 1242MiB**；设备安装后 82MB。不 strip 会让 rootfs/镜像多出 ~1.1GB，且 debug 段对运行毫无用处。设备模块正是 `--strip-debug` 后的产物（无 `.debug_info`；`ath12k.ko` 设备 743,456B vs 树 13,524,288B 可作对照）。
- **`depmod`**：`make modules_install` 会自动跑 `scripts/depmod.sh`，它执行 `depmod -ae -F <objtree>/System.map -b $INSTALL_MOD_PATH <KERNELRELEASE>`（`scripts/depmod.sh:24-36`）。因此：
  - 必须给 `INSTALL_MOD_PATH`（`-b` 的目标根），否则 `depmod` 会按宿主 `/lib/modules` 算依赖，装进 rootfs 的模块树就没有正确的 `modules.dep`；
  - 必须存在 `System.map`，否则脚本只打印 warning 并 **跳过 depmod**（`depmod.sh:14-17`），结果是 `modules.dep` 缺失/过期，`ath12k=m` 这类模块在真机上 modprobe 解析不到依赖；
  - 如果把模块手工 `cp` 到镜像/rootfs（`make-gpt-image.sh` 现在就是 `cp -r rootfs/usr/lib/modules`），就必须自己补一次 `depmod -b <rootfs根> 7.3.0`，或者干脆用 `modules_install` 安装。
- 安装路径细节：Arch 是 merged-usr，模块在 `/usr/lib/modules`；`INSTALL_MOD_PATH=$ROOT/rootfs/usr` 才会落到 `rootfs/usr/lib/modules/7.3.0`。若给 `INSTALL_MOD_PATH=$ROOT/rootfs`，会落到 `rootfs/lib/modules/7.3.0`（在 merged-usr 上通常被 `/usr/lib` 符号链接掩盖，但镜像直接拷文件时容易出错）。

---

## 7. 与 pristine tarball 的源码差异：已全部「补丁化/还原」

全量 sha256 对比 `kernel-v7.3.tar.gz` 解压树与 `kernel/` 后，**只有 4 个文件不同**；至 2026-11-26 12:48，两处"未记录手改"都已处置完（现状见下表）：

| 文件 | 差异 | 现状（12:48 后） | 影响 |
|---|---|---|---|
| `arch/arm64/boot/dts/qcom/eliza-retroidpocket-common.dtsi` | +8 行：bluetooth 节点加注释 + `local-bd-address = [a5 a5 87 ec 06 b0];`（BT MAC） | **已落成 `patches/0003-eliza-bt-mac.patch`**（1,144B，12:48；`diff -u` 格式、含中文注释/反序说明）。实测：对现 `kernel/` `patch -p1 -R --dry-run` rc=0（已应用状态）；对 `/tmp/pristine-check` 正向 `patch -p1 --dry-run` rc=0（可应用到干净树）。树内文件仍含该改动。⚠️ 该文件当前在 git 里是 `??` 未跟踪，提交时需 `git add`。 | **必须保留**。不写则控制器上报占位地址 → `HCI_UNCONFIGURED` → mgmt 隐藏适配器 → bluetoothd 看不到设备（手册 §4.12 已证明） |
| `net/bluetooth/mgmt.c` | 455-458 行空白损坏：把 `hci_dev_test_flag(d, HCI_USER_CHANNEL))` 与 `continue;` 合成一行（中间 ` \t\t`） | **已于 12:48:26 还原为 tarball 原版**（sha `0f06ed1bf8a190af638d1d421d332b753b06f85e54a9988a9fcc35bec1051c03`，mtime 12:48:26）→ **当前树不再有这处未记录手改** | 之前只影响 `__LINE__`/调试信息（语义不变）；还原后源码回到上游状态，也意味着**行号偏移消失**——再 clean 编出的 Image 与 12:45 那版（`44c4e70c…`，带损坏版 mgmt.c）必然不同，见 §9.5.5 |
| `sound/soc/qcom/sc8280xp.c` | 补丁 0001（已应用，`-R --dry-run` rc=0） | 保留 | 保留 |
| `sound/soc/qcom/qdsp6/q6apm-dai.c` | 补丁 0002（已应用，`-R --dry-run` rc=0） | 保留 | 保留 |

**重建时的一致性处理**：
- 现在 §3 配方是 **tarball + 0001 + 0002 + 0003**，`mgmt.c` 用 tarball 原版（不拷现树文件）→ 得到的树 = "上游 + 3 个有记录的补丁"，不再有未记录手改。
- **DTB 确定性已两次实测**：只要 `common.dtsi` 内容一致，增量（12:22）与 clean 全量（12:45）都产出 `6eceb25f…` / 96,520B；0003 应用后的内容与现树一致，所以 DTB 仍应是同一 sha（待 run2/tarball 干净树复核）。
- **Image.gz 位级一致性：同源码确定性已证明，但原始 `736ad80a…` 不可追**。12:22 增量 `1a6d780f…`、12:45 clean（损坏版 `mgmt.c`）`44c4e70c…`、原始 `736ad80a…` 三者互不相同（§4.1.1）；12:48 还原 `mgmt.c` + 落 0003 后，Lead 的 run2/run3 用同一源码状态连做 clean 全量编，后两次产出同一个 `Image.gz` `94f7fd7f…` / 17,495,528B（`Image` `40dc45db…`，`cmp` 0 差异）→ **该 sha 定为可审计新基线（§4.1.1 补测二）**。**但首编曾漂一次**（`aaaf29b7…` / 17,495,532B，无副本），所以「连续两次一致」才成立确定性，单次构建不能声称可复现；原始 22:57 那次的源码状态（含损坏版 `mgmt.c`）已不可追溯。tarball 干净树 + 0001/0002/0003 的首次编对照仍值得做（可顺带定位首编漂移是否源于树内 `clean` 残留）。


---

## 8. 真机/ESP 取证边界（未验证项）

- 设备 `uname` = `7.3.0 #10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026`，与树内 `vmlinux` 内嵌串、`utsversion.h` 完全一致；设备 `/proc/config.gz` 与 `kernel/.config` 位级一致 → **运行中的内核就是本树这版 .config/源码构建的**。
- 但 **ESP 当前内容无法只读取证**：ESP `/dev/loop0p1` 是 root:disk 660，普通用户不可读，未 mount（审核纪律）。三份 Image.gz 大小不同：树 17,495,650B（22:57，对应启动中的 #10）、设备 `/boot` 陈旧副本 17,344,460B（21:29）、safe.img 的 ESP 副本 17,344,435B（18:04，`/rpduo.dtb` 96,483B 也是旧 DTB）。**若 safe.img 的 ESP 就是当前 ESP，则与运行内核矛盾**——更可能 safe.img 是旧备份镜像，不能当作"当前 ESP"证据。这条保持"未验证"。
- 另注意设备 `/boot`（rootfs 内的普通目录）不是 ESP 挂载点，其内容明显陈旧，**不能当启动来源**；手册/后来者若据此比对会被误导。

---

## 9. build-kernel.sh 逐行评审

评审对象：`scripts/build-kernel.sh` **v4，359 行 / 18,661B，mtime 2026-11-26 12:23:58**（v1 14997B/314 行、v2 15686B/321 行、v3 18,473B/356 行先后被覆盖；`bash -n` 通过）；**v5 复核见 §9.5（534 行 / 28,606B / 12:33:53），v5.1 复核见 §9.5.5（589 行 / 32,519B / 12:48:37），run2/run3 位级实测见 §9.5.6**。本版最大变化：**放弃 `O=` 出树构建，改为树内（in-tree）构建**——这是在当前脏树上的唯一可行方式（P0-1 证据成立）。v4 相比 v3 已修：`EXPECT_KO` 改 1580（:47-48）、`scripts/esp-update.sh` 已落地（12,376B/12:21，配 `esp-mount.sh`）、`.gitignore` 加 `/build/`、`find -maxdepth` 已改对。**仍未修**：P0-1（旧产物无备份、无 `--from-scratch`）、P1-1（TIMESTAMP/USER/HOST 仍不固定，且 :33 注释仍称"历史值没有文字记录"）。评审期间（12:19-12:23）有真实构建进程在 `kernel/` 内执行，命令为 `KBUILD_BUILD_VERSION=10 KBUILD_BUILD_TIMESTAMP="Wed Nov 25 22:56:49 CST 2026" KBUILD_BUILD_USER=brejce KBUILD_BUILD_HOST=brejce-linux-game make ARCH=arm64 LLVM=1 -j16 Image.gz dtbs modules`；本次评审只读观察、未参与，其结果已回填 §4.1.1/§9.4。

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

### 9.5 v5 复核（2026-11-26 12:33:53 落地；v5.1 见 §9.5.5）

评审对象：`scripts/build-kernel.sh` **v5，534 行 / 28,606B / mtime 2026-11-26 12:33:53**，`bash -n` 通过。复核方式：静态逐段读 + 只读核对 `build/`、`rootfs/`、`kernel/` 现状 + 实跑 `--dry-run --no-device`；**未执行任何构建/部署动作**。结论：**§9.1 的六项必须改已全部落实，v5 可作为日常操作入口；但"审计级可复现性"仍未达成**（`--from-scratch` 未实测、script 未内置 tarball 干净树方案、原始 `736ad80a…` 已确认不可回退；但 pristine tarball 仍在，见 §9.5.2）。

#### 9.5.1 声称 vs 实测

| 项 | v5 声称 | 实测证据 | 结论 |
|---|---|---|---|
| P0-1 旧产物备份 | 构建前备份 Image/Image.gz/DTB 到 `build/kernel-artifacts/prev-<ts>/` + `SHA256SUMS.prev`；失败即 die | `prev-20261126-123314/`、`prev-20261126-123444/` 均在，`SHA256SUMS.prev` 记录 Image `306bafb3…`、Image.gz `1a6d780f…`、DTB `6eceb25f…`；备份发生在第 7 节 make 之前（:414-445 → :447+）；`--no-backup` 可跳过 | ✅ 落实（备份目录每次构建新增约 64MB，无清理策略，见 9.5.3） |
| P0-1 `--from-scratch` | `make -C kernel ARCH=arm64 LLVM=1 clean`（不 mrproper、`.config` 保留），位于备份之后 | :449-453；备份在 :414-445 → clean 不会毁掉 prev；`clean` 会删除 stale `.ko`（使 `find kernel -name '*.ko'` 从 1582 回到 1580） | ⚠️ 代码路径存在但**未实测**（10-20 分钟，会删 Lead 刚编的产物）；且按 task-16 口径改成了 clean 树内全量，tarball 干净树 O= 方案**未内置到脚本**（§3 配方可手工执行——`kernel-v7.3.tar.gz` 仍在，见 §9.5.2 末条） |
| P1-1 四版本戳 | 默认 VERSION=10 / TIMESTAMP=…22:56:49 / USER=brejce / HOST=brejce-linux-game，**总是**经 `BUILD_ENV` 显式传入；注释指向 utsversion.h/compile.h | :46-48、:244-280（只读交叉核对：两条 ✅ 与 utsversion.h/compile.h 一致）、:459-465（`BUILD_ENV=(env …)` 传给 make 与 modules_install） | ✅ 落实；与设备 `#10 … 22:56:49` 一致 |
| P1-2 模块数 | `EXPECT_KO=1580`、`KO_TOL=0`（env 可覆盖） | :46-47；本次真跑 staging = **1580 个 .ko / 82M**，`modules.order` 1580 行；脚本用 staging `find` 计数（:526），避开树内残留 1582 陷阱 | ✅ 落实 |
| P1-3 esp-update.sh | 引用 `scripts/esp-update.sh` | 文件存在（12,376B/12:21），`esp-mount.sh` 也在 | ✅ 之前已修 |
| S-1 depmod 检查 | 工具检查含 depmod | :171-175 循环含 `depmod`，缺包提示 `kmod` | ✅ 落实 |
| S-2 apply-patches 预检/回滚 | 正向 dry-run → 从 `+++` 行备份 → 应用 → 失败 `cp -a` 回滚 | :300-340；目标路径解析 `b/` 前缀/tab 时间戳、`[ -f ]` 校验；实际补丁目标 sc8280xp.c、q6apm-dai.c 均存在 | ✅ 静态核实；回滚分支未触发（补丁已应用，正常情况） |
| S-3 模块进 rootfs | `--stage-rootfs`：`rm -rf rootfs/usr/lib/modules/$KREL` → `cp -a staging/...` → `depmod -b rootfs`；无开关打印提示 | `rootfs/lib -> usr/lib` 是符号链接（merged-usr），`depmod -b rootfs` 能找到 `rootfs/lib/modules`，路径正确 | ✅ 代码落实；**且实际已被执行**（见 9.5.2） |
| 产物路径修正 | 只认 `kernel/arch/arm64/boot/Image.gz` + `dts/qcom/eliza-retroidpocket-rpduo.dtb`；大小核对、缺文件 die | :489-534；`EXPECT_IMG_BYTES=17495530`、`EXPECT_DTB_BYTES=96520` 与实际一致；artifacts = Image.gz `1a6d780f…` / rpduo.dtb `6eceb25f…` / System.map `852642e2…` / kernelrelease `7.3.0` + SHA256SUMS | ✅ 落实（Image.gz 大小常量是"当前增量产物值"，clean 全量编可能变化，仅 warn，见 9.5.3 M-3） |
| dry-run 无写盘 | 计划后 exit，早于 mkdir/备份 | 实跑 `./scripts/build-kernel.sh --dry-run --no-device` → **exit 0**；`build/` 条目数前后不变（3）；git status 只有本审计文件；`DRY` exit 在 :408-411，早于 :414 `mkdir -p build` | ✅ 无写盘副作用 |
| **位级可复现性（12:48 后补测，v5.1 之后）** | （v5.1 脚本自身不产生此数据；Lead 用同配方人工执行） | 源码固定为 tarball 上游 + 0001/0002/0003 + 原版 `mgmt.c`，`.config` 未变：换源码后首编 `aaaf29b7…` / 17,495,532B → 随后两次 clean 全量 **`94f7fd7f…` / 17,495,528B**（`Image` `40dc45db…`，两次 `cmp` 0 差异）；DTB `6eceb25f…`、`System.map` `852642e2…` 三次全同；modules 1580/82M | ⚠️ **同源码连续两次 clean 全量 → 位级确定成立，`94f7fd7f…` 登记为可审计新基线**；但首编漂移一次（原因未定位，见 §4.1.1 补测二、§9.5.6），**不能写「完全可复现」** |

#### 9.5.2 新发现（需要记录/处置）

- **`--stage-rootfs` 由 Lead 于 12:34 亲自执行，旧模块树已备份、可回滚（本条先前写「不可回滚」有误）。** 现状 `rootfs/usr/lib/modules/7.3.0` = **1580 个 .ko / 82M**，`modules.order` sha = `b35eaa9f…`、`modules.builtin` sha = `39f46b9f…`，与 `build/kernel-staging/lib/modules/7.3.0` **逐字节相同**，两处 `modules.order` 的 mtime 同为 `12:34:50.343446613`（`cp -a` 保留 mtime 的特征）→ 12:34:50 确实做过一次 `staging → rootfs/usr/lib/modules` 同步。旧树备份在 **`build/modules-7.3.0-prev1582/`**：82M、**1582 个 .ko**、`modules.order` sha `718d6e3f…`（= 设备旧模块树的值）、`modules.builtin` sha `d371ddbf…`，mtime 11-13 10:27（`cp -a` 保留）。`build/` 被 `.gitignore` 有意忽略（可重建），所以旧树不进 git 但**并未丢失**；恢复：`rm -rf rootfs/usr/lib/modules/7.3.0 && cp -a build/modules-7.3.0-prev1582 rootfs/usr/lib/modules/7.3.0`。仓库 rootfs 现状 =「Image `1a6d780f…` + 模块 1580」自洽；设备现状仍是 11-25 那套（旧 Image + 1582 模块），Lead 将把「只换 ESP → Image 新/模块旧（vermagic 不符）」写入手册 §10.1 与 esp-update 提示。
- **`--from-scratch` 已由 Lead 于 12:45 实测完成**（结果见 §9.5.5：`Image.gz` `44c4e70c…` / 17,495,532B，`System.map`/DTB 与增量版一致，modules 1580/82M、staging/rootfs 已同步）。它证明 clean 全量编可行，且与 12:22 增量编产物不同（clean ≠ 增量）；但仍**不能**复现原始 `736ad80a…`——源码状态不同（run1 用的仍是损坏版 `mgmt.c`），且原始产物无副本。clean 全量的意义是"得到新的、自洽的、可重复的基线"，不是"追上 22:57 那个 Image.gz"。⚠️ 12:48 还原 `mgmt.c` + 落 `patches/0003` 后源码又变，**run1 不能与 run2 比 sha**，确定性验证要 run2 vs run3（§9.5.5）。

- **原始产物的"可对照副本"只剩 prev 备份**（`Image` `306bafb3…`、Image.gz `1a6d780f…`、DTB `6eceb25f…`）；原 22:57 的 `736ad80a…` 在仓库内已无副本（§4.1.1），只能作为审计记录存在。v5 备份机制以后不会再把这种事弄丢（除非 `--no-backup`）。
- 现状确认：`kernel/arch/arm64/boot/Image.gz` = `1a6d780f…` 17,495,530B（12:22:36，未再变）；树内 `find kernel -name '*.ko'` 仍 **1582**（stale `crypto/zstd.ko`、`lib/zstd/zstd_compress.ko` 未被增量编清理；只有 `--from-scratch` 会清）；`.config` sha 仍 `93e9185e…`；`kernel/.version` = 10；mgmt.c/common.dtsi mtime 未变（构建没有改源码）。

- **pristine tarball 并未丢失：`kernel-v7.3.tar.gz` 仍在项目根**（269,933,979B，2026-11-13 08:57，`gzip -t` OK，顶层 `linux-retroidpocket-v7.3/`）。实测可只读取出上游原件：`tar -xzf kernel-v7.3.tar.gz -C /tmp --wildcards '*/net/bluetooth/mgmt.c' '*/arch/arm64/boot/dts/qcom/eliza-retroidpocket-common.dtsi'`。与树内对比：`mgmt.c` 仅 455-458 一处空白损坏（pristine 2 行 → 树内 1 行，`hci_dev_test_flag(d, HCI_USER_CHANNEL))` 与 `continue;` 被并成一行，中间 ` \t\t`；sha pristine `0f06ed1b…` vs 树内 `3e8fb6cb…`），`common.dtsi` 仅 +8 行 BT MAC（pristine `c9ed8e96…` vs 树内 `29d6914a…`）。→ **patches/0003（BT MAC）与还原 `mgmt.c` 都可直接由 tarball 生成**（`diff -u` 即可），不需凭记忆硬造；tarball 干净树构建也可执行。Lead 当前选择先不落补丁（写手册警告），技术上无障碍，待 Lead 决定。

#### 9.5.3 建议改（v5 残留 P2/P3）

| # | 位置 | 建议 |
|---|---|---|
| M-1 | :281（第 2 节结尾） | 文案错误：stale `.ko` 写"会被 `--build` 覆盖"——增量 `--build` **不会**删它们（实测两次真跑后仍 1582），只有 `--from-scratch` 的 `clean` 才会。改为"增量编不清理，`find` 计数不可信；`--from-scratch` 才归零"。 |
| M-2 | :236-239 | `LOCALVERSION_AUTO` 检查的结论对（kernelrelease 仍 7.3.0），但理由写"kernel/ 无独立 .git"不够准确：项目根**现在有 .git**，`kernel/scripts/setlocalversion:73` 对 `git rev-parse --show-cdup` 非空提前 return 才是原因。建议注明依据，并加防御：`[ -e kernel/.git ]` 时 warn/die（否则 kernel/ 一旦被单独 git 化，模块路径变 `7.3.0-g<hash>`）。 |
| M-3 | :487,:513 | `EXPECT_IMG_BYTES=17495530` 是当前"树内增量产物"的实测值，不是可复现目标；`--from-scratch` 全量编后若大小不同只会 warn。建议改注释为"参考值，随工具链/版本戳变化；不作为验收"，或加 `--from-scratch` 时跳过该硬值比较。 |
| M-4 | :414-445 | 备份只含 Image/Image.gz/DTB，**不含 `System.map`**（from-scratch 会覆盖它；旧 System.map 是 §5/§3 引用的证据）与 `.config.old`；且 prev 目录每次构建新增约 64MB、无清理。建议备份 System.map（几 MB）+ 保留最近 N 份（如 5 份）或 `--keep-prev`。 |
| M-5 | :473-487 | `--stage-rootfs` 的 `rm -rf rootfs/usr/lib/modules/$KREL` 是破坏性且**无备份**；本次已实际覆盖旧 1582 树。建议先 `mv` 到 `build/rootfs-modules-prev-$TS` 或 `tar` 备份，失败/回滚可用；同时打印"旧树仅设备/safe.img 可恢复"。 |
| M-6 | :293-296 | 正常状态（补丁已应用）时 `--apply-patches` 会在正向预检处 die，提示"上下文已变？"有误导；建议先判 `PATCH_MISSING=0` 时打印"补丁已应用，忽略 --apply-patches"并跳过。 |
| M-7 | :244-280 | 版本戳交叉核对只用 `case *"$KBUILD_BUILD_TIMESTAMP"*` 子串匹配，若用户把 TIMESTAMP 改成日期前缀相同但值不同可能误通过；建议整串相等比较（`UTS_LINE` 里 `#N <TIMESTAMP>` 结构固定，可精确拼出期望串）。 |
| M-8 | 全脚本 | 安全阀：`--build` 前若 `kernel/` 内 `Image.gz` 已被 12:22 覆盖（现 1a6d780f），脚本不会提示"当前树产物已非原始 736ad80a"；建议在计划/结果里打印"原始 Image.gz 记录 `736ad80a…`（不可复现），本树当前产物 `1a6d780f…`"，避免后来者把 1a6d780f 当原始值引用（README/手册尚未更新）。 |

#### 9.5.4 结论

- v5 的 6 项必须改（P0-1 备份/from-scratch、P1-1 版本戳、P1-2 模块数、P1-3 esp-update、S-1 depmod、S-2 补丁预检、S-3 模块进 rootfs）**全部落实**；dry-run 无写盘副作用经实跑确认；产物路径/大小/模块计数口径正确。**v5 可作日常重建与部署入口。**
- 审计级可复现性**已补测闭环到「同源码连续两次 clean 全量位级一致」**：稳定基线 `Image.gz` `94f7fd7f…` / 17,495,528B、`Image` `40dc45db…`（两次 `cmp` 0 差异），`rpduo.dtb` `6eceb25f…` 与 `System.map` `852642e2…` 三次全同、modules 1580/82M，`Image` 基线副本在 `build/kernel-artifacts/Image-baseline-94f7fd7f.bin`（§4.1.1 补测二、§9.5.6）。**但不能写成「完全可复现」**：① 换源码/换配置后的第一次 clean 编曾漂一次（`aaaf29b7…` / 17,495,532B，`Image` `fe4eb5bf…`），第二次起才收敛，原因未定位；② 原始 `736ad80a…` 仍不可复现且无副本（22:56 那次源码状态已不可追溯，且是混合对象树产物）；③ run1 `44c4e70c…`（损坏版 `mgmt.c`）与 run2a `aaaf29b7…` 都不在确定性序列内。rootfs 模块树已被实际覆盖但**有备份**（`build/modules-7.3.0-prev1582/`，82M/1582）；`mgmt.c` 已还原、BT MAC 已落成 `patches/0003`（pristine tarball 仍在，§9.5.2）。
- 剩余建议顺序（13:12 后更新）：① 后续构建/文档引用新基线 `94f7fd7f…`（`Image` `40dc45db…`），不要再把 `1a6d780f…`/`44c4e70c…` 当"当前产物"；② **定位首编漂移**：从 tarball 干净树（不用树内 `clean`）做第一次全量编，若直接得到 `94f7fd7f…` 则说明漂移来自树内 `clean` 未清干净的残留（可修脚本 `--from-scratch` 为 `mrproper` 或 tarball 重建）；③ 用 tarball 干净树 + 0001/0002/0003 复核"同配方两次同 sha"（§3）；④ ESP 当前内容仍无法只读取证（§8）；⑤ 部署纪律写进手册重刷流程：**ESP 的 Image.gz/DTB 必须与 rootfs 的模块树成套**（只换 ESP 会 vermagic 不符）；⑥ `patches/0003` 目前是 `??` 未跟踪，提交时 `git add`。

#### 9.5.5 v5.1 复核（2026-11-26 12:48:37，589 行 / 32,519B，sha256 `6c89e0c6782f2931d12817fabfcdcf10c2dd7944df006332d1cc910c26015672`）

评审对象：`scripts/build-kernel.sh` v5.1（12:43:24 的 32,377B 版在 12:48:37 又被微调为 **32,519B/589 行**；以下按现文件行号）。`bash -n` 通过；我实跑 `--dry-run --no-device`（含 `--from-scratch`/`--apply-patches`）**exit 0**、`--keep-prev 0` 与 `--keep-prev abc` **exit 1**；**未执行任何构建/部署动作**。

**9.5.5.1 M-1..M-8 逐条核实**

| # | 位置 | v5.1 实现 | 复核结论 |
|---|---|---|---|
| M-1 | :15-22、:299 | header 明说「增量 `--build` 不清理旧 `.ko`（实测两次仍 1582），只有 `--from-scratch` 的 `clean` 才归零；别用 `find` 计数」 | ✅ 文案已改；dry-run 输出与 header 一致 |
| M-2 | :34、:239-247 | 依据改为 `kernel/scripts/setlocalversion:73`（`git rev-parse --show-cdup` 非空提前 return）；`kernel/.git` 存在即 `die`（模块路径会变 `7.3.0-g<hash>`） | ✅ 实测 dry-run 打印「CONFIG_LOCALVERSION_AUTO=y 且 kernel/ 无 .git → 版本保持纯 7.3.0（依据 setlocalversion:73）」 |
| M-3 | :70、:553-560 | `EXPECT_IMG_BYTES` 注释改「参考值：当前树内增量产物，不是可复现目标」；`FROM_SCRATCH=1` 时只打印大小不 warn | ✅ 代码路径确认 |
| M-4 | :24、:74、:109、:166、:176-177、:405-429、:445-449、:459-464 | 备份加 `System.map` 与 `.config.old`；`--keep-prev N` 默认 5、非负整数校验；按 `ls -1dt prev-* | tail -n +$((KEEP_PREV+1))` 清理；计划/结果/帮助文案同步 | ✅ 静态与 dry-run 文案确认；`--keep-prev 0/abc` 实测 exit 1；**真实 prune 未发生**（现有 3 份 prev < 5，清理分支未被触发，仅沙箱单测过） |
| M-5 | :505-533 | `--stage-rootfs` 先把旧模块树 `mv` 到 `build/rootfs-modules-prev-<ts>/`，`cp -a`/`depmod` 失败则 `mv` 回滚 + `die`；成功后只保留最近 2 份 | ✅ 代码（12:46:49 真跑产生 `build/rootfs-modules-prev-20261126-124649`，1580 树/`modules.order` `b35eaa9f…`）；**最初 1582 旧树仍在 `build/modules-7.3.0-prev1582`**（`718d6e3f…`），两套备份都在，可回滚 |
| M-6 | :318-320 | 三补丁全已应用且给 `--apply-patches` 时打印「三个补丁均已应用，--apply-patches 无需动作（已忽略）」 | ✅ dry-run 实测出现该提示 |
| M-7 | :271-280 | 版本戳精确比较：`case "$UTS_LINE" in "#$KBUILD_BUILD_VERSION "*)` + `*" $KBUILD_BUILD_TIMESTAMP")` 两条同时满足才 ✅ | ✅ dry-run 打印「版本戳与 utsversion.h 记录逐字一致：#10 … Wed Nov 25 22:56:49 CST 2026」 |
| M-8 | :72、:428、:575 | `ORIG_IMG_REF="736ad80a… / 17,495,650B / 11-25 22:57"`，计划段与结果段都打印「原件不可复现，别把当前值当原始值」 | ✅ 文案确认 |
| 新 | :308 | `PATCH_LIST` 已含 `patches/0003-*.patch`（glob 0001/0002/0003） | ✅ dry-run「3. 内核补丁状态」三个补丁全 ✅（0001/0002/0003），脚本能自动吸收新增 0003 |

**9.5.5.2 关键现状（脚本之外，12:45-12:49）**

- **from-scratch run1 已完成**（Lead，12:45）：`Image.gz` `44c4e70c…` / 17,495,532B；`Image` `1f2f9fee…` / 48,122,368B；`System.map` `852642e2…` / 10,200,339B（与增量版一致）；DTB `6eceb25f…` / 96,520B（未变）；`build/kernel-staging` 1580 .ko / 82M（12:46:47），已同步到 `rootfs/usr/lib/modules/7.3.0`（1580，`modules.order` `b35eaa9f…`）。artifacts 装的是 run1 这套。
- **12:48 两个源码动作**：`mgmt.c` 还原为 pristine（`0f06ed1b…`，12:48:26）；`patches/0003-eliza-bt-mac.patch` 落地（1,144B，12:48；对树反向 dry-run rc=0、对 pristine 正向 dry-run rc=0）。→ **run1 源码 ≠ run2 源码**（run1 用损坏版 mgmt.c、无 0003 文件但树内已有 BT MAC 内容），**所以「run1 与 run2 同 sha」的验证设计不成立**；确定性应由 **run2 vs run3（同源码）** 判定，并把 run2 定为新基线。
- 12:49 起 Lead run2（clean 全量）进行中：树内 `.ko`=0、`kernel/modules.order` 缺失是 clean/编译中间态（12:48:5x 还出现过 1265 的瞬时值），**构建期间不要引用树内计数**。

**9.5.5.3 结论**

- v5.1 把 §9.5.3 的 **M-1..M-8 全部落实**（代码/文案/实测均核实），并自动纳入 0003；**脚本层面已无"必须改"项**，可作日常重建/部署入口。
- 审计级可复现性**已补测闭环到「同源码连续两次 clean 全量位级一致」**：源码恢复后的稳定序列为 `Image.gz` `94f7fd7f…` / 17,495,528B、`Image` `40dc45db…`（两次 `cmp` 0 差异），DTB/`System.map` 三次全同，modules 1580/82M；`94f7fd7f…` **登记为可审计新基线**（§4.1.1 补测二、§9.5.6）。**但首编曾漂一次**（`aaaf29b7…` / 17,495,532B），单次构建不能声称可复现，也不能写成"完全可复现"。剩余缺口：① 首编漂移原因未定位（建议 tarball 干净树首次编对照）；② §3 tarball 干净树 + 0001/0002/0003 的最终两次同 sha 复核（原始 `736ad80a…` 已不可复现，目标改为"同一配方两次同 sha"）；③ ESP 当前内容仍无法只读取证（§8）；④ 部署提示需强调「ESP Image/DTB 与 rootfs 模块成套」，并给设备重刷前的备份/回滚命令。详见 §9.5.6。

### 9.5.6 run2/run3 同源码两次 clean 全量实测（13:04-13:12，可审计新基线）

Lead 在源码固定为「上游 tarball + 0001/0002/0003 + 原版 `mgmt.c`（`0f06ed1b…`）」、`.config` sha `93e9185e…` 未变的条件下，用同一配方（`--from-scratch` → `make ARCH=arm64 LLVM=1 Image.gz dtbs modules` + `modules_install INSTALL_MOD_STRIP=1`，4 个 `KBUILD_BUILD_*` 固定）连续做 clean 全量编；我逐项核对产物 sha：

| 产物 | 换源码后首编（run2a） | 稳定值（后两次 clean 全量） | 判定 |
|---|---|---|---|
| `Image.gz` | `aaaf29b7…`，17,495,532B（仅 Lead 报告，**无副本**） | `94f7fd7fc4052d99629698866dabfdf6f3d2578befba528679098721d707a30e`，17,495,528B | ⚠️ 首编漂移，此后一致 |
| `Image` | `fe4eb5bf…`（仅 Lead 报告） | `40dc45db7938bfdf29f9f8fdd97f6da7ca715e7612d8968352c9d2f16cffe1a8`，48,122,368B | ✅ 后两次 `cmp` 0 差异 |
| `rpduo.dtb` | `6eceb25f…`，96,520B | `6eceb25f…`，96,520B | ✅ 三次全同 |
| `System.map` | `852642e2…`，10,200,339B | `852642e2…`，10,200,339B | ✅ 三次全同 |
| 模块 | — | `modules.order` 1580；staging 1580 `.ko` / 82M；`kernelrelease` 7.3.0 | ✅ |
| `.config` | `93e9185e…` | `93e9185e…`（全程未变） | ✅ |

- **可审计新基线：`Image.gz` `94f7fd7f…` / 17,495,528B、`Image` `40dc45db…`。** 现 `build/kernel-artifacts/`（13:12）即这套；`build/kernel-artifacts/Image-baseline-94f7fd7f.bin` 是 48MB 的 `Image` 副本（sha `40dc45db…`，`build/` gitignore，不入库）。后续文档/README 不要再把 `1a6d780f…`（12:22 增量）或 `44c4e70c…`（12:45 run1）当作"当前产物"。
- **caveat（必须保留，不能省略成"完全可复现"）**：换源码后的第一次 clean 全量编是 `aaaf29b7…` / 17,495,532B，第二次起才稳定 `94f7fd7f…`；同一 log 里版本戳/工具链/`.config`/DTB/`System.map` 全同，只有 `Image` 数据段不同，**原因未定位**。最可疑解释是树内 `make clean` 未清除上一轮（12:45 run1，损坏版 `mgmt.c`）遗留的生成物/中间对象，首次链接混入残留；第二次起收敛。因此口径只能是：**同一源码连续两次 clean 全量一致 ⇒ 确定性成立；单次构建不能声称可复现。**
- 复核方式（可重复）：`sha256sum build/kernel-artifacts/{Image.gz,rpduo.dtb,System.map}`、`sha256sum kernel/arch/arm64/boot/{Image.gz,Image}`、`wc -l kernel/modules.order`、`find build/kernel-staging -name '*.ko' | wc -l`；`Image-baseline-94f7fd7f.bin` 用于事后 `cmp`（应为 0 差异）。
- 仍未闭环：① `aaaf29b7…` 首编漂移的根因（建议 tarball 干净树首次编对照：若首次即 `94f7fd7f…`，则确认漂移来自树内 `clean` 残留）；② tarball 干净树 + 0001/0002/0003 的两次同 sha 复核；③ ESP 当前内容的只读取证边界（§8）；④ 部署纪律「ESP Image/DTB 与 rootfs 模块成套」。


---

## 补记（Lead，2026-11-26 15:39）：原始产物已找回，§4.1.1 的 `dbd661cc…` 有实物副本

`scripts/device-esp-verify.sh` 在真机上只读挂载 ESP 后发现：**启动用的 `/Image.gz` 就是本报告反复引用的 11-25 原件**：

- `Image.gz` = 17,495,650 B，sha256 `736ad80a6f9e3b2d5ae6b2882ae47d085af1486ab7a59993785d5634e06bf352`（§4.1.1 表内"原件"值）
- `gzip -dc` 后 `Image` = 48,122,368 B，sha256 `dbd661cce75c93589c25452614cf977ebdfef05dc5f8b5106b1d106dee7fa3ae`
  → **与 §4.1.1/§2 记录的 12:19 真编前 `Image` `dbd661cc…` 完全一致**，两条独立记录互相印证。
- 已归档到 `backups/kernel-esp-20261126/`（含 `rpduo.dtb` `6eceb25f…`、`initramfs-linux.img` `6212d8b3…`，`SHA256SUMS` 3/3 通过；
  该目录是本地资产、被 `.gitignore` 排除）。

对本报告结论的影响（其余不变）：
1. §4.1.1 / §7 / §9.5.6 / §9.5.7 里「原始 `736ad80a…` 不可复现且**无副本**」的"无副本"部分**作废**：现在有实物副本，
   随时可 `cmp -l` 对照。**"不可复现"（重建不出同 sha）仍成立**。
2. 实测原件 `Image` 与重建基线 `40dc45db…` 只差 **19,684 字节（0.04%）**，与「混合对象树链接」判断一致；
   这让"定位首编漂移根因"多了一条可执行路径：用这份原件对照 `System.map`/`.rodata` 反推 11-13 残留对象，
   或直接以「与原件 0.04% 内差异」作为通过判据（注意：不能替代 sha 断言）。
3. 建议把「从 ESP 提取 `Image.gz` 并核对 `736ad80a`」写进 `build-kernel.sh --help` 的 `ORIG_IMG_REF` 说明里（现只写"原件无副本"）。

§8 的「ESP 只读取证边界」也就此关闭：ESP 内容、arch.conf、`/boot` 陈旧副本均已取证（见 `审核报告.md` §9.4）。
