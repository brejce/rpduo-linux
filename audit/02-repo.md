# 02 · 仓库静态工件盘点（repo-auditor）

审计对象：`/home/brejce/Project/rpduo-linux`（只读，未做任何 rm/mv/dd/mkfs/flash）
审计时间：2026-11-26 10:49–11:10，实测总量 **79 GB**（`du` 默认块计），宿主 `/home` 400G 已用 169G。
交叉核对：`sha256sum -c`（stock 全量、3 个大镜像）、`tar -xO` 采样比对 tarball、`ssh rpduo` 只读对比。
方法限制：未做全盘 sha256；kernel 树与 tarball 只比 Makefile + 2 个被补丁文件（未 diff 全树）；未核实项均已标注。

---

## ① 工件清单表

| 路径 | 体积 | 文件数 | 作用 | 状态 |
|---|---:|---:|---|---|
| `kernel/` | 9.5G | 146,617 | v7.3 内核完整构建树（RetroidPocket 版），含 `arch/arm64/boot/Image.gz`、dtb、`.ko` | **真·可用但冗余**：无 `.git`；源码 = tarball + 2 补丁（Makefile sha 2eb7b5d5… 与 tarball 一致；`sound/soc/qcom/sc8280xp.c`、`qdsp6/q6apm-dai.c` 已改）；构建产物约 7G |
| `kernel-v7.3.tar.gz` | 258M (269,933,979 B) | 1 | 内核源码基线 `linux-retroidpocket-v7.3/`（102,385 entries） | **真·唯一可复现来源**，保留；仓库内无其 sha256 记录 |
| `rootfs/` | 3.3G | 64,180 | ALARM aarch64 根文件系统（镜像基底），342 个包 | **半成品**：包级完整（modules 1582 `.ko` ✓、tplg ✓、wpss ✓、ath12k ✓、UCM ✓、Mesa 26.3.1 ✓）；**手改配置几乎全缺**（见 P1-1），设备≠rootfs |
| `sysroot/` | 2.3G | 38,056 | 交叉编译 sysroot（aarch64-cross.ini，gcc 16.1.1） | 真·可用但混入 969M 无关 firmware + 193M boot 产物 |
| `firmware/` | 38M | 20 | qcom 固件暂存树（eliza/rpduo、gen71700_*） | **陈旧不完整**：缺 `wpss.mbn`、tplg、ath12k（均在 rootfs 内那份里），与 rootfs 内容不同步，易误导 |
| `downloads/` | **48G**（文档称 33G） | 46 | 镜像/实验产物/源码包 | 主要可回收（见③）；有效件仅 alarm 791M、mesa 源码 88M、openabl 520K、safe.img 4.3G |
| `backups/` | 16G | 964 | stock 全分区备份 + 固件副本 + app 备份 | stock **真·完整**（111 img，`sha256sum -c` 全通过 ✓ 16G）；`fw-stock.tar` 与 `fw-extract` 重复；`apps-20261125` 是 **7M 残片**（P0-1） |
| `config/` | 8K | 1 | `duo-arch.config`（190 个 CONFIG，README 称 189） | 真·有效；与 `kernel/.config`（328KB/5003 行）的合并步骤无脚本 |
| `patches/` | 24K | 4 | 2 个音频补丁 + `niri-duo.patch` + README | 真·有效；但 niri/kernel/mesa 的**构建脚本缺失** |
| `scripts/` | 96K | 19 | 构建/备份/运维脚本 | 部分有效；无 `build-kernel.sh`、`build-niri.sh`、`build-mesa.sh` |
| `tools/` | 7.7M | 306 | 交叉工具链附属（bc 等） | 冗余：bc 1.07.1(2.9M)+1.08.1(3.4M)+bc-inst+2 tarball |
| `.mesonvenv/` | 39M | 2,250 | mesa 自编用的 python venv | 不可移植：`pyvenv.cfg` 指向 `/home/brejce/.hermes/tools/python-3.14.9…`（宿主外路径） |
| `audit/` | 0 | 0 | 本轮审核输出 | — |
| 合计 | **79G** | ~254k | | 无 `.git`、无 `.gitignore` |

`downloads/` 明细：`rpduo-arch-20261123.img` 13G、`test/` 15G（3×4.3G full*.img + 8×256M esp*.img）、`rpduo-formal.img` 8.3G、`armada-20261109.img.gz` 6.6G、`rpduo-safe.img` 4.3G、`alarm-aarch64.tar.gz` 791M、`mesa-26.3.0.tar.xz` 88M、`pkgs/` 46M、`mesa-backup/` 38M、`mesa-probe/` 22M、`openabl/` 520K、日志 32K。三个大镜像 `.sha256` 自校验全部通过（文件未损坏），仅 `make-image.log` 过期（记 88c7f0f1…，现值 4ebfc39e…）。

---

## ② 问题表

### P0 · 数据风险（仓库内无法恢复真机现状）

**P0-1 `backups/apps-20261125` 是残片，仓库内无可用 app 数据备份**
证据：目录仅 7M，`apk/bin.mt.plus.apk` 一个，`data/`、`sdcard/` 为空；`MANIFEST.md` 声称 14 个 app、`sdcard/misc.tar.zst`（10 项）；`SHA256SUMS` 只有 1 行。真实备份在仓库外 `/mnt/work/RPduo-backup` = 2.1G（apk 465M/14、data 1.7G/14、sdcard 7.2M），但其 `device-info.txt` 为 0 字节（仓库副本反而有内容）。
影响：重装后 14 个 app 及其数据（Termux 1.6G、splitkey 自签输入法等）无法从仓库恢复；`restore-apps.sh` 会指向残缺目录。
建议：把 `/mnt/work/RPduo-backup` 完整归档（可只留 APK+MANIFEST+packages，data 另盘），仓库内保留校验和与位置说明。

**P0-2 镜像基底 `rootfs/etc/shadow` 含真实 root 口令哈希**
证据：root 行为 `$6$pu9baElLk810X9g6$…`（lead 00-lead.md §2 已记录），非 `!`/`*`；rootfs 是交付镜像基底。
建议：归档/公开前置 `!`；真机口令另设。

**P0-3 设备是唯一副本，仓库重建不出当前系统**（lead 00-lead.md §1 已详述）
本线补充证据：`rootfs/home` 只有 `alarm` 三个 bash 文件（12K），真机 `/home/brejce` 2.9G（`.config/{niri,dms,quickshell,mozilla,dconf,btop,pulse,systemd}`、`~/duopad`）；`rootfs/usr/local/bin` 只有 `dms`/`dms-distropkg`（各 80M），真机另有 `niri-duo`(161M)、`niri-duo-session`、`fan.sh`、`fan-autod`、`perf.sh`、`cursor-home.py`、`tty-utf8.sh`。

### P1 · 功能缺失（现在重建/重刷就缺的东西）

**P1-1 rootfs 缺一整套手改运行时配置（12 项，设备有、rootfs 无）**
逐项对照（`ssh rpduo` 只读）：

| 文件 | 真机 | rootfs | 后果 |
|---|---|---|---|
| `/etc/asound.conf` | 有 | **缺** | 手册 §4.10 扬声器三件套之一，缺则很可能无声 |
| `ly` 包 + `ly@tty1` 单元 | `ly 1.4.1-1`，运行中 | **未安装** | 无登录管理器（真机 `/usr/bin/ly` 也未定位，**未核实**） |
| `/usr/local/bin/{fan.sh,fan-autod,perf.sh,cursor-home.py,tty-utf8.sh}` | 有 | 缺（源码在 `scripts/`，无安装步骤） | 风扇/性能/tty 中文/光标归位全失效 |
| `/etc/systemd/system/{fan-auto,dsi2-on,tty-utf8}.service` | 有 | 缺 | 风扇不转、下屏不亮、tty 乱码 |
| `/etc/systemd/logind.conf.d/10-no-suspend.conf` | 有 | 缺 | 合盖即挂起（duo 上会出问题） |
| `/etc/modules-load.d/uinput.conf` | 有 | 缺 | 虚拟手柄不加载 |
| `/etc/udev/rules.d/99-duopad-uinput.rules` | 有 | 缺 | 手柄事件不通 |
| `/usr/share/kbd/consolefonts/maple-16x32.psf.gz` | 有 | 缺 | `vconsole.conf` 的 `FONT=maple-16x32` 指向不存在字体 |
| `/home/brejce` 配置 + `duopad` | 2.9G | 只有 `alarm` 骨架 | 桌面/会话配置全丢 |

**P1-2 内核/桌面构建脚本缺失**
证据：`grep -rn build-kernel --include='*.md' --include='*.sh'` → 只在手册/README 被引用，`scripts/` 无此文件；`scripts/` 19 个脚本里没有 `build-niri.sh`、`build-mesa.sh`。mesa 26.3.0 的 `src/meson.build` 补丁只在 README 里说改的是 `/tmp/mesa-26.3.0`（临时目录，未落盘为 patch）。

**P1-3 `niri-duo` 二进制无处可重建**
证据：真机 `/usr/local/bin/niri-duo` 161,277,696 B（11-26 10:21），源码在设备 `~/niri-src`（`Cargo.lock/Cargo.toml/…`，未入仓）；仓库只有 `patches/niri-duo.patch`(8480B) 与 `rootfs/usr/bin/niri`(23M，未打 duo 补丁的发行版 niri)。重建后下屏/双屏行为不存在。

**P1-4 `firmware/` 暂存树缺 3 类关键件**
证据：`firmware/` 20 文件 38M，仅 qcom eliza/rpduo + gen71700；无 `wpss.mbn`、无 `ELIZA-RetroidPocket-I2S-tplg.bin`、无 `ath12k/WCN7750`。三者都在 `rootfs/usr/lib/firmware`（wpss 8,450,328 B；tplg 21,664 B sha256 `65a3b98a…7308` = 手册/脚本 EXPECT/真机三方一致；ath12k 五件 m3 283276/board 125420/aux_ucode 53672/qdss.cfg 4702/regdb 24278）。当前 `make-gpt-image.sh` 直接打 `rootfs/`，故现有镜像不受影响，但 `firmware/` 若被当部署源会刷出无声/无 WiFi 系统。

**P1-5 三份内核二进制互不相同，无法判定哪份对应哪版**
证据：`kernel/arch/arm64/boot/Image.gz` sha256 `736ad80a…`（11-25 22:57）≠ `rootfs/boot/Image.gz` `157e54c2…`（11-25 16:22）≠ 真机 `/boot/Image.gz` `4ba67418…`；dtb 也有两份（rootfs/boot 与真机 `6e78de01…` 一致，kernel 树 `6eceb25f…` 不同）。真机 uname `7.3.0 #10 2026-11-25 22:56:49` 与 kernel 树构建时间吻合约 1 分钟（**未核实**是否同一次构建；hash 不同可能源于打包/重压缩）。

**P1-6 无版本控制**
证据：仓库与 `kernel/` 均无 `.git`、无 `.gitignore`；11-26 上午仍在改 niri/patches/手册，改动不可追溯。建议先加 `.gitignore`（`downloads/ backups/ kernel/ sysroot/ *.tar.gz *.img`）再提交文本与 overlay。

### P2 · 冗余浪费（详见③）

- `downloads/test/` 14.9G：3 个 full*.img（各 4.3G）+ 8 个 esp*.img（各 256M），11-25 的建镜像实验产物，无 meta 说明用途。
- `downloads/rpduo-arch-20261123.img` 12.5GiB：被 N 版 `rpduo-safe.img` 取代；`make-image.log` 的 sha 已过期。
- `downloads/rpduo-formal.img` 8.3G：手册 §6 明确「刷进去黑屏，未定位」。
- `downloads/armada-20261109.img.gz` 6.6G：第三方参考镜像，重建不需要。
- `backups/fw-stock.tar` 191M 与 `fw-extract/` 192M（839 文件）内容重复。
- `downloads/mesa-backup/` 38M + `mesa-probe/` 22M + `pkgs/` 46M：自编 Mesa 26.3.0 及其 pkg，已被发行版 26.3.1 取代（rootfs 里已是 26.3.1，且 `/usr/lib/libgallium-26.3.0.so` 不存在 → README §3 过期）。
- kernel 构建中间物：`.o` 4.3G/11,389（含 `vmlinux.o` 900M）、`.cmd` 615MB/19,114、`vmlinux.unstripped` 473M、`vmlinux` 470M、树内 `.ko` 1.24G/1582（与 `rootfs/usr/lib/modules/7.3.0` 重复）。源码+产物保留时，`make clean` 可回收约 **6.5G**（需重建 30–60 分钟）。
- `sysroot/usr/lib/firmware` 969M、`sysroot/boot` 193M（Image 44M + Image.gz 16.9M + initramfs 15.4M + dtbs）对交叉编译非必需，可裁 **约 1.1G**。
- `rootfs/usr/lib/firmware` 1,015M 中约 900M 是 ti/intel/mediatek 等无关固件（只影响镜像体积，不影响仓库占用）。
- `tools/` bc 双版本 + 安装树 + 2 个 tarball；`.mesonvenv/` 39M 外部路径已失效。
- `rootfs/usr/lib/modules/7.3.0/build` → 绝对路径 `/home/brejce/Project/rpduo-linux/kernel`，rootfs 不可移植（真机上为悬空链接）。
- `rootfs/usr/local/bin/dms` 与 `dms-distropkg` 字节数与 mtime 完全相同（各 83,755,168 B）→ 镜像内重复 80M（若确为同一文件应硬链/删一份）。
- 卫生：rootfs 48 个 0 字节文件（多为合法：X11 locale、`.keep`、`machine-id`、`mtab`），3 个断链（`/etc/mtab`、`/var/lock` 属正常；`/usr/share/licenses/vim-runtime/license.txt` 是真实打包缺陷）；`rootfs/usr` 的 firmware/字体均为合法包内容。

### P3 · 建议

1. 先把「配置层」入仓：建 `rootfs-overlay/`（`/etc` 相关文件 + `~/.config/{niri,dms}` + `/usr/local/bin` 自制脚本 + systemd unit/udev 规则，总量几 MB），配 `apply-overlay.sh`；再上 git，大二进制永不入库（`.gitignore` + 外部存储 + sha256 清单）。
2. 给 `kernel-v7.3.tar.gz` 记录 sha256 到 `config/`（当前唯一可复现基线却无校验和）；把 `kernel/.config` 也归档一份到 `config/`。
3. 单一真源：tplg 的 sha256 在手册/README/`build-audio-tplg.sh` 三处重复；`icon`/版本号同理。建议 `config/artifacts.sha256` 统一。
4. 清理 `firmware/` 暂存树或明确标注「仅供参考，部署以 rootfs 内为准」，避免下次按 `firmware/` 刷机。
5. 修 `venv` 可移植性与 `modules/.../build` 悬空链接（构建时 `--no-absolute-path` 或 `depmod` 前改相对）。
6. README 数字全量对账（在本线可见范围）：`.ko` 1582 ✓、CONFIG 190≠189、downloads 33G≠48G、stock「119 项」≠111 img/113 文件、Mesa 26.3.0 段落已过期、icd 要求 `/usr/lib/…aarch64.json` 但实际 `freedreno_icd.json` 用相对路径。文档漂移详见 `01-docs.md`。

---

## ③ 可回收空间估算

**A. 可安全删除/归档（不影响任何重建路径，不执行）**

| 项 | 回收 |
|---|---:|
| `downloads/test/`（3×full + 8×esp 实验镜像） | 14.9 G |
| `downloads/rpduo-arch-20261123.img`（旧镜像，被 safe.img 取代） | 12.5 G |
| `downloads/rpduo-formal.img`（已知黑屏） | 8.3 G |
| `downloads/armada-20261109.img.gz`（第三方参考，可外置归档） | 6.6 G |
| `downloads/mesa-backup/ + mesa-probe/ + pkgs/`（26.3.0 自编残留，已被 26.3.1 取代） | 0.10 G |
| `backups/fw-stock.tar`（与 `fw-extract/` 重复） | 0.19 G |
| `tools/` bc 冗余版本 + `.mesonvenv/`（外部路径失效） | 0.05 G |
| **小计** | **≈ 42.6 G** |

**B. 有条件回收（需接受重建成本/体积取舍，不执行）**

| 项 | 回收 | 代价 |
|---|---:|---|
| `kernel/` 构建中间物（`.o/.cmd/vmlinux*/树内 .ko`） | ≈ 6.5 G | `make -j` 重编 30–60 min，需 tarball+patches+config |
| `sysroot/usr/lib/firmware` + `sysroot/boot` | ≈ 1.1 G | 交叉编译不受影响（会破坏 sysroot 内「运行测试」能力） |
| `rootfs/usr/lib/firmware` 无关固件 | ≈ 0.9 G | 只减小镜像，仓库不变小 |
| **小计** | **≈ 8.5 G** | |

**合计**：立即无痛回收 **42.6 G**（79G → ≈36G，-54%）；加上 B 类可到 ≈50G（79G → ≈28G）。
保留清单（勿删）：`backups/stock/` 16G、`kernel/` 源码与产物、`kernel-v7.3.tar.gz`、`rootfs/`、`sysroot/`、`config/`、`patches/`、`scripts/`、`downloads/alarm-aarch64.tar.gz`(791M)、`downloads/mesa-26.3.0.tar.xz`(88M)、`downloads/openabl/`、`downloads/rpduo-safe.img`(4.3G，当前在用镜像)。

---

## ④ 如果现在重刷/重建，还缺什么

**A. 用 `scripts/make-gpt-image.sh` 重建镜像（脚本本身可用：GPT + `PARTLABEL=archroot` + initramfs + debugfs 修 `/home/alarm` 属主）**
1. 缺 12 项手改配置（P1-1 表：`/etc/asound.conf`、ly、5 个 `/usr/local/bin`、3 个 service、logind drop-in、uinput modules、udev 规则、tty 字体）→ 刷出来是「能开机但没声音、没风扇控制、合盖挂起、手柄不通、tty 乱码」的裸系统。
2. 缺 `niri-duo`(161M) 及其源码/构建步骤（P1-3）→ 无 duo 双屏能力。
3. 缺用户层：`/home/brejce` 2.9G 配置 + `~/.config/niri/config-duo.kdl`、`~/.config/dms/settings.json`、`duopad`；且镜像脚本只处理 `/home/alarm` 属主，`brejce` 用户不存在。
4. 内核二进制版本歧义（P1-5）：重建后 kernel 树产出的 `Image.gz`(736ad80a…) 与真机在用(4ba67418…) 不同，需先确认设备到底跑的哪份。

**B. 重建内核（`kernel/` 丢失时）**
tarball 258M + `patches/0001,0002` + `config/duo-arch.config` + `kernel/.config` 都在 → 源码层面可复现；但**没有 `build-kernel.sh`**（手册引用不存在），defconfig 合并、`CONFIG_*` 注入、dtb 打包步骤只写在 784 行手册里。

**C. 重建 Mesa（若要回到自编 26.3.0）**
缺 `meson.build` 补丁文件与构建脚本；只有产物副本 `downloads/mesa-backup/`（38M，含 `freedreno_icd.aarch64.json` 绝对路径版本）。当前 rootfs 用发行版 26.3.1，icd 的相对路径 `libvulkan_freedreno.so` 与 README §3 不符（**未核实**是否影响 Vulkan 加载，备份副本用绝对路径）。

**D. 刷机回滚 / 数据恢复**
- 回滚：`backups/stock/` 111 img + `SHA256SUMS` 全通过 ✓，`partitions.txt` 120 分区；未备份 `userdata`（有意）、`sda..sdf`、`logdump/rawdump` → 数据分区回滚需另找（真实 app 备份在 `/mnt/work/RPduo-backup` 2.1G，仓库内只有 7M 残片）。
- app 恢复：`restore-apps.sh` 指向的仓库副本缺 data；需先拷回 `/mnt/work` 那份（其 `device-info.txt` 0 字节，**未核实**内容丢失程度）。

**E. 已有、不用重做的（核对通过，可直接用）**
`rootfs` 内：modules 1582 `.ko`、`ELIZA-…-tplg.bin`(sha 65a3b98a…)、`wpss.mbn`、`ath12k/WCN7750` 五件、UCM `ELIZA-RetroidPocket-I2S.conf`、Mesa 26.3.1 全套（`msm_dri.so`→`libdril_dri.so` ✓）、`drirc.d` 26 conf、noto 字体 156M、`/etc/fonts`、hostname/localtime/fstab；`backups/stock` 全量校验通过；`rpduo-safe.img` 4.3G 可作降级基线。
