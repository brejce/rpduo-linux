# 外部方案核对报告

> **历史核对记录（2026-11-13）—— 不是操作依据。**
> 被核对的是第三方路线稿；文中结论只代表当时的源码/产物证据。现行系统与启动链以 `手册.md` 为准，
> 文中「mkbootimg header-v0」一套**已废弃**（实际用 eMMC userdata 嵌套 GPT + BLS，见 手册 §2/§3）。

对一份第三方给出的《Retroid Pocket Duo 装 Arch Linux 探索结论与实施路线》逐条取证核对。
核对时间 2026-11-13，依据为本项目里已下载的源码树与已构建产物。

## 结论

**方向正确、硬件对照表质量高，但"内核构建"和"上机打包"两节不可直接照做。**
2 处硬错误 + 5 处致命遗漏，每一处都会导致卡住或黑屏。

## 一、验证属实的（17 项）

| 说法 | 取证 |
|---|---|
| Duo 平台代号 Eliza = Dragonwing Q-7790 | `arch/arm64/boot/dts/qcom/eliza-retroidpocket-rpduo.dts` |
| 分支基于 Linux 7.3 + **71 个补丁** | 精确命中：`Linux 7.3` 基线是分支第 71 个提交 |
| DTS 含双 DSI、双 FT5452、RSInput、完整固件路径 | DTB 反查一致 |
| alsa-ucm-conf `v1.2.16` / audioreach-topology `v1.0.5` | `ucm2/RetroidPocket/ELIZA` 存在；`ELIZA-RetroidPocket-I2S.m4` 存在 |
| lfdevs 走 KGSL、A722 在支持表、容器不能当主路线 | 其 build.yml 全部 10 处 `freedreno-kmds=kgsl` |
| PMIC：pm7550 / pm8550vs / pmr735d / pmk8550 | 六个 PMIC dtsi include 全对 |
| 调试串口 uart13，115200n8 | `serial0 = &uart13; stdout-path = "serial0:115200n8"` |
| DSI0 上屏 1080p `rotation=270`；DSI1 下屏 1280×960 IL97680A | 一致 |
| ES8326 i2c0；2×AW88166 i2c4 | ES8326@0x18、AW88166@0x34/0x35；**补**：AW86927 在 i2c2@0x5a |
| 声卡名 `ELIZA-RetroidPocket-I2S` | DTS `model` |
| BT 走 uart5 | `&uart5 { bluetooth { compatible="qcom,wcn7750-bt"; max-speed=<3200000> } }` |
| Wi-Fi = ath12k + WPSS remoteproc | 进一步：WLAN Q6 运行在 WPSS 之上（`wpss_subdev`） |
| UFS 保持 SDB 模式、不要开 MCQ | DTS 内有明确注释 |
| microSD = sdhc_2；pwm-fan；pmic-glink；SW_LID；aw86927；iris | 全部命中 |
| ALARM extra 有 niri 26.04-1 | 确认 |

## 二、硬错误（2 处，照做必失败）

### 错误 1：topology 文件名少 `-tplg` 后缀

文档给的路径：`/lib/firmware/qcom/eliza/ELIZA-RetroidPocket-I2S.bin`

内核实际拼接（`sound/soc/qcom/qdsp6/topology.c:1422`）：
```c
kasprintf(GFP_KERNEL, "qcom/%s/%s-tplg.bin", card->driver_name, card->name);
```
- `driver_name` = `"eliza"`（`sc8280xp.c` 的 `eliza_priv_data`）
- `card->name` = `"ELIZA-RetroidPocket-I2S"`（DTS `model`）

**正确路径：`qcom/eliza/ELIZA-RetroidPocket-I2S-tplg.bin`**

CMakeLists 印证：
```cmake
"ELIZA-RetroidPocket-I2S;ELIZA-RetroidPocket-I2S;qcom/eliza;"
OUTPUT .../${outputdir}/${output}-tplg.bin
```

用错名字 → `request_firmware` 失败 → `dmesg` 报 `tplg firmware loading ... failed` → 音频全哑。

> 注意：声卡走 `q6apm`（AudioReach），所以 topology **确实必需**，不是可选项。

### 错误 2：`mkbootimg --dtb` 配 header v0 会静默丢 DTB（该方案已废弃）

`mkbootimg.py` 里只有 header v2 才写 dtb：
```python
if args.header_version == 2:
    write_padded_file(args.output, args.dtb, pagesize)
```

Retroid 设备原厂是 header v0（Armada `bootimg-args`：`--header_version 0`）。v0 下 `--dtb` **不报错、直接丢弃** → 无设备树 → 黑屏。

**正确做法**（Armada 用的）：gzip 内核后追加 DTB

```bash
gzip -c Image > kernel.gz
cat eliza-retroidpocket-rpduo.dtb >> kernel.gz
mkbootimg --kernel kernel.gz --ramdisk initramfs-linux.img \
  --header_version 0 --base 0x10000000 --pagesize 2048 \
  --kernel_offset 0x00008000 --ramdisk_offset 0x06000000 \
  --tags_offset 0x00000100 --os_version 12.0.0 \
  --cmdline "root=PARTLABEL=archroot rootwait rw" -o boot.img
```

> 现状（2026-11-26）：这套 header-v0 打包**没有被采用**，实际启动链是 eMMC `userdata` 内嵌 GPT
> → initramfs `losetup -P` → ESP 上的 BLS（`手册.md` §2/§3）。原文留作证据——"v0 下 `--dtb` 会被
> 静默丢弃"这个结论本身仍然成立。

### 小错：最新 commit 说反

实际顺序：`31471652` add **common dtsi for Eliza**（2026-10-20，最新）→ `2209a42d` add Retroid Pocket Duo（2026-10-19）。

## 三、致命遗漏（5 处，文档未提）

1. **黑屏：`QCOM_OCMEM=m` 把 `DRM_MSM` 静默降级成 `=m`**。Kconfig 写的是 `depends on QCOM_OCMEM || QCOM_OCMEM=n`。必须 `QCOM_OCMEM=y`，否则错过 bootloader 活面板接管，开机黑屏且日志无异常。
2. **链接失败：`ATH12K=y`** 报 `undefined symbol: qcom_register_ssr_notifier`。符号在 `QCOM_RPROC_COMMON`（无提示 tristate，`scripts/config -e` 无效）。解：`ATH12K=m`。
3. **Mesa 版本门槛**：ALARM 是 26.2.6，设备表里连 a710/a720 都没有；A722 到 **26.3.0** 才进上游。不换版本 → `VK_ERROR_INCOMPATIBLE_DRIVER`。
4. **ALARM 把 Vulkan 拆成独立包**：`mesa` 只给 GL（`msm_dri.so`），Vulkan 需另装 **`vulkan-freedreno`**。
5. **linux-firmware 完全没有 WCN7750**：`ath12k` 硬编码 `ath12k/WCN7750/hw1.0/`，上游只有 IPQ5424/QCC2072/QCN9274/WCN7850。所以除 `wpss` 外还需 WCN7750 固件，全部只能从真机或 Armada 仓库取。
   > 2026-11-26 核实：实际 6 个文件是 `m3.bin`/`board.bin`/`aux_ucode.bin`/`phy_ucode.bin`/`qdss.cfg`/`regdb.bin`（**没有** `amss.bin`/`board-2.bin`）；`wpss.mbn` 已抽出入库，WiFi/BT 已跑通（`手册.md` §4.4）。

## 四、优先级判断有误

文档把 `fastboot flashing unlock` + `fastboot boot` 列首选。实际：

- **OpenABL 对 Duo 有明确官方支持**：Armada `packages/openabl-updater/README.md` 写死
  `SM7750 - Retroid Pocket Duo (uses the SM8750 OpenABL image)`
- Qualcomm ABL 上 `fastboot boot`（临时引导不写分区）常被厂商禁用，文档"这是常规做法"过于乐观

## 五、其他实测环境差异

- ALARM 官方源实测 **~140 KB/s**，830MB 要两小时；`mirrors.bfsu.edu.cn` 快 4 倍以上
- 非 root 解包 ALARM tarball 必须 `fakeroot tar xpf`，否则 404 个文件变 0 字节（`os-release` 直接空掉）
- Mesa 26 的 `libdril_dri.so` 只在 `glx=dri or platform_x11` 时构建，纯 Wayland 会静默漏掉 `msm_dri.so`
- Vulkan ICD 默认 `library_path` 指向 `/usr/local/lib`，装到 `/usr/lib` 后必须改

## 六、未核实项

文档称"官方公告的已工作清单（双屏/触摸/WiFi/GPU/编解码）"。我没找到原始出处。这些在 DTS 和驱动里都有对应节点/代码，但**"驱动存在" ≠ "功能验证过"**。Armada 20261109 release notes 称 Duo 全支持（双屏、A722、音频、控制器），是目前唯一可引用的第三方验证声明。
