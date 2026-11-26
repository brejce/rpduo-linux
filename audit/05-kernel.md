# 05 内核与补丁审核

- 审核对象：`kernel/`（9.5G，无 `.git`）、`config/duo-arch.config`、`patches/`（0001/0002/niri-duo.patch）、`kernel-v7.3.tar.gz`（258M）
- 真机：`ssh rpduo`（192.168.110.250，只读，未 mount 任何东西）
- 方法：配置逐项比对、源码全量 sha256 对比原始 tarball、`patch --dry-run` 判向、产物 mtime/大小/符号计数、真机 `/proc/config.gz` 与 `/usr/lib/modules` 对比、`dtc` 反编译 DTB
- 总体结论：**设备上跑的内核 Image 可以由这棵树重建（配置与源码都能复原，但不是位级一致）；已安装的模块树不能按现状复现**——树内 1582 个 `.ko` 是 11-13 旧配置的未 strip 产物，与最终 Image 的 `.config` 不同源。

---

## ① 核对表

| 项 | 声称（README/手册） | 实测 | 结论 |
|---|---|---|---|
| `kernel/.config` 存在且完整 | — | 328197B / 12190 行 / 5003 个 CONFIG，mtime 2026-11-25 22:08:03，sha256 `93e9185e…347ad8e` | ✅ |
| 设备内核配置 == 树 `.config` | — | 设备 `zcat /proc/config.gz` 与 `kernel/.config` **diff 0 行**，sha256 相同（均 `93e9185e…`） | ✅ 决定性证据：运行中的 Image 就是本树这版配置构建的 |
| `.config.old` 差异 | — | `.config.old` 327511B/12166 行 22:08:00；差 35 行，为 `olddefconfig` 归一化：新增 `ZSMALLOC=y`、`ZRAM_BACKEND_FORCE_LZO/LZO=y`、`ZRAM_DEF_COMP_LZORLE`，`ZSTD_COMPRESS m→y` | ✅ 最近一次构建前只重跑过 olddefconfig |
| `config/duo-arch.config` 条数 | 189 个 CONFIG（README、设备到货清单） | **190** 行 CONFIG，无重复 | ⚠️ 差 1 |
| duo-arch.config 与 `.config` 关系 | 由 `scripts/build-kernel.sh` 合并（文件头注释） | 184 完全一致；2 值不同（`PINCTRL_SM8550_LPASS_LPI` 要求 y 实际 m、`DM_CRYPT` 要求 y 实际 m）；4 缺失（`MODULE_COMPRESS_ZSTD=y`、`FW_LOADER_COMPRESS_ZSTD=y` 因父开关未开，见下） | ❌ 既非 subset 也非快照，是"合并用补充清单"，且实际合并丢了 2 项、降级 2 项 |
| merge 脚本 `scripts/build-kernel.sh` | 存在 | **全仓库不存在**（仅 README/patches/README 文字提及） | ❌ 配置合并不可复现 |
| 配置基线 | — | `arch/arm64/configs/defconfig` 1915 行，与 `.config` 1846 一致 / 65 值不同 / 4 缺失 → `.config ≈ defconfig + duo + olddefconfig` | ✅ 但顺序/脚本无记录 |
| `QCOM_OCMEM=y` | =m 会静默把 `DRM_MSM` 降级 | `.config` 与设备均 `=y`；`drivers/gpu/drm/msm/Kconfig:11` 确为 `depends on QCOM_OCMEM \|\| QCOM_OCMEM=n` | ✅ 坑真实，当前值正确 |
| `ATH12K=m` | =y 会 `undefined symbol: qcom_register_ssr_notifier` | 设备与 `.config` 均 `=m`；符号 `EXPORT_SYMBOL_GPL` 在 `drivers/remoteproc/qcom_common.c:432`，`System.map` 命中 0，而 `QCOM_RPROC_COMMON=m` | ✅ 坑自洽，当前值正确 |
| `DRM_MSM=y` / `QCOM_RPROC_COMMON=m` | — | 均与声称一致 | ✅ |
| 驱动/面板配置项 | — | `SND_SOC_AW88166=y`、`SND_SOC_ES8326=y`、`DRM_PANEL_VISIONOX_VTDR6130=y`、`DRM_PANEL_ILITEK_IL97680A=y`、`TOUCHSCREEN_EDT_FT5X06=y`、`JOYSTICK_RSINPUT=y`、`SND_SOC_QCOM=y`、`SND_SOC_SC8280XP=y`、`QCOM_PAS=y`、`QCOM_Q6V5_PAS=m`、`MODULES=y` | ✅ |
| 补丁 0001 已应用 | — | 正向 `patch -p1 --dry-run` 报 `Reversed (or previously applied)`；反向 `-R --dry-run` rc=0 → 精确已应用 | ✅ |
| 补丁 0002 已应用 | — | 同上（reversed / -R rc=0） | ✅ |
| `sc8280xp_be_hw_params_fixup` 含 duo 判断 | `retroidpocket,rpduo` + S32_LE | `sound/soc/qcom/sc8280xp.c:219` 函数；:234 `if (of_machine_is_compatible("retroidpocket,rpduo") && cpu_dai->id == PRIMARY_MI2S_RX)`；:237 `SNDRV_PCM_FORMAT_S32_LE`，else S16_LE | ✅ |
| q6apm 播放格式含 S32_LE | — | `sound/soc/qcom/qdsp6/q6apm-dai.c:116-117` playback `.formats = S16\|S24\|S32`；capture :96 仍 S16\|S24（未误改）；bits_per_sample :521-527 含 S32→32 | ✅ |
| 源码与 tarball 同源 | — | 解压 `kernel-v7.3.tar.gz`（95998 文件）全量 sha256 比对：**仅 4 个文件不同、无缺失**（见问题表） | ⚠️ 基本同源，但有 2 处未记录改动 |
| `Image` / `Image.gz` | 17MB | `Image` 48122368B 22:56:59；`Image.gz` 17495650B 22:57:02 sha `736ad80a…6bf352`，`gzip -t` 通过 | ✅ |
| `eliza-retroidpocket-rpduo.dtb` | 95KB | 96520B 22:55:35 sha `6eceb25f…f4d1de`；`.dtb.dts.tmp` 同秒，`.cmd` 记录了 clang -E + dtc | ✅ |
| System.map 符号计数 | vtdr6130 54 / il97680a 32 / ft5x06 36 / aw88166 32 / es8326 44 / msm_drm 12 / rsinput 12 | **逐项完全一致** | ✅ |
| `.ko` 数量 | 1582 | 1582，`modules.order` 1582 | ✅（但时效见下） |
| `.ko` 是否本次构建 | 隐含为当前配置产物 | **1582 个 `.ko` mtime 全为 2026-11-13**；而 built-in `.o` 是 11-25（main.o 22:08:09、msm_drv.o 22:11:07、mgmt.o 22:56:46）→ 最终只编了 Image，模块是 11-13 旧配置残留 | ❌ 树内模块与最终 Image 不同源 |
| 模块体积 82MB | 82MB（设备） | 设备 `/usr/lib/modules/7.3.0` = 82M、1582 个、已 strip；树内 `.ko` 未 strip 共 1302696560B=1242.3MiB | ⚠️ 数字对，但树内的是中间产物 |
| `du -sh kernel` | — | 9.5G（drivers 5.2G / sound 418M / net 403M / fs 299M），146617 文件 vs 源 95998 → 约 5 万构建产物混在源码树 | ⚠️ |
| 设备内核 == 树产物 | 构建时间 Wed Nov 25 22:56:49 | `uname -a` = `7.3.0 #10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026`；`/proc/version` 同 clang 23.1.5/LLD 23.1.5；vmlinux 内嵌串完全一致；`/proc/config.gz` 与 `.config` 位级一致 | ✅ 是同一构建（非位级，因时间戳/#N 不同） |
| ESP 上 Image.gz 对比 | — | ESP `/dev/loop0p1`（256M vfat BOOT）**未挂载**；`/boot` 只是 rootfs 内的陈旧副本；mtools 未装 → 未自行 mount，无法直接 sha | ⚠️ 未核实，但上一条已间接证明 |
| 设备 `/boot` 是 ESP 副本 | — | `/boot/Image.gz` 17344460B 11-25 21:29 sha `4ba674…`（≠树）、`/boot/rpduo.dtb` 96483B 11-13 sha `6e78de…`（≠树），且无 `loader/entries/arch.conf` | ❌ 陈旧误导副本 |
| 设备模块数/体积 | 1582 / 82MB | `/usr/lib/modules/7.3.0` 82M、1582 `.ko`、modules.order 1582；已 strip（ath12k 743456 vs 树 13524288，无 `.debug_info`） | ✅ |
| DTB compatible | `retroidpocket,rpduo` | dtc 反编译：`compatible = "retroidpocket,rpduo","qcom,eliza"` | ✅ |
| DTB 蓝牙 MAC | `[a5 a5 87 ec 06 b0]` | 存在（dts 行 1256；common.dtsi 行 1261） | ✅ |
| DTB 双屏/双触/声卡 | — | `rpduo-panel-top/bottom`；`focaltech,ft5452` ×2（`top_touchscreen`/`bottom_touchscreen`）；sndcard `qcom,eliza-sndcard`、model `ELIZA-RetroidPocket-I2S` | ✅ |
| 交叉工具链 | `aarch64-cross.ini` | 该 ini 是 Mesa 用（`--target=aarch64-linux-gnu`+sysroot），**不用于内核**；内核实际 clang/LLD 23.1.5 + `LLVM=1`，`.config` 记录 `CC_IS_CLANG=y CLANG_VERSION=230105 LD_IS_LLD=y` | ⚠️ 文档没写内核工具链 |
| 设备 zram | 手册称已启用 swap | zram0 已用 3.6G swap，但 dmesg：`Warning: algorithm "zstd" not recognised`，`comp_algorithm="[lzo-rle] lzo"`（`ZRAM_BACKEND_FORCE_LZO=y` 只编 lzo） | ⚠️ 功能可用，用户态要的 zstd 未生效 |

---

## ② 问题表

| 级别 | 问题 | 证据 |
|---|---|---|
| **P1** | **源码树含 2 处未记录的修改**，其中 `net/bluetooth/mgmt.c` 是空白损坏：约 455-458 行 `hci_dev_test_flag(d, HCI_USER_CHANNEL)) \t\t\t continue;` 换行被删、`continue;` 拼到上一行。语义相同但文件少一行（`__LINE__`/调试信息偏移），mtime 22:56:43 即最终构建中手改；无补丁、无记录。`eliza-retroidpocket-common.dtsi` 的 +8 行 BT MAC 只在手册 §4.12 有片段，无补丁文件。 | 全量 sha256 对比 tarball；`diff` 仅这 2 文件非补丁差异；mtime |
| **P1** | **无 git、补丁靠手打、无 `build-kernel.sh`**：`config/duo-arch.config` 头注释声称由该脚本 merge，但脚本不存在；`.config` 是唯一可信配置快照（幸好与设备 `/proc/config.gz` 位级一致）。任何一次 `make olddefconfig`/重编都可能因无脚本而偏离。 | `find` 无 build-kernel.sh；duo-arch 头注释；`.config` 与 defconfig/duo 的三角关系 |
| **P1** | **树内 `.ko` 与最终 Image 的配置不同源**：1582 个 `.ko` 全是 11-13 旧配置（当时 `ZRAM/ZSMALLOC/ZSTD_COMPRESS/ZSTD_COMMON` 为 m）的未 strip 产物；当前/运行配置是这 4 项 `=y`。树内多出 `kernel/crypto/zstd.ko`、`drivers/block/zram/zram.ko`、`lib/zstd/zstd_compress.ko`、`mm/zsmalloc.ko`，设备 `modules.builtin` 比树少这 4 行。按当前 `.config` 干净 `make modules` 应得 **1578** 个模块，而非 README 写的 1582。旧 `.ko` 与内置符号重名，`modprobe zstd/zram` 之类会失败（潜在，不影响启动）。 | `.ko` mtime 全 11-13；modules.builtin 差 4 行；`.config` ZRAM/ZSMALLOC/ZSTD=y |
| **P2** | **`config/duo-arch.config` 实际合并结果有损**：4 项被静默丢弃（`MODULE_COMPRESS_ZSTD=y`、`FW_LOADER_COMPRESS_ZSTD=y` 因父开关 `CONFIG_MODULE_COMPRESS`/`FW_LOADER_COMPRESS` 未开，Kconfig 分别在 `kernel/module/Kconfig:374`、`drivers/base/firmware_loader/Kconfig:182` 的 `if` 内），2 项值不符（`PINCTRL_SM8550_LPASS_LPI`、`DM_CRYPT` 要求 y 实际 m）。后果：模块未压缩、固件未压缩；LPASS LPI pinctrl 与 dm-crypt 以模块形式存在（可用但非清单意图）。 | 逐项比对 + Kconfig 依赖链 |
| **P2** | **README/手册数字与事实漂移**：CONFIG 数 189 vs 实际 190；`Image.gz` 17MB/DTB 95KB/1582 模块/82MB 其余吻合；手册 §3.1 cmdline 缺 `vt.default_utf8=1`。 | README §1、手册 §3.1、实测 |
| **P3** | 设备 `/boot` 是陈旧非 ESP 副本（Image.gz 11-25 21:29、dtb 11-13），若后来者据此判断启动来源会被误导；真正 ESP 未挂载、未核实。 | 设备 `/boot` sha 与树不符、无 loader 条目 |
| **P3** | zram 用户态要 zstd、内核只编了 lzo：`ZRAM_BACKEND_FORCE_LZO=y` 导致 dmesg `algorithm "zstd" not recognised`；swap 实际用 lzo-rle 工作正常。属配置清单与用户态默认值的错配，非故障。 | dmesg、`comp_algorithm`、`.config` |
| **P3** | 产物与源码混放（146617 vs 95998 文件，9.5G vs 1.8G），无 `.git`、无 `.rej/.orig`；`kernel-v7.3.tar.gz` 无校验清单（虽实测同源）。 | 文件计数、du |
| **P3** | `patches/README.md` 部署步骤只覆盖 Image.gz，未写 dtbs / modules_install / INSTALL_MOD_STRIP / depmod / initramfs / dtb 部署 / 工具链版本。 | patches/README.md 全文 |

无 P0：当前设备可正常启动，配置与 Image 产物自洽。

---

## ③ 能否重编出设备上跑的那个内核

**Image：可以重建，但不是位级复现。**
- 配置：`kernel/.config` 与设备 `/proc/config.gz` **位级一致**（12190 行 diff 0），可直接作为唯一配置源，不需要 `duo-arch.config`。
- 源码：`kernel-v7.3.tar.gz` 解压后与 `kernel/` 仅 4 文件不同 = 补丁 0001、0002（`patch -R --dry-run` 验证已精确应用）+ 2 处未记录改动（common.dtsi BT MAC、mgmt.c 空白）。因此"树 → 新树"可复原，但必须显式带上这 2 处，否则 DTB 无 BT MAC、Image 与现产物有微小差异。
- 工具链：clang/LLD 23.1.5、`LLVM=1`、`LOCALVERSION_AUTO=y`（`include/config/kernel.release=7.3.0`）。`aarch64-cross.ini` 与本内核无关。
- 结果：`Image.gz` 会因 build timestamp/`#N` 不同而哈希不同（当前 `#10`），功能等价。要更接近，可用 `KBUILD_BUILD_TIMESTAMP`/`KBUILD_BUILD_VERSION` 固定，但仓库未记录这两个值。
- **缺失步骤（文档未给全）**：① 配置合并脚本（`build-kernel.sh` 不存在；只能直接复制 `.config`）；② `make dtbs` 未在 patches/README 出现（DTB 22:55:35 早于 Image，说明是单独目标编的）；③ 工具链版本与 `LLVM=1` 只在 `.config` 里体现；④ DTB 部署路径（`scripts/make-gpt-image.sh` 里有，但没写进内核构建说明）。

**模块：不能按现状复现。**
- 树内 1582 个 `.ko` 是 11-13 旧配置、未 strip（1242MiB）；设备是同日旧配置 strip 后 82MB；按当前 `.config` 重编应为 1578 个且必须 `INSTALL_MOD_STRIP=1` + `modules_install` + `depmod`。这些步骤 `patches/README.md` 完全没写，`scripts/make-gpt-image.sh` 只是把 `rootfs/usr/lib/modules` 拷进镜像（line 165），并不生成模块。
- 结论：**Image 可重编，模块树不可按仓库文档重编**；若要完整复原设备，需补：`make modules_install INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH=...` + `depmod -b` + 部署到 rootfs/镜像。

---

## ④ niri-duo.patch 简评

- 规模：208 行、4 文件、117 insertions / 6 deletions；`niri-config/src/input.rs`、`output.rs`、`src/input/mod.rs`、`src/niri.rs`。
- 三特性与手册 §9.3 一致：`block-pointer`（6 处）、`device-map`（3 处）、`block-pointer-margin`（1 处）；另有 `clamp_pointer`（3 处）、`output_for_touch`（4 处）辅助实现。整体思路清晰：相对运动与截图选择路径经过 `clamp_pointer_to_allowed_outputs`，绝对定位按设备名映射输出，block 时按 margin 膨胀允许区。
- 可改进点（均非阻断）：
  1. `device-map` 参数不校验：`split_first` 后 `args.get(1)`，1 个或 >2 个参数静默忽略；未用变量 `out` 可能触发 warning。
  2. 设备名用子串匹配，`"touchscreen"` 会同时命中两块触屏，取配置序第一个；建议精确匹配或最长匹配。
  3. `block-pointer-margin` 未强制要求 `block-pointer`（文档语义如此，代码不校验）。
  4. `output.user_data().get::<OutputName>().unwrap()` 有 panic 风险（输出刚断开时）。
  5. margin `u32` 直接参与 `i32` 矩形运算，无溢出保护。
  6. clamp 只覆盖相对运动 + 截图选择两条路径，其他 warp/focus 路径未兜底；无测试（手册自认下一步补用例）。
  7. niri 源码不在本仓库（仅设备 `~/niri-src`），补丁上下文无法离线核验；手册称已编译部署验证，但仓库内无构建记录/二进制。

---

## 附录：关键证据命令（复现用）

```bash
# 配置
grep -c '^CONFIG' config/duo-arch.config            # 190
diff <(zcat /tmp/dev.config) kernel/.config | wc -l # 0（设备 /proc/config.gz）
# 补丁判向
cd kernel && patch -p1 --dry-run < ../patches/0001-*.patch   # reversed → 已应用
patch -p1 -R --dry-run < ../patches/0001-*.patch             # rc=0
# 产物
sha256sum arch/arm64/boot/Image.gz arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb
find . -name '*.ko' | wc -l; find . -name '*.ko' -newermt 2026-11-20 | wc -l  # 1582 / 0
# 真机
ssh rpduo 'uname -a; zcat /proc/config.gz | sha256sum; ls /usr/lib/modules/7.3.0 | wc -l'
```
