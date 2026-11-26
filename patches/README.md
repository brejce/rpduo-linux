# 本机补丁集（内核扬声器 ×2 + niri-duo）

内核两个补丁针对 `RetroidPocket/linux` 分支 **`retroidpocket/v7.3`**（本机跑的内核，
`uname -r` = `7.3.0`）；niri 那个针对 **niri v26.04**（自建 `niri-duo` 分支，见 `手册.md` §9.3）。
上游都没有；缺了分别表现为：**完全没声音**、以及**触摸不分离 / 指针乱进下屏**。

## 补丁总表

| 文件 | 应用对象 | 作用 | 适用版本 | 顺序 |
|---|---|---|---|---|
| `0001-ASoC-qcom-duo-speaker-s32-backend.patch` | 内核 `kernel/` | 扬声器后端强制 `S32_LE`（48 kHz 下 BCLK = 3.072 MHz） | `retroidpocket/v7.3`（Linux 7.3.0） | 1 |
| `0002-ASoC-qcom-q6apm-allow-s32-playback.patch` | 内核 | q6apm 播放侧允许 `S32_LE` | 同上 | 2（必须在 0001 之后） |
| `niri-duo.patch` | niri 源码（不碰内核） | 三特性：`block-pointer` / `block-pointer-margin` / `touch { device-map }`；共 208 行、改 4 个文件 | niri v26.04 | 单独应用 |

## 症状（修之前）

```
aw88166 3-0034: check sysst fail, cnt=9, reg_val=0x0011, check:0x211
aw88166 3-0034: sysst check failed
aw88166 3-0034: aw88166 device start failed. retry = 4
```

`SYSST` 寄存器解码：`0x0011` = bit0（PLL 锁定）+ bit4（时钟稳定），
缺 **bit9 = BSTS 升压启动完成**。

## 根因

Duo 的 AW88166 ACF 把 `I2SCTRL1` 配成 **32 位 slot / 64-fs BCLK**，
而机器驱动把后端格式钉死成 `S16_LE` → 只给 32-fs BCLK → 功放 boost 永不完成。

## 内核补丁：扬声器（0001 + 0002）

| 文件 | 作用 |
|---|---|
| `0001-ASoC-qcom-duo-speaker-s32-backend.patch` | `sc8280xp_be_hw_params_fixup()`：机型是 `retroidpocket,rpduo` 且 DAI 是 `PRIMARY_MI2S_RX` 时用 `S32_LE`（48 kHz 下 BCLK = 3.072 MHz） |
| `0002-ASoC-qcom-q6apm-allow-s32-playback.patch` | `q6apm-dai`：播放侧格式掩码加 `S32_LE`，并在 `hw_params` 里支持 32 位（否则 ALSA 在 open 阶段就拒绝） |

```bash
cd kernel
patch -p1 < ../patches/0001-ASoC-qcom-duo-speaker-s32-backend.patch
patch -p1 < ../patches/0002-ASoC-qcom-q6apm-allow-s32-playback.patch
make ARCH=arm64 LLVM=1 Image.gz -j16
# 部署：mount /dev/loop0p1 /mnt/esp && cp arch/arm64/boot/Image.gz /mnt/esp/
```

补丁里的机型判断用 `retroidpocket,rpduo`（我们 DTS 的 compatible）。
参考实现（Armada）写的是 `retroidpocket,duo`，**照抄会导致判断失败、依然无声**。

## 配套（两个都必须对上）

1. **32 位拓扑**：`/usr/lib/firmware/qcom/eliza/ELIZA-RetroidPocket-I2S-tplg.bin`
   必须是 `sha256=65a3b98a22ad2f2299da5bf1aa5dfa772d8b28db9c4519262714f6c1d9567308`
   （`scripts/build-audio-tplg.sh` 会自动生成并校验这个哈希）。

2. **ALSA 转换层**：拓扑全程 32 位，前端只接受 `S32_LE`，普通 S16 程序直接播会
   `hwparams failed`。`/etc/asound.conf`：

   ```conf
   pcm.!default { type plug; slave.pcm "hw:0,0" }
   ctl.!default { type hw card 0 }
   ```

验证：

```bash
speaker-test -D default -c2 -t sine -f 440 -l1   # 应出声，且 dmesg 里 aw88166 零报错
aplay -D hw:0,0 --dump-hw-params /dev/zero 2>&1 | grep FORMAT   # 应显示 S32_LE
```

## niri 补丁：`niri-duo.patch`

上游明确不支持按设备配置触摸（文档原文 *"there's no way to configure specific devices
individually"*），也没有"禁止指针进入某输出"的选项，所以自己加了三块：

| 特性 | 配置语法 | 改的文件 |
|---|---|---|
| 指针隔离 | `output "DSI-2" { block-pointer }` | `niri-config/src/output.rs`、`src/input/mod.rs` |
| 靠近边距 | `output "DSI-2" { block-pointer-margin 40 }` | 同上（**本机不设**，会挡上屏贴底，见 手册 §4.16） |
| 按设备映射触摸 | `input { touch { device-map "bottom_touchscreen" "DSI-2" } }` | `niri-config/src/input.rs`、`src/niri.rs` |

应用（设备上 `~/niri-src` 是 v26.04 工作树）：

```bash
cd ~/niri-src
git apply --check /path/to/rpduo-linux/patches/niri-duo.patch   # 先干跑，应无输出
git apply /path/to/rpduo-linux/patches/niri-duo.patch
cargo build --release --offline     # 设备无外网，--offline 必须带
```

验证：

```bash
niri validate                       # 配置语法通过（config-duo.kdl 用到新语法）
niri msg focused-output             # 看当前焦点输出
grep clamping /tmp/niri-debug.log   # 指针被 block-pointer 拦下的记录
```

部署、回退与"退回原版 niri 是否安全"见 `手册.md` §9.3。

## 参考来源

Armada 的补丁系列（`armada-os/armada`，`packages/kernel/patches/`）：
`1179-ASoC-qcom-fix-duo-speaker-slot-width.patch`、`1180-ASoC-qcom-q6apm-allow-s32-playback.patch`。
本机补丁是它们的等价实现（机型判断改成我们的 compatible，注释用中文）。
niri 补丁没有上游可抄，是本机自写（快照 208 行，见 `手册.md` §9.3）。
