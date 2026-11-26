# Retroid Pocket Duo (Q7790 / SM7750 "eliza") — Arch Linux ARM 交付说明

> **历史交付快照（2026-11-13）— 勿照本文件操作。**
> 本文件记录交付当时的状态与当时的计划（含未执行的 SD 卡 / mkbootimg 路线）。
> **现状以 `手册.md` 为准**；文中的「未验证 / 不可用」多半已被真机推翻，逐条看手册对应章节。
>
> **现在是 2026-11-26，从这里开始看**：`手册.md`（现行事实源）→ `审核报告.md`（2026-11-26 全面审核 + 已执行项 + 待办）→ `rootfs-overlay/README.md`（设备配置层已拉回仓库，`apply-overlay.sh` 可重建）→ `恢复手册.md`（app/系统恢复，系统侧流程待演练）。

目标：把这台机器做成能正常使用的掌上终端。硬件驱动齐全、合成器运行环境就位（合成器本身不预装）。

## 已完成且经过验证

### 1. 内核 `kernel/`
厂商源：`RetroidPocket/linux` 分支 `retroidpocket/v7.3`（Linux 7.3.0），tarball 取自 codeload（浅克隆会因需按需拉 blob 而极慢）。

| 产物 | 大小 | 证据 |
|---|---|---|
| `arch/arm64/boot/Image.gz` | 17 MB | `gzip -t` 通过，构建 RC=0 零 error |
| `arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dtb` | 95 KB | 双屏/双触控/手柄/GPU/sndcard 节点全在 |
| 模块 | 1582 个 .ko | `modules.order` 与实际数量一致 |

配置：`config/duo-arch.config`（190 个 CONFIG，`grep -c "^CONFIG_" config/duo-arch.config` 复核；逐个用 `Kconfig*` 全集核对过存在性）。

**DTB 反查证实的关键 compatible**：
`retroidpocket,rpduo-panel-top`(Visionox VTDR6130+DSC) · `retroidpocket,rpduo-panel-bottom`(Ilitek IL97680A) · `focaltech,ft5452`×2 · `retroidpocket,rsinput` · `qcom,eliza-gcc` · `qcom,adreno-43020100` · `qcom,eliza-sndcard`

**内置（=y）驱动，System.map 命中数**：vtdr6130 54 / il97680a 32 / ft5x06 36 / aw88166 32 / es8326 44 / msm_drm 12 / rsinput 12。这些没有 `.ko` 是正确的。

**两个必须记住的内核坑**：
1. `QCOM_OCMEM=m` 会把 `DRM_MSM` 静默降级成 `=m`（Kconfig 写的是 `depends on QCOM_OCMEM || QCOM_OCMEM=n`）。DRM_MSM 做成模块就拿不到 bootloader 的活面板接管 → 开机黑屏。必须 `QCOM_OCMEM=y`。
2. `ATH12K=y` 链接期报 `undefined symbol: qcom_register_ssr_notifier`，因为符号在 `QCOM_RPROC_COMMON`（无提示 tristate，只能被 select，`scripts/config -e` 无效）。解：`ATH12K=m`。

### 2. 根文件系统 `rootfs/`
Arch Linux ARM aarch64 官方 tarball，**必须用 `fakeroot tar xpf` 解包**——普通用户解包会让 404 个文件变成 0 字节（tarball 里有 root-only 符号链接），`os-release` 直接空掉。

- ALARM 自带内核（`usr/lib/modules/7.1.6-1-aarch64-ARCH`）已删除，避免抢占
- 我们的模块装到 `usr/lib/modules/7.3.0/`（82 MB）
- `etc/os-release` → `NAME="Arch Linux ARM"`

### 3. GPU 栈（合成器运行环境）
Mesa **26.3.0** 源码自行交叉编译（clang + ALARM sysroot，**不需要** aarch64-linux-gnu-gcc）。

为什么必须自编：A722 (`chip_id=0x43020100`) 只在 Mesa 26.3.0 进上游，ALARM 仓库还是 26.2.6（设备表里连 a710/a720 都没有，Turnip 会直接 `VK_ERROR_INCOMPATIBLE_DRIVER`）。

构建参数（无桌面最小集）：
```
-Dllvm=disabled            # freedreno 不碰 LLVM，移除最大依赖
-Dplatforms=wayland
-Dglx=disabled
-Dgallium-drivers=freedreno -Dvulkan-drivers=freedreno
-Dgbm=enabled -Degl=enabled
-Dglvnd=disabled -Dvideo-codecs= -Dtools= -Dbuild-tests=false
```

**必须打的补丁**（`/tmp/mesa-26.3.0/src/meson.build`）：Mesa 26 把 DRI megadriver 拆成 `libdril_dri.so`，但它只在 `with_glx == 'dri' or with_platform_x11` 时构建。纯 Wayland 组合会**静默漏掉** `msm_dri.so` → EGL 加载不到驱动 → 合成器起不来。条件加上 `or with_gbm`。

装进 rootfs 的产物：
| 文件 | 说明 |
|---|---|
| `usr/lib/dri/msm_dri.so` → `libdril_dri.so` | GL/GLES 驱动入口 |
| `usr/lib/dri/libdril_dri.so` | 122 KB 薄加载器，NEEDED: libgbm/libc/ld |
| `usr/lib/libgallium-26.3.0.so` | 22 MB，单体驱动库 |
| `usr/lib/libvulkan_freedreno.so` | 16 MB，Turnip，`strings` 里有 `Adreno (TM) 722` |
| `usr/lib/libgbm.so.1.0.0` + `usr/lib/gbm/dri_gbm.so` | KMS buffer 管理 |
| `usr/share/vulkan/icd.d/freedreno_icd.aarch64.json` | **library_path 必须改成 `/usr/lib/...`**（默认写的是 `/usr/local/lib`） |

### 4. 固件（2026-11-26 按真实目录核对）
`rootfs/usr/lib/firmware/` 与真机一致，按目录数：

```bash
find rootfs/usr/lib/firmware/qcom -type f | wc -l        # 22
find rootfs/usr/lib/firmware/ath12k -type f | wc -l      # 20（其中 WCN7750/hw1.0 占 6 个）
```

- `qcom/gen71700_sqe.fw` / `gen71700_gmu.bin`（GPU）
- `qcom/eliza/` 与 `qcom/eliza/retroidpocket/rpduo/`（DTS 实际请求的是后者）：adsp / cdsp / 各自 dtb / gen71700_zap / `*.jsn` / `aw883xx_acf.bin`
- `qcom/eliza/retroidpocket/rpduo/wpss.mbn`（8,450,328 B）：11-13 从真机 `/vendor` 抽出合成，**已在仓库里**（旧版「缺 wpss」已过时）
- `ath12k/WCN7750/hw1.0/` 6 个：`m3.bin` `board.bin` `aux_ucode.bin` `phy_ucode.bin` `qdss.cfg` `regdb.bin`（**没有** `amss.bin`/`board-2.bin`，旧版写错）

## 缺口（2026-11-13 交付时的状态，已全部销掉）

> 下面是交付时的真实缺口。**2026-11-26 已解决**：`wpss.mbn` 已入库，WiFi / 蓝牙都在真机跑通
> （手册 §0.1、§4.4、§4.12）。原文保留作历史。

| 当时缺什么 | 影响 | 怎么补的 |
|---|---|---|
| **`wpss`（WiFi/BT 协处理器固件）** | WiFi + 蓝牙全不可用（ath12k 起不来） | 从真机 Android `/vendor/firmware` 抽出，按 phdr 合成 `wpss.mbn`，已入库 |

### wpss 的准确形态（重要）

我们这棵树（Retroid v7.3）的 DTS 写的是 `wpss.mbn`（单文件），而 **Armada 的 Duo DTS 写的是 `wpss.mdt`（分段格式）**。内核的 `qcom_mdt_loader` 两种格式都支持：

- 单文件：`wpss.mbn`
- 分段：`wpss.mdt` + `wpss.b00` `wpss.b01` …

已在两个公开 vendor 仓库（`RPQ7790Dev/proprietary_vendor_retroidpocket_RPDuo` 和 `..._cq7790s-common`）逐个文件核过：**只有 adsp/cdsp/evass 的 `.mdt`，完全没有 wpss**。所以抽的时候两种情况都要准备：

```bash
# 真机上确认是哪种形态
adb shell ls /vendor/firmware/ | grep -i wpss
# 若是 wpss.mdt + wpss.bNN，全部 pull 下来放同一目录
```

> 结果（2026-11-26）：真机 `/vendor/firmware_mnt/image/wcn7750/` 里就是分段 `wpss.mdt` + `b00..b12`，
> 按 phdr 拼成单文件 `wpss.mbn`（8,450,328 B）后 `remoteproc_wpss` 正常起。

### WiFi 固件比预想的多——而且 linux-firmware 完全没有 WCN7750

`ath12k` 对 WCN7750 的固件目录是硬编码的 `ath12k/WCN7750/hw1.0/`（`drivers/net/wireless/ath/ath12k/wifi7/hw.c` 里 `.fw.dir = "WCN7750/hw1.0"`）。而 **linux-firmware 上游只有 IPQ5424 / QCC2072 / QCN9274 / WCN7850，没有 WCN7750**。

所以 WiFi 需要两类固件，都得从真机（或 Armada 仓库 `system_files/`）取：

| 类型 | 路径（Linux 侧） | 说明 |
|---|---|---|
| WPSS 协处理器 | `qcom/eliza/retroidpocket/rpduo/wpss.mbn`（或 `.mdt`+分段） | DTS 的 `&remoteproc_wpss` 请求，WLAN Q6 跑在上面 |
| ath12k WLAN | `ath12k/WCN7750/hw1.0/` 下的 `m3.bin` / `board.bin` / `aux_ucode.bin` / `phy_ucode.bin` / `qdss.cfg` / `regdb.bin`（实测 6 个；**没有** `amss.bin`/`board-2.bin`） | `download_aux_ucode = true`，Q6 通过 QMI 拉 |

抽取脚本：`scripts/pull-firmware.sh`（会先探测挂载点、再列候选、最后全量拉）。

```bash
bash scripts/pull-firmware.sh
```

**权限**：`/vendor/firmware` 通常 0755 root:root、文件 0644，**shell 用户就能 adb pull，不必 root**。若报 Permission denied，再走 Retroid 的「Run script as Root」拷到 `/sdcard` 再拉。

### zap shader 有两个版本，需真机定夺


| 文件 | 来源 | size | sha256 |
|---|---|---|---|
| `gen71700_zap.mbn` | 上游 linux-firmware `qcom/eliza/` | 12088 | `9b4f3337…` |
| `gen70e00_zap.mbn` | 真机 vendor 分区（`cq7790s-common`） | 12088 | `ee9288c8…` |

**同样大小但内容不同**。我们这棵内核的 `a6xx_catalog.c` 对 `0x43020100` 声明的是 `gen71700_sqe.fw`/`gen71700_gmu.bin`，所以默认用 `gen71700_zap.mbn`；但 Armada 的 Duo DTS 用的是 `gen70e00`。两个都已放进固件目录，真机若 GPU 初始化失败（`zap` 报错），换另一个试。zap shader 是签名的，用错会导致 GPU 起不来。


## 上机步骤（2026-11-13 的计划；已执行，实际路线见 `手册.md` §2/§3）

> ⚠ 第 2、3 条**已废弃**：实际没有用 SD 卡 + MBR，也没有用 mkbootimg header-v0；
> 现行启动链是 **eMMC `userdata` 内嵌 GPT → initramfs `losetup -P` → ESP 上的 BLS**。
> 这两条保留仅作历史对照，别再照做。

1. 刷 OpenABL 到 `abl_a`/`abl_b` —— **Duo(SM7750) 用 `abl_signed-SM8750.elf`**（OpenABL/Armada 官方 README 明写）。先 `backup_abl.sh` 备份，再 `flash_abl.sh`，走 Android「Handheld Settings → Advanced → Run script as Root」。
2. ~~SD 卡分区用 **MBR 不用 GPT**~~ —— 已废弃（见上）。
3. ~~OpenABL 支持标准 BLS，优先 BLS 直出，不要照抄 mkbootimg header-v0 `/KERNEL`~~ —— 已废弃（见上）。
4. DTS 里没有 `splash_region` → 冷启动点亮（可接受）。

## 已知未验证项（2026-11-13 的状态，已过时）

> 这些后来都在真机上验证过了，结论见 `手册.md`；下面原文保留作历史。

- 任何"能启动"的结论都未验证——没有真机在手。当前所有结论都是编译级/符号级/源码级证据。
- `msm_dri.so` 在 Wayland-only 下是否真被 EGL 走这条路，只有上游代码分析支持，未实测。
- gamescope 的 Duo 配置（`OUTPUT_CONNECTOR='*,DSI-2,DSI-1'`、`ORIENTATION=left`、`FAKE_OUTPUT_MM=177x100`）抄自 Armada 的 `0010-add-retroid-pocket-duo-quirks.patch`，其中 DSI-1/DSI-2 谁是上屏与 Armada 另一份 `retroid-pocket-duo.conf` 相反，真机需 `modetest -c` 确认。
