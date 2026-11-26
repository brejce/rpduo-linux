# 真机硬件全量验收复核（第二轮）

> 审核员：device-auditor（子代理）｜审核时间：2026-11-26 16:23–16:37 CST（设备本 boot 16:23，uptime 10min）
> 方式：`ssh rpduo` 只读。`sudo -n` 不可用（`sudo: a password is required`），未写任何设备/未启停服务/未 kill/未改配置。
> 环境：Arch Linux ARM，kernel 7.3.0 #10；niri-duo 会话（pid 693）、duopad（736）、dms（865）。
> 设备侧 15:19 已应用 `06-runtime.md` 的修复：`/etc/systemd/user/dms.service.d/10-duo-restart.conf`、`99-retroidpocket-gamepad.rules`、brightnessctl、UCM 更新。本报告验收的是「修复后」的当前硬件状态。
> 用户问题：「现在再次检查硬件，我这边看起来还有手柄/IMU/和该检测的。还有啥我没想到的？」

## 0. 结论速览（P0/P1 单列）

**P0（验收阻塞/核心硬件不可用）：无。** 本 boot `systemctl --failed` 与 `systemctl --user --failed` 均为空；显示/触摸/游戏手柄枚举/电源/录音通路均为可用状态。

**P1（硬件存在但功能不完整/从未验证）：**

| # | 项 | 事实 | 最省事验证 |
|---|----|------|-----------|
| P1-1 | **手柄无振动反馈（EV_FF）** | `RetroidPocket Gamepad` event2 的 `EV=b`（仅 SYN/KEY/ABS），**没有 EV_FF**；振动只能走独立的 `aw86927-haptics`（event7，支持 FF_RUMBLE/PERIODIC/SQUARE）。游戏内「手柄振动」不会生效，需应用层把 FF 转到 event7 | `evtest /dev/input/event7` 选 FF 测试（用户手动） |
| P1-2 | **亮度调节仍不可用** | brightnessctl 已装且 `brightnessctl info` 能读（ae94000 45%，max 4095），但 `/sys/class/backlight/*/brightness` 权限是 **644 root:root**，且 `/usr/lib/udev/rules.d` 里**没有 backlight 规则**（grep 无）；非 root 写入 EACCES。config-duo.kdl:406-410 的 F5/F6 → `spawn brightnessctl` 预计仍失败 | 按 F5/F6 看背光（预计无变化）；修法：加 udev 规则 `ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chgrp video %S%p", RUN+="/bin/chmod 664 %S%p"` 或补 90-backlight.rules |
| P1-3 | **IMU 完全未暴露，无法验收** | 无 `/dev/iio*`、`/sys/bus/iio/devices` 空、`lsmod` 无 lsm6/iio/fastrpc；i2c 已绑定设备仅 ft5452×2 / es8326 / aw86927 / aw88166×2，**无 0x6a/0x6b 节点**；设备树无 imu 节点；brejce 不在 i2c 组、`/dev/i2c-*` 为 root:i2c 0660 → 无法扫描确认「硬件不在 AP i2c vs 在但没驱动」 | 加 i2c 组或 `sudo i2cdetect -y 0..4`（需密码）；或查 ADSP SSC 通道（现无 /dev/fastrpc，见 06-runtime E） |
| P1-4 | **3.5mm 耳机孔从未实测** | 有 `ELIZA-RetroidPocket-I2S Headset Jack`(event9, EV=23, SW 能力 0xd4=HP/MIC/LINEOUT/JACK_PHYSICAL)，当前 SW 全 0（未插）；**amixer 75 个控件里没有任何 Jack/Headphone/Headset 控件**，插拔只能从 event9 的 SW 位观察；耳机播放/耳麦录音从未验证 | 插耳机 → `evtest /dev/input/event9` 看 SW_HEADPHONE_INSERT=1；`wpctl status` 看是否切到 Headphones(53)；用户手动 |
| P1-5 | **无线充电未验证/未启用** | `/sys/class/power_supply/qcom-battmgr-wls`（type=Wireless）存在但 `online=0`，从未上过无线充电板；充电当前走 USB-C PD（ucsi 状态 Charging，5V/3A 级） | 放到无线充电板上，看 `cat /sys/class/power_supply/qcom-battmgr-wls/online` 变 1 |

> 另外：摄像头确认不存在（video0/1 是 iris 硬解码/编码器，见 1.12）；`/dev/video0` 现连打开都失败（缺固件），不是摄像头；USB-C OTG/DP alt 未测（见 3）。

## 1. 逐项验收（命令 → 证据 → 结论）

### 1.1 手柄（A）
- 枚举：`/proc/bus/input/devices` → `N: Name="RetroidPocket Gamepad"`，`P: Phys=rsinput-gamepad/input0`，`H: Handlers=js0 event2`，`B: EV=b`（SYN/KEY/ABS），`B: KEY=f00000000 0 0 0 7cdb000000400000…`，`B: ABS=3f`（ABS_X/Y/Z/RX/RY/RZ）。
- 驱动：内置 **rsinput**（GPL），serdev 挂 `serial@888000`（geniqup），OF compatible `retroidpocket,rsinput`；sysfs `/sys/devices/platform/soc@0/8c0000.geniqup/888000.serial/.../serial0-0/input/input2`。**不是 USB/HID**（无 /dev/hidraw*、lsusb 无设备；`lspci` 无输出，SoC 直连 MCU 串口）。dmesg：`input: RetroidPocket Gamepad as ...`、`rsinput serial0-0: MCU Version: \x02V02.13.001.01 2026-08-14 16:31:02`。
- 能力位（`evemu-describe /dev/input/event2`）：
  - 按键：BTN_BACK(278)、BTN_SOUTH(304)、BTN_EAST(305)、BTN_NORTH(307)、BTN_WEST(308)、BTN_TL(310)、BTN_TR(311)、BTN_SELECT(314)、BTN_START(315)、BTN_MODE(316)、BTN_THUMBL/R(317/318)、BTN_DPAD_UP/DOWN/LEFT/RIGHT(544-547)。**无 BTN_TL2/BTN_TR2**（肩键只有 L1/R1）。
  - 摇杆：ABS_X/Y/RX/RY 范围 **-1408..1408**，当前值 **-1408**（=最小值；evdev 未校准/未上报前的默认值，需实际摇杆验证中心与死区）。
  - 扳机：ABS_Z/RZ **0..1491**（模拟扳机），当前 0。
  - 十字键是 **BTN_DPAD_***，**没有 ABS_HAT0X/Y**（游戏若读 hat 用 BTN_DPAD 或需映射）。
- 力反馈：`EV=b` 位图无 EV_FF → **手柄本体无力反馈**；独立 `aw86927-haptics`（event7）才是振动源。
- udev：`/etc/udev/rules.d/99-retroidpocket-gamepad.rules`（419B，11-26 15:19）→ `udevadm info` 实测 `ID_INPUT_JOYSTICK=1`、`ID_BUS=platform`、`ID_PATH=platform-888000.serial`；DEVLINKS 仍残留 `...-event-mouse` 历史链接名，但 libinput 依据 JOYSTICK 忽略该设备（修复前会被当绝对指针，光标被困左上角——本轮规则已缓解）。
- 未测：按键映射全通、摇杆范围/死区、扳机线性、实际振动（见 3-1/3-2）。

### 1.2 IMU（B）
- `i2cdetect -l`：i2c-0..4 均 `Geni-I2C`，i2c-5 `dpu_dp_aux`；`/sys/bus/i2c/devices/` 绑定：0-0038 ft5452、1-0018 es8326、2-005a aw86927、3-0034/3-0035 aw88166、4-0038 ft5452。
- 无 `/dev/iio*`、`/sys/bus/iio/devices` 空；`lsmod | grep -iE "lsm6|iio|ssc|fastrpc"` 无输出；模块文件在（`/lib/modules/7.3.0/kernel/drivers/iio/imu/st_lsm6dsx/*.ko`）但未加载。
- `dmesg | grep -iE "lsm6|iio|imu|ssc|slpi|fastrpc"` 仅命中 `adspslpi@99e00000` 保留内存等无关行；无 IMU 日志。
- 设备树（host 反编译的 eliza-retroidpocket-common.dtsi）：只有 es8326/aw86927/aw88166，无 lsm6/accel 节点 → AP 侧无 i2c 挂载点。
- 扫描受限：`sudo -n true` → 需要密码；`/dev/i2c-*` root:i2c 0660，brejce 不在 i2c 组（getent group i2c 为空成员）→ **无法确认 0x6a/0x6b 是否应答**。若 IMU 走 ADSP SSC，则需要 `/dev/fastrpc-*`/sensor 服务，当前都没有（06-runtime E 已述）。
- 结论：**当前 Linux 侧 IMU 没有任何暴露路径**；要么硬件在 SSC（需 fastrpc/sns 移植），要么在未绑定的 i2c（需扫描确认）。

### 1.3 触摸（C）
- `evemu-describe`：top_touchscreen(event5, i2c-0 0-0038) → BTN_TOUCH + ABS_X 0..1079、ABS_Y 0..1919，MT slot/pos 0..1079/0..1919（**上屏物理坐标 1080×1920**）；bottom_touchscreen(event6, i2c-4 4-0038) → ABS_X 0..1279、ABS_Y 0..959（**下屏 1280×960**）。两块都能报 BTN_TOUCH + MT。
- 抓取：`fuser -v` → event5 被 niri-duo(693) 打开；event6 同被 niri-duo(693) 与 duopad(736) 打开（duopad 读、niri 用）。event2 当时被 python3(1870) 打开（其它审核员临时脚本，非本项目进程）。
- 结论：触摸屏枚举/坐标/驱动正常；实际点击/多指/手势未做物理验证。

### 1.4 按键/开关（D）
- `pmic_pwrkey` event0 → KEY_POWER（EV=3 kbd）；`pmic_resin` event1 → KEY_VOLUMEDOWN；`gpio-keys` event3 → KEY_VOLUMEUP；`gpio-keys-lid` event4 → SW_LID（EV=21，SW=1）。当前 EVIOCGSW(event4)=0x0 → **开盖**；`/sys/class/switch` 不存在（用 input SW 位即可）。
- logind：`/etc/systemd/logind.conf.d/10-no-suspend.conf` 6 行，Lid/Suspend/Hibernate=ignore，**HandlePowerKey=poweroff** → 按电源键=直接关机（无 suspend 可用，因为 sleep/suspend/hibernate/hybrid 全 masked；这是既定设计）。
- 未测：物理按下电源/音量/盖子动作（见 3-12/3-13）。

### 1.5 音频（E）
- card0 = `ELIZA-RetroidPocket-I2S`；`aplay -l` 2 个播放 PCM（MultiMedia1/2），`arecord -l` 2 个录音 PCM（MultiMedia3/4）。UCM `/usr/share/alsa/ucm2/RetroidPocket/ELIZA/{ELIZA-RetroidPocket-I2S.conf,HiFi.conf}`（15:19 更新，HiFi.conf.bak 11-25）。
- PipeWire：`wpctl status` → Sinks **53 Headphones playback (ES8326)**、**\*54 Speaker playback（默认，vol 0.57）**；Sources **\*55 On-board digital microphones (VA macro DMIC0/1)（默认，vol 0.83）**、56 Headset microphone (ES8326)。PipeWire 1.6.11 + WirePlumber 0.5.19 + pipewire-pulse 都在跑，quickshell/dms 已连。
- 录音通路**实测可打开并录制**：`arecord -D hw:0,3 -c 2 -f S16_LE -r 48000 -d 1 /dev/null` → rc=0（`-c 1` 报 `Channels count non available`，该 PCM 固定 2ch）；`-D hw:0,2` 同样 rc=0。**麦克风采集硬件链路成立**，录音内容/增益未验证。
- 3.5mm 耳机孔：见 P1-4（jack 检测走 event9 input 设备，无 ALSA 控件）。
- dmesg 无 aw88166/es8326 报错（`dmesg | grep -iE "aw88166|es8326"` 空）；播放链路未实际出声测试（见 3-5）。

### 1.6 振动马达（F）
- `aw86927-haptics` event7（i2c-2 2-005a，EV=200001，`FF=107030000 0`）→ 能力 FF_RUMBLE(80)/FF_PERIODIC(81)/FF_SQUARE(88)，**无 FF_GAIN**（振幅用 effect magnitude）。未实际触发（只读纪律；建议用户 `evtest /dev/input/event7` FF 测试）。

### 1.7 无线（G）
- WiFi：`ath12k_wifi7_ahb`（wifi@17110040），已连 AP「欣怡民宿」**channel 153 = 5GHz**，rate **1170 Mbit/s**，signal 60，IP 192.168.110.250/24 → **5GHz/HT/VHT 高带宽已实测可用**。
- 2.4GHz：`nmcli dev wifi rescan` → `request failed: not authorized`（polkit 限制）；`wpa_cli -i wlan0` → `Permission denied`（ctrl socket root）→ **2.4GHz 支持未直接验证**（硬件 ath12k 支持双频，但需 root 扫描或连 2.4G AP 确认）。
- 蓝牙：`btmgmt info` hci0 addr **B0:06:EC:87:A5:A5** version14 manuf29，current settings 含 powered/br/edr/le/secure-conn/wide-band-speech/cis-*/iso-*；`bluetoothctl show` Powered: yes；bluez 5.88-1；SPA bluez5 插件齐全（AAC/aptX/faststream/HFP 等）。**bluetoothctl devices 为空**（无已配对设备），PipeWire 未加载 bluez5 模块 → **BT 音频从未验证**（见 3-7）。

### 1.8 存储（H）
- UFS model **H9HQ15AFAMADAR** rev A201；`iodone_cnt=0x238d`、**`ioerr_cnt=0x3`**、`iotmo_cnt=0x0`、`cdl_supported=0`、`cdl_enable=0`；无 smartctl（`smartctl` 未安装）→ **健康度/life_time 读不到**，只能用 ioerr 计数估计（3 次 I/O 错误，量级很小，但建议关注）。
- **UFS 暴露 6 个 LUN**（本轮新确认，之前 04 只记 sda）：
  - `sda` 115G（Linux LUN，17 分区：nvdata1/2、reserve1/2、persist、qpdata1/2、frp、keystore、ssd、misc、metadata(f2fs)、vbmeta_system_a/b、super、rawdump、userdata→根镜像 loop0）；
  - `sdb` / `sdc` 各 20M（`xbl_a/xbl_config_a/…` 与 `_b` 镜像，A/B 双槽）；
  - `sdd` 32M（ALIGN_TO_128K_1、cdt 128K、ddr 1M）；
  - `sde` 4G（79 分区：modem_a/b、bluetooth_a/b、uefi_a/b、aop、tz、hyp、dsp_a/b(ext4)、keymaster、devcfg、spuservice、qupfw、uefisecapp、imagefv、shrm、vm-bootsys_a/b、cpucp、featenabler、qweslicstore、cpucp_dtb、pvmfw、soccp_debug/dcd、xbl_ramdump、devinfo、toolsfv、logfs(vfat)、logdump 512M、storsec、uefivarstore、secdata、vm-persist(ext4)、mdcompress、connsec、tzsc、spunvm、xbl_sc_test_mode…）；
  - `sdf` 32M（5 分区）。
  - 说明：这些是原厂 Android/固件分区布局，Linux 只使用 sda；本轮只读查看，未动。
- SD 卡槽：`/sys/class/mmc_host/mmc0` 存在，driver `sdhci_msm`（`mmc@8804000`，dmesg `Got CD GPIO`）；`/dev/mmcblk*` 无、mmc0 无 card 子目录 → **卡槽存在但未插卡**。
- 根分区：`/dev/loop0p2` ext4 100.8G 用 9%（本轮未变）。

### 1.9 显示/GPU（I）
- `niri msg outputs`（NIRI_SOCKET=/run/user/1000/niri.wayland-1.693.sock，CLI 版本警告照旧）：
  - DSI-1 1080×1920@120Hz（也有 60Hz），physical 68×120mm，logical 0,0，size 1129×635，scale 1.7，transform 90°CCW；
  - DSI-2 1280×960@120Hz（也有 59.999），91×68mm，logical **0,676**，size 1280×960，scale 1，transform normal；
  - 两屏 connected，VRR not supported。
- 背光：`brightnessctl info` → `ae94000.dsi.0` Current 1842 (45%) Max 4095；`/sys/class/backlight/ae96000.dsi.0` 也有（max 3445，当前 1550=45%）。**用户态写权限问题见 P1-2**。
- LED：`blue:status` 0/511（trigger [none]）、`green:charging` **255/511（trigger [qcom-battmgr-bat-full]）**、`red:charging` 0/511（trigger [qcom-battmgr-bat-charging]）、`mmc0::` 0/255（trigger [mmc0]）→ 充电/满电 LED 由电池状态驱动，工作正常。
- DRM：card0；**card0-DP-1 disconnected**（无外接 DP）；DSI-1/DSI-2 connected；Writeback-1 unknown；renderD128；driver `/sys/bus/platform/drivers/msm_dpu`。
- GPU：mesa 1:26.3.1-3；`vulkaninfo --summary` **可运行**（Vulkan Instance 1.4.363，26 instance extensions；DISPLAY 未设自动跳过 surface）；glxinfo 存在但无 XWayland，未测 GL；devfreq `3d00000.gpu`。实际渲染/游戏性能未测。

### 1.10 电源/温度（J）
- 电池：`qcom-battmgr-bat` capacity **100%**、status **Full**、voltage_now 4,356,014 µV；`upower` 报 fully-charged 但 energy/energy-full/design 均 **0 Wh**（无容量/时长数据，P3 沿用 04）。
- 充电：`qcom-battmgr-usb online=1`；`ucsi-source-psy-pmic_glink.ucsi.01` status **Charging**；`voltage_max=0`/`current_max=0`（DPM 未给出协商值，实际按 PD 5V/3A 级）；`typec port0`：data_role=`host [device]`（当前 device，支持 host）、power_role=`source [sink]`（当前 sink）、power_operation_mode=usb_power_delivery、vconn_source=no；partner `number_of_alternate_modes`=0、`supported_accessory_modes`=none → **当前无 DP/配件模拟，DP alt 未测**。
- 无线充电：`qcom-battmgr-wls` type=Wireless，online=0（见 P1-5）。
- 温度：thermal_zone0..35，idle 下 28.0–37.4°C（zone0 aoss0 35.8）；风扇 `fan.sh status` 档位 0/7、0 RPM、auto（<48°C 停转，符合 fan-autod 逻辑）；`perf.sh status` 三簇 schedutil，max 1.84/2.40/2.80GHz（=balanced 默认）。
- 电源键行为 = poweroff（见 1.4）。

### 1.11 其它传感器（K）
- 指纹、NFC、环境光、接近传感器：**全系统无对应节点/驱动**（无 i2c 设备、无 input 设备、无 /sys/class 条目）。
- 摄像头：`/dev/video0`、`/dev/video1` 存在（81,0 / 81,1，root:video 0660），但 `/sys/class/video4linux/*/name` = `qcom-iris-decoder` / `qcom-iris-encoder`（硬解码/编码器）；`v4l2-ctl --list-devices` 空、`v4l2-ctl -d /dev/video0 --info`、`python3 os.open("/dev/video0")` 均返回 **ENOENT**，且失败时 dmesg 出现新的 iris 初始化轮次（`vpu30_p2.mbn -2` → `firmware download failed -2` → `core init failed`）→ **不是摄像头；且 iris 编解码器因缺固件不可用**。
- `/dev/media*` 无；camss 驱动未绑定（`/sys/bus/platform/drivers/` 只有 camcc-eliza 时钟等）；DTS 无 camera 节点 → **摄像头硬件不存在**（与手册一致）。

### 1.12 当前内核硬件级报错（L，本 boot）
`journalctl -b -p err` 107 行；其中硬件/驱动相关去重后：

| 报错 | 次数 | 判断 |
|------|------|------|
| `qcom-iris aa00000.video-codec: Direct firmware load for qcom/vpu/vpu30_p2.mbn failed with error -2`（+ firmware download failed / core init failed） | 启动 2 轮 + 打开 /dev/video0 时再触发 | 缺 vpu30_p2.mbn（06 D 已判：缺文件，非 IOMMU） |
| `thermal_sys: Failed to parse trip points for thermal-sensor@c229000 id=8/id=9` | 2 | 个别 zone 缺 trip 定义，不影响读数 |
| `qcom_pmic_glink pmic-glink: Failed to create device link (0x180) with supplier usb-sbu-mux / a600000.usb / 88e8000.phy` | 3 | Type-C/DP 依赖图未就绪，当前不影响充电 |
| `Bluetooth: hci0: command 0xfc00 tx timeout` / `Reading QCA version information failed (-110)` / `Frame reassembly failed (-84)` | 各 1（boot 2.6–2.7s） | 蓝牙固件启动早段噪声，之后控制器正常 |
| `faux_driver regulatory: Direct firmware load for regulatory.db failed` + `cfg80211: failed to load regulatory.db` | 2 | 缺 regulatory.db（已知，06 提及） |
| `qcom-apm gprsvc:service:2:1: CMD timeout for [1001021] opcode`、`failed to announce new service`、`failed while handling packet from 5:-2` | 各 1（boot 4–9s） | 音频 DSP APR/GPR 初始化噪声，之后音频正常 |
| `usb ...` 枚举失败 | **0** | 上 boot 的 `usb1-port1 Cannot enable` 未复现（当时是外部 USB-C 设备/线材） |

## 2. 总表（设备/子系统 | 存在? | 驱动状态 | 是否实测过 | 证据/缺口）

| 子系统 | 存在 | 驱动 | 实测过? | 证据/缺口 |
|--------|------|------|---------|-----------|
| 手柄 | 是 js0/event2 | rsinput（serdev MCU V02.13） | 能力位✔ 物理按键✘ | EV=b 无 FF；无 HAT/无 TL2/TR2 |
| 双触摸屏 | 是 event5/6（ft5452） | ok | 坐标范围✔ 点击✘ | 上 1080×1920、下 1280×960 |
| 振动马达 | 是 event7（aw86927） | ok（FF） | 能力✔ 触感✘ | FF_RUMBLE/PERIODIC/SQUARE |
| 耳机孔 | 是 event9（ALSA jack） | 有 SW 能力 | ✘（未插） | 无 ALSA jack 控件；SW 全 0 |
| 扬声器 | 是（wpctl sink 54） | ASoC+ES8326+aw88166 | ✘ 出声未测 | dmesg 无 amp 错误 |
| 麦克风 | 是（source 55/56） | ok | ✔ 采集 rc=0 | arecord hw:0,3 -c2；内容未验 |
| 电源/音量键 | 是 event0/1/3 | pmic/gpio-keys | ✘ 物理按 | logind power=poweroff |
| 霍尔盖 | 是 event4（SW_LID） | gpio-keys-lid | ✘（当前开盖） | logind 忽略 lid |
| WiFi | 是 wlan0 | ath12k_wifi7_ahb | 5GHz✔ 2.4G✘ | ch153 1170Mbps；scan 无权限 |
| 蓝牙 | 是 hci0 B0:06:EC:87:A5:A5 | bluez 5.88 powered | 控制器✔ 音频✘ | devices 空、无 bluez5 模块 |
| UFS | 是 sda..sdf（6 LUN） | ufshc ok | 布局✔ 健康✘ | 无 smartctl；ioerr_cnt=3 |
| SD 卡槽 | 是 mmc0（sdhci_msm CD GPIO） | ok | ✘ 未插卡 | 无 /dev/mmcblk* |
| 显示 | 是 DSI-1/2（DP-1 disconnected） | msm_dpu | 输出✔ DP-alt✘ | niri outputs / drm |
| 背光 | 是 ae94000/ae96000 | sysfs | 读✔ 写✘ | 644 root:root，无 udev 规则 |
| GPU | 是 adreno（3d00000.gpu） | msm/mesa 26.3.1 | vulkan✔ 渲染✘ | Vulkan 1.4.363；无 XWayland |
| 摄像头 | **否**（video0/1=iris） | — | 确认不存在 | iris 缺 vpu 固件打不开 |
| 无线充电 | 是（wls 节点） | power_supply | ✘ | online=0 |
| USB-C | 是（typec port0） | PD/UCSI | 角色✔ OTG/DP✘ | 当前 device+sink，partner altmodes 0 |
| LED | 是 blue/green/red/mmc0 | leds-gpio/qcom | 状态✔ | 绿=满电 255 |
| IMU | **未暴露** | 无（st_lsm6dsx 未加载） | ✘（无权限扫） | 无 iio/fastrpc/i2c 节点 |
| 温度 | 36 zones | thermal | ✔ 28–37.4°C | thermal_zone0..35 |
| 风扇 | 是 pwm-fan（cooling3 max7） | fan-auto | 状态✔ 实际转✘ | pwm 0、0 RPM、auto |
| 电池/充电 | 是 battmgr | power_supply/UCSI | ✔ 100% Full 4.356V | 无容量 Wh；无线充✘ |
| 指纹/NFC/ALS/接近 | **无** | — | — | 全系统无节点 |

## 3. 「从未验证过的硬件项」按重要性排序（≤15，每条给最省事验证法）

1. **手柄按键/摇杆/扳机全通**：用户跑 `evtest /dev/input/event2`，逐个按 A/B/X/Y、十字、L1/R1、Select/Start/Mode、摇杆四周+扳机到底；看 BTN_*/ABS_* 是否齐、摇杆回中是否≈0、扳机 0→1491。
2. **手柄振动（独立马达）**：`evtest /dev/input/event7` → 选 FF_RUMBLE/FF_SQUARE 触发；确认游戏内振动需应用层映射到 event7（手柄本身无 FF）。
3. **3.5mm 耳机孔**：插耳机 → `evtest /dev/input/event9` 看 SW_HEADPHONE_INSERT/MIC_INSERT 变 1；`wpctl status` 看 Sink 是否从 Speaker(54) 切到 Headphones(53)；拔掉复原。
4. **麦克风录音内容**：`arecord -D hw:0,3 -c 2 -f S16_LE -r 48000 -d 3 /tmp/mic.wav` 再播回（通路已 rc=0，只差内容/增益）。
5. **扬声器出声/音量**：`wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.5;` 播 wav；确认 Speaker(54) 出声、无破音（dmesg 无 amp 错误）。
6. **2.4GHz WiFi**：`sudo nmcli dev wifi rescan; nmcli dev wifi` 或连 2.4G AP；当前 5GHz ch153 1170Mbps 已实测。
7. **蓝牙音频**：配对蓝牙耳机 → 看 `wpctl status` 是否出现 BT sink；当前无配对设备、PipeWire 未加载 bluez5 模块（`pactl list modules short | grep bluez` 空）。
8. **USB-C OTG / Host**：插 U 盘/键鼠 → `lsusb`/`ls /sys/bus/usb/devices`，并看 `cat /sys/class/typec/port0/data_role` 是否变 host。
9. **USB-C DP alt / 外接屏**：接 USB-C→HDMI 屏 → 看 `cat /sys/class/drm/card0-DP-1/status` 与 `niri msg outputs`。
10. **SD 卡槽**：插卡 → 看 `/dev/mmcblk*` 与 `dmesg | grep mmc`。
11. **无线充电**：放无线充电板 → `cat /sys/class/power_supply/qcom-battmgr-wls/online` =1、看 `qcom-battmgr-bat` 电流。
12. **霍尔盖**：合盖 → `evtest /dev/input/event4` 看 SW_LID=1（当前 logind 配置忽略 lid，屏幕不会灭，属既定设计）。
13. **IMU**：加 i2c 组或 `sudo i2cdetect -y 0..4` 查 0x6a/0x6b；若不在 AP i2c，需 ADSP SSC/fastrpc 方案（06-runtime E）。
14. **UFS 健康**：无 smartctl；可 `cat /sys/block/sda/device/ioerr_cnt`（现 0x3）观察增长；寿命需 `ufs-utils`/厂商工具（当前无）。
15. **亮度键 F5/F6**：按 F5/F6 看背光是否变化；当前预计失败（P1-2），修 udev 背光规则后再测。

> 另：**摄像头**已确认不存在（video0/1=iris 编解码器，且因缺 vpu30_p2.mbn 打不开）；**指纹/NFC/ALS/接近**确认无硬件。

## 4. 本轮新发现/与旧文档相关的差异

1. **`/dev/video0` 打开返回 ENOENT，不是权限问题**：节点在（81,0，root:video 0660），`/sys/class/video4linux/video0/name` 可读=`qcom-iris-decoder`，但 `v4l2-ctl --info`、`python os.open` 都 ENOENT；每次尝试打开 dmesg 就多一轮 iris 固件初始化（`vpu30_p2.mbn -2`）→ 证明是 iris 驱动因缺固件无法完成 core init（06 D 结论在真机上的直接表现），且 video 节点对用户态不可用。
2. **UFS 不止 sda**：sdb/sdc 20M（xbl A/B）、sdd 32M（cdt/ddr）、sde 4G（Android 固件 A/B、79 分区）、sdf 32M；04-device 当时只记 sda，建议手册 §1.1 补全（这些分区含原厂镜像，未动）。
3. **06-runtime 的修复已落地并生效**：dms 多了 `/etc/systemd/user/dms.service.d/10-duo-restart.conf`（ExecStartPre 等 wayland socket ≤5s、Restart=on-failure RestartSec=2）；本 boot dms NRestarts=1、**无 SIGABRT**（16:23:45 正常启动，`Loaded 2 outputs`、Connected API v40）。gamepad udev 规则 15:19 已加（ID_INPUT_JOYSTICK=1）。
4. **brightnessctl 已装但仍不能用**（新发现，见 P1-2）：`brightnessctl info` 能读 45%/4095，但 sysfs 644 root:root 且 `/usr/lib/udev/rules.d` 无 backlight 规则 → 非 root 写仍 EACCES；修 udev 规则或改用 logind/polkit 才能让 F5/F6 生效。
5. **麦克风通路本轮首次实测成功**（04 记为「无法验证」）：`arecord -D hw:0,3 -c 2 … /dev/null` rc=0；注意该 PCM 固定 2ch，`-c 1` 会报 `Channels count non available`。
6. **手柄 DEVLINKS 仍有 `...-event-mouse` 残留**（修复规则只改 ID_INPUT_JOYSTICK），libinput 不会把 event2 当指针；若后续发现光标异常可再清 DEVLINKS。
7. 手柄能力与手册相符但更精确：摇杆 **±1408**、扳机 **0..1491**、无 HAT、无 TL2/TR2、**无 EV_FF**；十字键是 BTN_DPAD_*（写游戏配置时需注意）。
8. 大屏/小屏坐标：上屏触摸 1080×1920、下屏 1280×960，与显示模式一致（niri config scale 1.7/1.0）。

## 5. 复核命令速查（全部只读）

```sh
ssh rpduo 'cat /proc/bus/input/devices'                    # 输入设备枚举
ssh rpduo 'evemu-describe /dev/input/event2'               # 手柄能力位/轴范围
ssh rpduo 'evtest /dev/input/event7'                       # 振动 FF 测试（用户手动）
ssh rpduo 'i2cdetect -l; ls /sys/bus/i2c/devices/'         # i2c 总线/绑定设备（扫描需 root/i2c 组）
ssh rpduo 'ls /sys/bus/iio/devices /dev/iio* 2>&1; lsmod | grep -i lsm6'   # IMU 暴露
ssh rpduo 'niri msg outputs'                               # 需 NIRI_SOCKET（本机 /run/user/1000/niri.wayland-1.693.sock）
ssh rpduo 'vulkaninfo --summary'                           # GPU（无 DISPLAY 只列实例）
ssh rpduo 'arecord -D hw:0,3 -c 2 -f S16_LE -r 48000 -d 1 /dev/null; echo rc=$?'   # 麦克风通路
ssh rpduo 'wpctl status'                                   # sink/source 与音量
ssh rpduo 'cat /sys/class/power_supply/{qcom-battmgr-bat,qcom-battmgr-usb,qcom-battmgr-wls}/online 2>/dev/null'
ssh rpduo 'cat /sys/block/sda/device/{model,rev,ioerr_cnt,iotmo_cnt}'      # UFS 基本信息/错误计数
ssh rpduo 'stat -c "%a %U:%G" /sys/class/backlight/*/brightness'          # 亮度写权限
ssh rpduo 'journalctl -b -p err --no-pager | wc -l; systemctl --failed'    # 本 boot 错误/失败单元
```

> 无法验证/缺权限：`sudo -n` 不可用；`i2cdetect` 扫描、`nmcli rescan`（2.4G）、UFS 健康（smartctl）、DP alt/OTG、耳机/盖子/按键/振动实际动作，均需用户侧物理操作或 root。


---

## 附：Lead 现场实测补记（2026-11-26 16:39–16:45）

| 本报告项 | 原判定 | 实测结果 |
|---|---|---|
| P1-3 IMU | 未暴露/无法确认是否在 AP i2c | **定案**：用户 `sudo usermod -aG i2c brejce` 后全扫 `i2c-0..4`（`i2cdetect -y`），除既有绑定 UU（`i2c-2` 0x5a aw86927；`i2c-3` 0x34/0x35 aw88166）外**无 0x6a/0x6b**；`i2c-5` 是 `dpu_dp_aux`（DP AUX 通道，非传感器）。结合 DTS 无节点、无 IIO、无 fastrpc → 只能移植 fastrpc+SSC |
| 手柄 | 「未测：按键映射全通、摇杆范围/死区」 | **全通**：`gamepad-watch.py` 实测 A/B/X/Y、L1/R1、十字四向（0x220–0x223=`BTN_DPAD_*`）、Start/Select/Home、0x116=`BTN_BACK` 全部按下+松开；轴峰值 X/Y/RX/RY=1408（满量程）、Z=1258、RZ=1290。确认无独立 L2/R2 键、本体无 EV_FF |
| P1-1 手柄 FF | 无 EV_FF，振动走 event7 | 复核成立；aw86927 才是振动源 |
| P1-4 耳机孔 | amixer 无 Jack 控件 | **更正**：amixer 的 CARD iface 里有 `Headphone Jack`(numid=54) 与 `Mic Jack`(numid=53)（默认 `amixer` 只列 MIXER iface，故漏看）；当前均 off。用户 2026-11-26 表示暂无耳机可测 → 标「不测」 |
| P1-2 亮度 | 需 udev 规则 | 复核成立：`/sys/class/backlight/*/brightness` = `644 root:root`，无 backlight 规则；修法已写入手册 §6 |
| 霍尔/合盖 | 已记录 4 条 Lid 事件 | 复核成立（`gpio-keys-lid`；`HandleLidSwitch=ignore` 设计如此） |
| UFS 健康 | 建议读 health_descriptor | 已读：`life_time_estimation_a,b = 0x01`、`eol_info=0x01`、`critical_health=0` → 很健康；`/sys/block/sda/device/life_time` 不存在（UFS 用 health_descriptor） |
| 风扇 | 未测负载 | 用户确认编译满载会自动升档；idle `fan=0 pwm=0`、41–43 °C，自动档正常 |
