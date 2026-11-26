# 04 · 真机状态审核（device-auditor）

- **审核对象**：Retroid Pocket Duo（eliza / Q7790 / SM7750，8GB/128GB），Arch Linux ARM，kernel **7.3.0**（`#10`，2026-11-25 22:56 CST 构建，clang 23.1.5）
- **审核时间**：2026-11-26 10:47–11:02 CST（本 boot 约 08:58 起，uptime ~2h）
- **审核方式**：`ssh rpduo`（brejce@192.168.110.250）**全程只读**；未执行任何 systemctl 起停、设备/家目录写入、显示/风扇/性能/混音变更
- **依据文档**：`/home/brejce/Project/rpduo-linux/手册.md`（784 行，mtime 11-26 10:44）
- **一句话结论**：系统当前可用——`systemctl --failed` 为 0、磁盘/内存无压力，双屏/触摸/键盘/音频资源/蓝牙/WiFi/电源策略实测成立；问题集中在：**① ly 的 F5/F6 背光键实际不可用（brightnessctl 未安装）② dms/quickshell 反复崩溃（本 boot 已重启 5 次）③ 手册有 7 处状态漂移/自相矛盾（含 §4.16 的 y=636 与 §4.4 的 DHCP 过期描述）④ USB hub 枚举失败噪声。**

---

## 0. 总评判

| 级别 | 数量 | 摘要 |
|---|---|---|
| P0 挡用 | 0 | 无：能开机、能 SSH、能自动登录 Niri Duo、双屏正常、无 failed unit |
| P1 严重 | 0 | 无 |
| P2 功能/文档实质问题 | 5 | ly F5/F6 背光键坏（brightnessctl 缺失）；dms/quickshell 崩溃重启；手册 §4.16 布局数字自相矛盾（636 vs 676）；手册 §4.4 网络现状过期（称 DHCP，实为静态 .250）；仓库 `scripts/cursor-home.py` 落后设备修复版 |
| P3 文档漂移/卫生/噪声 | 17 | 根分区 4%→9%；zram zstd→lzo-rle；ly animation=none→dur_file；§1.1 分区标签不符；§6 backlight 失败条目已过时；两份 dms 二进制；niri CLI 版本警告；USB hub 枚举失败 ×10；蓝牙 QCA 版本超时 ×2；thermal_sys 缺属性 ×2；gprsvc CMD 超时 ×1；电池 energy=0Wh；i2c 数量与手册不符；bluetoothd HFP 噪声等——详见 §2 |

---

## 1. 核对表（声明 → 实测 → 结论）

> 结论图例：✅ 符合 ｜ ⚠️ 部分符合/有漂移 ｜ ❌ 不符 ｜ ❓ 无法验证（只读或权限）

### 1.1 内核与启动（任务项 1）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 1.1 | kernel 7.3.0（社区内核+自编） | `uname -a` → `Linux rpduo 7.3.0 #10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026 aarch64`，clang 23.1.5；dmesg 是自编构建 | ✅ |
| 1.2 | §3.1 cmdline 四参数 `fbcon=rotate:3 video=DSI-2:d loglevel=1 usbcore.autosuspend=-1 root=PARTLABEL=archroot` | `/proc/cmdline` = `usbcore.autosuspend=-1 fbcon=rotate:3 video=DSI-2:d root=PARTLABEL=archroot rootwait rw loglevel=1 console=tty0 allow_mismatched_32bit_el0 vt.default_utf8=1`（四个参数全在） | ⚠️ 四参数符合；多出 `vt.default_utf8=1` 未记录，顺序不同（无影响） |

### 1.2 存储（任务项 2）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 2.1 | 根分区 100.8 GB，**用 4%** | `findmnt /` → `/dev/loop0p2 ext4 100.8G`，used 8.9G / avail 91.9G，**USE% 9%**；`df -h /` 101G 9% | ❌ 已漂移（4%→9%） |
| 2.2 | loop0 = sda17 内嵌 GPT；p1 256MiB vfat BOOT、p2 102.5GiB ext4 archroot | `lsblk`：loop0 102.7G→p1 256M vfat BOOT、p2 102.5G ext4 archroot；loop0 sectors=215459480，p1=524288（256MiB ✓） | ✅ |
| 2.3 | 内核对 sda17 报 4096、GPT 按 512 写，故内核/lsblk 看不到子分区 | `lsblk`：sda 115G、sda17 102.7G **无子分区**；`/sys/class/block/loop0/queue/logical_block_size`=512，sda=4096 | ✅ |
| 2.4 | §1.1 原厂分区：sda1..4 = xbl/xbl_config 等 | `lsblk -o NAME,SIZE,PARTLABEL /dev/sda`：sda1 `nvdata1`、sda2 `nvdata2`、sda3 `reserve1`、sda4 `reserve2`；sda5 persist 32M、sda11 misc 1M、sda12 metadata 64M f2fs、sda15 super 12G、sda16 rawdump 100M、sda17 userdata 102.7G（其余 17 个分区亦见 lsblk） | ❌ PARTLABEL 与手册不符（手册为示意，实际标签是 nvdata/reserve） |
| 2.5 | §2.3 GPT 备份在 `/root/gpt-backup-*`、§3.2 ESP 内容（loader/entries/arch.conf 等） | 无 root（sudo 需密码），ESP `/dev/loop0p1`（root:disk 0660）未挂载；`/boot` 只是 rootfs 目录（721MB 可用，仅 Image.gz/rpduo.dtb/.bak，**无 initramfs**，非 ESP） | ❓ 无法验证（需 root；建议下次带 sudo 或用救援环境核对） |

### 1.3 会话（任务项 3）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 3.1 | `ly@tty1` enabled+active 自动登录 `Niri Duo`；`getty@tty2` enabled；`getty@tty1` disabled | `systemctl`/`is-enabled`：ly@tty1 **enabled+active(running)**、getty@tty2 **enabled+active(running)**、getty@tty1 **disabled+inactive(dead)**；`ly@tty2` 存在但 disabled（手册未提）；`display-manager.service` not-found（ly 未注册，不影响）；`/etc/ly/config.ini`：auto_login_user=brejce、auto_login_session="Niri Duo" | ✅（另：ly@tty2 disabled 属未记录项） |
| 3.2 | /usr/local/bin/niri-duo 已部署，会话 stderr 进 /tmp/niri-debug.log | `stat`：niri-duo **161277696 B（161MB）** mtime 11-26 10:21:40；niri-duo-session 143B（`export RUST_LOG=niri=debug`；`exec /usr/local/bin/niri-duo -c …/config-duo.kdl --session 2>>/tmp/niri-debug.log`）；`/usr/share/wayland-sessions/niri-duo.desktop` 存在（Name=Niri Duo）；进程 pid 19326 带 `-c …/config-duo.kdl --session` | ✅ |
| 3.3 | config.kdl 与 config-duo.kdl 全部差异 = `touch { device-map … }` + `block-pointer`；回退版 `niri validate` 通过 | `diff config.kdl config-duo.kdl` 仅 2 个 hunk；config.kdl 中 `block-pointer|device-map` 计数 0，config-duo 计数 3；`niri validate -c config.kdl` → **`config is valid`** | ✅ |
| 3.4 | §4.7「黑洞主题已关：animation = none」 | `/etc/ly/config.ini`（mtime 11-26 09:41，晚于手册）：`animation = dur_file`、animation_frame_delay=60、animation_timeout_sec=60、`bg = 0x00000000`、blank_box=true | ❌ 配置已变（dur_file ≠ none）；手册未跟上 |
| 3.5 | §4.7 dsi2-on ordering cycle 已修（After=sysinit，不 After=multi-user） | `/etc/systemd/system/dsi2-on.service`：`After=sysinit.target`、`Before=ly@tty1 ly@tty2 display-manager`，无 After=multi-user；`systemctl status dsi2-on` = active (exited) since 11-25 23:29 | ✅ |

### 1.4 显示（任务项 4）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 4.1 | DSI-1 上屏 scale 1.7、transform normal(90°CCW 由面板方向叠加)、位置 (0,0) | `NIRI_SOCKET=… niri msg outputs`：DSI-1 1080x1920@120Hz，68x120mm，Logical position **0,0**，size 1129x635，Scale **1.7**，Transform **90° counter-clockwise** | ✅ |
| 4.2 | DSI-2 下屏 scale 1.0、位置 **(0,676)**（§4.16 正文/changelog） | niri msg outputs：DSI-2 1280x960@120Hz，91x68mm，Logical position **0,676**，size 1280x960，Scale 1.0，Transform normal；config-duo.kdl 第 680 行 `position x=0 y=676` | ✅ 实测 676；**但 §4.16 表格与代码块仍写 636** → 手册自相矛盾（见 §2-P2-3） |
| 4.3 | config-duo 含 `block-pointer`、`touch { device-map … }`、input 内 `warp-mouse-to-focus` | `grep`：config-duo 中 `block-pointer`/`device-map` 共 3 处；第 11 行 input 块内 `warp-mouse-to-focus`；config.kdl 无新语法 | ✅ |
| 4.4 | 缝隙方案生效：指针进 DSI-2 会被 clamp，贴上屏底边停住 | `/tmp/niri-debug.log`（21 行，root:root 0666，无 ERROR/WARN）有 `pointer would enter a block-pointer output, clamping prev={x:0,y:629.6657…} next={x:0,y:709.6657…}` | ✅（日志为 10:39 注入测试留下） |
| 4.5 | dms 在跑；bar 只在上屏（`barConfigs[0].screenPreferences=["DSI-1"]`） | 用户单元 dms.service active(running) since 10:21:49，Main PID 19384；`settings.json` Main Bar `screenPreferences: ["DSI-1"]`，`showOnLastDisplay: true`；另有 dockConfigs（enabled:false，screenPreferences:["all"]，无影响） | ✅（showOnLastDisplay=true 意味着 DSI-1 不在时会落到别的屏，不是绝对"只上屏"） |
| 4.6 | 故意不 include `dms/outputs.kdl`（会把 transform 写坏） | config-duo include 列表 = colors/layout/alttab/binds/cursor/input/windowrules/wpblur，**无 outputs.kdl**；但该文件仍存旧值 DSI-1 scale 1.69921875、DSI-2 y=**636**（未 include，故无效） | ✅ 不 include；但陈旧文件未清理（P3） |
| 4.7 | 背光 45%；ly F5/F6 可调 | `/sys/class/backlight/ae94000.dsi.0`=1842/4095=45.0%，`ae96000.dsi.0`=1550/3445=45.0%；但 `/etc/ly/config.ini` 的 F5/F6 调用 `/usr/bin/brightnessctl`，**该文件/包不存在**（`pacman -Q brightnessctl` → not found） | ⚠️ 45% 符合；**F5/F6 实际不可用**（P2-1） |
| 4.8 | 当前焦点输出（参考） | `niri msg focused-output` → **DSI-2**（workspaces：DSI-1 1 个、DSI-2 1 个） | 说明：多输出默认每屏一个工作区，当前焦点在下屏，非故障；手册未写此行为 |

### 1.5 duopad（任务项 5）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 5.1 | duopad 进程 + 用户服务自启，`Restart=always` drop-in | 进程 `~/duopad --output DSI-2`（pid 21388，10:39:37 起）；`systemctl --user status duopad` active(enabled) since 10:39:37；主单元 `PartOf=graphical-session.target`、`Restart=on-failure`；drop-in `20-restart.conf`：`Restart=always`、`RestartSec=2`；日志 `duopad: 独占触摸 /dev/input/event6（bottom_touchscreen）` | ✅ |
| 5.2 | /dev/uinput 0660 root:input、udev 规则、用户 input 组 | `ls -l /dev/uinput` → `crw-rw---- root input 0660`；`/etc/udev/rules.d/99-duopad-uinput.rules` = `KERNEL=="uinput", SUBSYSTEM=="misc", GROUP="input", MODE="0660"`；`/etc/modules-load.d/uinput.conf`=uinput；`id brejce` 含 input(992) | ✅ |
| 5.3 | uinput 单设备：全量 EV_KEY + REL_X/Y/WHEEL/HWHEEL + 鼠标三键 | `/proc/bus/input/devices`：`Name="duopad virtual input"`（input52，Handlers=sysrq rfkill kbd event9，`B: EV=7`，KEY=全量 256 位，`B: REL=143`） | ✅ |
| 5.4 | layer-shell OVERLAY / keyboard_interactivity NONE / 钉 DSI-2（行为） | 只读无法内省 layer 属性；进程存在且 duopad.service 正常，`dms ipc call plugins list` → `duopadToggle [loaded]` | ⚠️ 间接符合；实际交互（手势/滚轮/三指/长按）本次无法验证（手册 §6 亦标"未验证"） |

### 1.6 音频（任务项 6）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 6.1 | card 0 存在，4 个 PCM，路由控件可用 | `/proc/asound/cards` → `0 [ELIZA-RetroidPock]: … ELIZA-RetroidPocket-I2S`；`/proc/asound/pcm` 4 个：00-00 MultiMedia1 Playback、00-01 MultiMedia2 Playback、00-02 MultiMedia3 Capture、00-03 MultiMedia4 Capture（aplay -l 2 个播放、arecord -l 2 个采集）；amixer 75 控件含 `PRIMARY_MI2S_RX Audio Mixer MultiMedia1`、`QUATERNARY_MI2S_RX Audio Mixer MultiMedia2`、`MultiMedia3 Mixer QUATERNARY_MI2S_TX`、`MultiMedia4 Mixer VA_CODEC_DMA_TX_0`、VA_DEC0/1/2 | ✅ |
| 6.2 | tplg 是 32 位自编版，sha256 `65a3b98a…` | `/usr/lib/firmware/qcom/eliza/ELIZA-RetroidPocket-I2S-tplg.bin` 21664B，sha256 = **65a3b98a22ad2f2299da5bf1aa5dfa772d8b28db9c4519262714f6c1d9567308**（完全一致；同目录另有 .bak-s16） | ✅ |
| 6.3 | /etc/asound.conf 用 plug 把 S16 转 32（hw:0,0） | 文件内容：`pcm.!default { type plug; slave.pcm "hw:0,0" }`、`ctl.!default { type hw; card 0 }` | ✅ |
| 6.4 | 验证：speaker-test 出声且 `dmesg | grep aw88166` 零报错 | `dmesg | grep -i aw88166` 计数 **0**；dmesg 中 audio/asoc/q6/apr/snd/adsp/lpass/aw88/es8326 + fail/error/timeout/invalid **无输出**；wpctl Sinks：*54 Speaker playback（vol 0.57, ES8326/AW88166 链路）、53 Headphones playback | ✅ 零报错；**实际出声本次只读无法复测**（禁止播放） |
| 6.5 | UCM 已装（HiFi/Speaker/Headphones/Mic） | `/usr/share/alsa/ucm2/RetroidPocket/ELIZA/{ELIZA-RetroidPocket-I2S.conf(624B),HiFi.conf(2291B)}`，`conf.d/eliza/ELIZA-RetroidPocket-I2S.conf` 为真 symlink；HiFi.conf：Speaker hw:0,0、Headphones hw:0,1、Headset Capture hw:0,2、Mic Capture **hw:0,3**、VA_DEC0/1 Volume **80** | ✅ |

### 1.7 麦克风（任务项 7）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 7.1 | 两条采集链路 hw:0,3（板载 DMIC）、hw:0,2（ES8326 耳机麦），UCM 在 | `/dev/snd`：controlC0、pcmC0D0p、pcmC0D1p、**pcmC0D2c、pcmC0D3c**、seq、timer（root:audio 0660）；arecord -l → 2 个 capture；UCM Mic Playback/Capture 映射同上；wpctl Source *55 On-board digital microphones（vol 0.83）、56 Headset microphone | ✅ 资源/映射符合；实际录音本次只读无法复测 |

### 1.8 蓝牙（任务项 8）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 8.1 | btmgmt → Index list 1 item；bluetoothctl 有 Controller 且 Powered；BD `B0:06:EC:87:A5:A5` | `btmgmt info` → `Index list with 1 item`；hci0 addr **B0:06:EC:87:A5:A5**，version 14 manuf 29，settings 含 powered/bondable/ssp/le/secure-conn/wide-band-speech；name rpduo；`bluetoothctl list` → Controller B0:06:EC:87:A5:A5 rpduo [default]；rfkill：hci0/phy0 Soft+Hard blocked=no；bluetooth.service active+enabled | ✅ |
| 8.2 | —（手册未写）| `hciconfig` **不存在**（bluez-utils 未装全，只能用 btmgmt/bluetoothctl 查）；dmesg 启动早段 `Bluetooth: hci0: command 0xfc00 tx timeout` ×2、`Reading QCA version information failed (-110)` ×2（t≈2.65/4.80s，之后恢复可用） | ⚠️ 功能符合；有 P3 固件版本读取超时 |

### 1.9 网络（任务项 9）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 9.1 | WiFi 固定 IP 192.168.110.250，MAC 不随机化 | `ip -4`：wlan0 **192.168.110.250/24**；`ip route`：`default via 192.168.110.1 dev wlan0 proto static metric 600`；nmcli `欣怡民宿`：ipv4.method=**manual**、addresses 192.168.110.250/24、gateway 192.168.110.1、dns 192.168.110.1,223.5.5.5、802-11-wireless.mac-address-randomization=**never** | ✅ |
| 9.2 | §4.4「IP 现状（2026-11-25）：静态配置在排查中被删除，现走 DHCP（拿到 .62）」 | 实测已是静态 `.250`（见上）；该段文字过期，与 §0/§0.1 的"固定 IP"矛盾 | ❌ 文档漂移（P2-4） |
| 9.3 | SSH 免密可连（证明） | sshd 22 LISTEN（0.0.0.0/::）、sshd active+enabled；本报告全部命令即通过 `ssh rpduo` 执行成功 | ✅ |
| 9.4 | —（手册未写）| 另存在 profile `rpduo-hotspot`；p2p-dev-wlan0 disconnected；dmesg wlan0/p2p 各 1 条 `nl80211: … multicast RX registrations are not supported` | 说明性 |

### 1.10 电源/时间（任务项 10）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 10.1 | 四个 sleep/hibernate target 已 mask | `systemctl is-enabled`：sleep/suspend/hibernate/hybrid-sleep 全 **masked**、inactive | ✅ |
| 10.2 | logind drop-in：HandleLidSwitch/ExternalPower ignore、SuspendKey ignore、PowerKey poweroff | `/etc/systemd/logind.conf.d/10-no-suspend.conf` 实测还含 `HandleLidSwitchDocked=ignore`、`HandleHibernateKey=ignore`（手册只列 4 行，实际 6 行） | ✅ 功能符合；手册少写 2 行 |
| 10.3 | chrony 为实际方案，timesyncd 不用 | `chrony` 单元 not-found，但 **chronyd.service active+enabled**；`chronyc tracking` 正常（Ref 203.107.6.88 stratum 3，offset -0.000844s）；`systemd-timesyncd` inactive+disabled | ✅ |
| 10.4 | fake-hwclock 开机恢复上次时间；hwclock --systohc 必然失败（SuccessExitStatus=1） | fake-hwclock.service active+enabled，drop-in `10-ignore-rtc.conf`；脚本状态文件=脚本自身 mtime（无 /var/lib/fake-hwclock 正常）；journal 有 `Restoring saved system time` → 恢复为 11-25 23:29:28；同时 `hwclock: ioctl(RTC_SET_TIME) … failed: No such device` | ✅ |
| 10.5 | RTC 只读、值为 1970 | `/sys/class/rtc/rtc0`：name=rtc-pm8xxx、date **1970-01-01**、since_epoch=78767；`hwclock -r` 非 root 报 Cannot access（/dev/rtc0 root:clock 0660，权限所致，非 RTC 故障）；timedatectl：RTC 1970-01-01 21:51、System clock synchronized yes、NTP active、TZ Asia/Shanghai | ✅ |

### 1.11 风扇/性能（任务项 11）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 11.1 | pwm-fan 7 档、平时不转（无 trip）；fan-auto 每 5 秒按温度自动 | `hwmon35` pwmfan：pwm1=**0**、fan1_input=**0**；cooling_device3 type=pwm-fan cur=0 **max=7**；fan-auto.service active+enabled（ExecStart=/usr/local/bin/fan-autod，Restart=always）；脚本阈值 <48→0 / 48-56→1 / 56-64→3 / 64-72→5 / >72→7，每 5s；当前最高温 46.1℃ → 档位 0，逻辑自洽 | ✅ |
| 11.2 | `fan.sh 7`=7243 RPM、`fan.sh 3`=3401 RPM 等 | 只读纪律禁止切档；`fan.sh status` → `档位: 0/7 转速: 0 RPM pwm: 0 / 模式: auto(默认)` | ❓ 数字无法复测（需非只读操作） |
| 11.3 | perf.sh 三档；当前 balanced（三簇 1.84/2.40/2.80GHz，schedutil） | `perf.sh status` → policy0/3/7 gov 全 **schedutil**，max=**1843200/2400000/2803200**，cur≈1497600/1824000/1766400；脚本五分支齐全（eco/balanced/performance/status） | ✅ |

### 1.12 电池/内存（任务项 12）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 12.1 | battery sysfs 正常；装 upower 后 dms 电池显示正常 | upower 1.91.5-1 active+enabled；battery：percentage **100%**、state **fully-charged**、voltage 4.35776V、temp 33℃；sysfs qcom-battmgr-bat：capacity=100、status=Full、voltage_now=4357960、current_now=-5127；**但 energy=0 Wh、energy-full=0 Wh、energy-full-design=0 Wh** | ⚠️ 百分比正常，容量/剩余时间不可用（P3） |
| 12.2 | 内存 8GB；zram swap 3.5G（**zstd**） | `free -h`：total 7.0Gi、used 1.4Gi、buff/cache 4.6Gi、available 5.6Gi；zram0 3.5G；`/sys/block/zram0/comp_algorithm` = **`[lzo-rle] lzo`**（无 zstd）；journal `zram_generator::setup: Warning: algorithm "zstd" not recognised`；`/etc/systemd/zram-generator.conf` 仍写 zstd | ❌ 实际 lzo-rle（配置被内核拒绝；swap 功能正常） |

### 1.13 GPU/显示驱动（任务项 13）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 13.1 | iris 视频硬解不可用：内核要 vpu30_p2.mbn、Eliza 用 vpu33_p2_s7，`core init failed` | dmesg：`qcom-iris aa00000.video-codec: Direct firmware load for qcom/vpu/vpu30_p2.mbn failed with error -2` / `firmware download failed -2` / `core init failed`，三条各 **38 次**；`/dev/video0`=qcom-iris-decoder、`/dev/video1`=qcom-iris-encoder（非摄像头） | ✅ 与手册一致 |
| 13.2 | msm/adreno/zap 正常 | `dmesg | grep -iE "msm|adreno|zap"` 无 failed/error 类输出；GPU devfreq cooling_device4 存在 | ✅ |

### 1.14 系统健康（任务项 14）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 14.1 | （隐含）无 failed units | `systemctl --failed` = **0 loaded units**；`systemctl --user --failed` = **0 loaded units** | ✅ |
| 14.2 | §6「低：systemd-backlight@ae96000.dsi.0 失败」 | `is-enabled`：`systemd-backlight@backlight:ae94000.dsi.0` 与 `ae96000.dsi.0` **均为 masked**（inactive dead），不是 failed | ❌ 已知问题条目已过时（P3） |
| 14.3 | —（未写）| journal `-b -p err` 共 **185 行**（kernel 143、bluetoothd 12、wpa_supplicant 2、systemd-coredump 1、sudo 2 等）；dmesg 中 fail/error/timeout/unable/cannot/invalid/warn 共 **146 行**；Top 去重见 §4 | — |
| 14.4 | —（未写）| `/var/log` 330M（几乎全是 journal）；`pacman -Qu` **4** 个待更新（cryptsetup 2.8.8→2.8.9、flex、kmod、pacman-mirrorlist）；`pacman -Qkk`：niri 27 文件 0 altered、alsa-ucm-conf 1179 文件 0 altered、upower 115 文件 0 altered、ly 46 文件 0 altered（仅 /etc/ly/config.ini 属配置改动） | 说明性 |
| 14.5 | —（未写）| **dms/quickshell 稳定性**：dms.service NRestarts=**5**（本 boot：09:43:33 exit 1 → 09:43:35 exit **134/SIGABRT** → 09:44:36 exit 1 → 10:09:33 exit 1 → 10:21:41 exit 1，每次均自动拉起）；`coredumpctl list` 中 /usr/bin/quickshell SIGABRT 共 **10 次**（11-25 22:28 连续 5 次 + 11-26 09:43 等）；journal `Failed to start Dux Modular Shell (DMS)`、`Process 13201 (qs) … dumped core`；当前 active(running) 37 分钟，Memory 549.7M(peak 600M)、68 tasks | ❌ 手册未记（P2-2） |

### 1.15 缺口确认（任务项 15）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 15.1 | 中文输入未接：fcitx5 未装 | `which fcitx5` 无、`pacman -Q fcitx5` 无、`/usr/share/fcitx5` 不存在 | ✅ |
| 15.2 | IMU 不在 AP i2c：「AP 的 6 条 i2c 都没有 0x6A/0x6B」 | `/dev/i2c-0..5`；`i2cdetect -l`：i2c-0..4 = **Geni-I2C（5 条）+ i2c-5 = dpu_dp_aux**。通用 i2c 实为 5 条（第 6 条是 DP AUX）；只读不能 `i2cdetect` 扫地址（会写总线） | ⚠️ 数量描述不符；结论"IMU 挂 SSC"本次无扫描证据 → **无法完全验证** |
| 15.3 | 摄像头不存在；/dev/video0/1 是编解码节点 | `/sys/class/video4linux/video0/name`=qcom-iris-decoder、video1=qcom-iris-encoder；dmesg 无 camss/camera probe（仅 reserved mem）；无 /dev/media* | ✅ |
| 15.4 | —（未写）| `v4l2-ctl`（1.32.0）`--list-devices` 实测**输出为空**（可疑，但 sysfs 名字已说明是 iris 节点；不影响"无摄像头"结论） | 说明性 |

### 1.16 温度（任务项 16）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 16.1 | —（手册未给全表）| `/sys/class/thermal/thermal_zone*/temp`：36 个 zone，min **32.0℃**、max **46.1℃**、avg **43.5℃**（cpuss0 46.1、cpu7-top 46.1、cpu0/1/2 46.5/46.1/46.1 等）；dmesg 有 2 个 sensor 缺温度属性：`thermal_sys: missing temperature property` ×2、`Failed to parse trip points for thermal-sensor@c229000 id=8/9` ×2 | ✅ 运行温度正常；2 条 P3 噪声 |

### 1.17 其它章节抽查（§2/§4/§5/§9）

| # | 手册声明 | 实测 | 结论 |
|---|---|---|---|
| 17.1 | §4.2 tty 字体 maple-16x32 | `/etc/vconsole.conf` = `FONT=maple-16x32`；`/usr/share/kbd/consolefonts/maple-16x32.psf.gz`（6161B）存在 | ✅ |
| 17.2 | §4.3 GUI 字体 Maple Mono NF CN | `/usr/share/fonts/maple/` 两个 TTF；`/etc/fonts/local.conf` 3 处 prefer Maple（monospace/sans-serif/system-ui）；`fc-list` 2 个 | ✅ |
| 17.3 | §4.4 WiFi 固件（ath12k WCN7750 5 文件 + 合成 wpss.mbn） | 5 文件尺寸全对：m3.bin 283276、board.bin 125420、aux_ucode.bin 53672、qdss.cfg 4702、regdb.bin 24278；`qcom/eliza/retroidpocket/rpduo/wpss.mbn` 8450328B；WiFi 已连 → 实际可用 | ✅ |
| 17.4 | §9.3 niri-duo 部署链路/补丁快照 | `~/niri-src` git HEAD `8ed0da4`，4 个文件 modified（niri-config/src/{input,output}.rs、src/input/mod.rs、src/niri.rs，117 insertions/6 deletions），未提交；`patches/niri-duo.patch` **208 行**（121 个 + 行）；二进制 161MB；`niri validate config.kdl` 通过 | ✅ |
| 17.5 | §5 镜像工件 | `downloads/rpduo-safe.img` 4.57GB、`rpduo-formal.img` 8.86GB、`rpduo-arch-20261123.img` 13.4GB（host 侧存在） | ✅（host 侧；未刷验） |

---

## 2. 实测发现的额外问题表

> 证据命令均只读；输出只贴关键行。P0=挡用/P1=严重/P2=功能或文档实质问题/P3=漂移·卫生·噪声。

| ID | 级别 | 问题 | 证据（命令 → 关键输出） | 建议 |
|---|---|---|---|---|
| **P2-1** | P2 | **ly 的 F5/F6 背光键不可用**：/etc/ly/config.ini 调 `/usr/bin/brightnessctl`，但该包未安装 | `grep -n brightness /etc/ly/config.ini` → `105:brightness_down_cmd = /usr/bin/brightnessctl -q -n s 10%-`、`111:…+10%`；`pacman -Q brightnessctl` → `error: package 'brightnessctl' was not found`；`ls /usr/bin/brightnessctl` → No such file | 手册 §0.1 写「背光 45%，ly F5/F6 可调」是错的：装 `brightnessctl` 即可，或改 ly 命令直接写 /sys/class/backlight/*/brightness。当前仍可用 dms 亮度插件/手动 sysfs 调 |
| **P2-2** | P2 | **dms/quickshell 反复崩溃自动重启**（手册未记） | `systemctl --user show dms -p NRestarts` → **5**；journal：`09:43:35 dms: Main process exited, code=…status=134/n/a`（SIGABRT）+ `systemd-coredump: Process 13201 (qs) of user 1000 dumped core`；`coredumpctl list | grep -c quickshell` → **10**（11-25 22:28 连崩 5 次）；journal `Failed to start Dux Modular Shell (DMS)`；现 active 37min 稳定 | 崩溃点集中在 09:43（另一次配置/会话重载期）；建议留 coredump 供 dms 上游定位，或临时改 `Restart=on-failure` 为 `always` 并观察。不是当前挡用问题（自愈） |
| **P2-3** | P2 | **手册 §4.16 布局数字自相矛盾**：表格写 DSI-2 `(0,636)`、代码块也 `y=636`，但正文/changelog 说「当前用 676」，实测也是 676 | `sed -n '562,590p' 手册.md` → 表 `DSI-2 逻辑位置 (0,636)`、代码 `position x=0 y=636`；`niri msg outputs` → `Logical position: 0, 676`；config-duo.kdl:680 `position x=0 y=676` | 把 §4.16 表与代码块统一为 **676**（40px 死区=676-635.29≈40.7），并清理 `dms/outputs.kdl` 里残留的 y=636；否则按手册改会得到 0.71px 死区 |
| **P2-4** | P2 | **手册 §4.4 网络现状过期**：写「静态配置在排查中被删除，现走 DHCP 拿到 .62」，实测已是静态 .250 | `nmcli -t con show "欣怡民宿"` → `ipv4.method:manual`；`ip -4 addr show wlan0` → `inet 192.168.110.250/24`；`ip route` → `default via 192.168.110.1 … proto static` | 把 §4.4「IP 现状(2026-11-25)」更新为「已重新钉回 static .250」，避免救援时误判 DHCP |
| **P2-5** | P2 | **仓库 scripts/cursor-home.py 落后设备**（设备已修 BTN_LEFT，仓库仍是旧版）——手册 §9.3/变更记录引用了"已修" | 设备：`/usr/local/bin/cursor-home.py` 1075B(11-26 10:22)，sha256 `ef36e826…`，含 `fcntl.ioctl(fd, UI_SET_KEYBIT, 0x110) # BTN_LEFT: 没有按键 libinput 不认成指针设备`；仓库：`scripts/cursor-home.py` 884B(11-25 23:28)，sha256 `d78b36f8…`，无 EV_KEY/BTN_LEFT、无 shebang | 把设备版同步回仓库（否则下次刷机/复现会把"从未生效"的旧脚本装回去，其它审计按仓库看也会误判） |
| P3-1 | P3 | 根分区用量漂移：手册 4%，实测 9% | `findmnt /` → `100.8G 8.9G 91.9G 9%` | 改手册 §0/§2.1 为「8.9G/9%」或改成"约 10%" |
| P3-2 | P3 | zram 实际 **lzo-rle**（手册称 zstd）：配置写 zstd 被内核拒绝 | `cat /sys/block/zram0/comp_algorithm` → `[lzo-rle] lzo`；journal `zram_generator::setup: Warning: algorithm "zstd" not recognised`；`/etc/systemd/zram-generator.conf` 仍 `compression-algorithm = zstd` | 手册改为 lzo-rle（或给内核开 zstd 支持）；配置里去掉 zstd 以免每次开机 warning |
| P3-3 | P3 | 手册 §4.7「animation = none」与实测不符 | `/etc/ly/config.ini`（mtime 11-26 09:41）：`animation = dur_file`、`animation_frame_delay = 60`、`animation_timeout_sec = 60` | 手册改为 dur_file（或把配置改回 none，取决于想要的效果） |
| P3-4 | P3 | 手册 §6「systemd-backlight@ae96000.dsi.0 失败」已过时：两个 backlight 单元都 masked | `systemctl is-enabled systemd-backlight@backlight:ae94000.dsi.0` → **masked**；`ae96000.dsi.0` → **masked**；`systemctl --failed` → 0 | 删掉/改写该已知问题（mask 掉背光保存服务本身是合理的，因为双屏背光由内核/面板自己管） |
| P3-5 | P3 | 手册 §1.1 分区标签与实测不符（sda1..4 写 xbl/xbl_config 等） | `lsblk -o NAME,SIZE,PARTLABEL /dev/sda` → sda1 nvdata1、sda2 nvdata2、sda3 reserve1、sda4 reserve2；sda6 qpdata1、sda7 qpdata2、sda8 frp、sda9 keystore、sda10 ssd、sda13/14 vbmeta_system_a/b | 按实测 PARTLABEL 重画 §1.1（不影响使用，影响误操作风险） |
| P3-6 | P3 | 手册 §3.1 少写 cmdline 的 `vt.default_utf8=1`；§4.6 logind drop-in 实际还含 `HandleLidSwitchDocked=ignore`、`HandleHibernateKey=ignore` 两行 | `/proc/cmdline`；`cat /etc/systemd/logind.conf.d/10-no-suspend.conf`（6 行 Handle*） | 补齐（否则照抄配置会缺两项） |
| P3-7 | P3 | **两份 dms 二进制并存**：服务用 pacman 包 `dux-shell 2.1.2-1` 的 `/usr/bin/dms`（87.8MB，Nov 9）；PATH 首位却是无主的手工版 `/usr/local/bin/dms`（83.7MB，Nov 23，字符串含 v2.1.2） | `pacman -Qo /usr/bin/dms` → `owned by dux-shell 2.1.2-1`；`pacman -Qo /usr/local/bin/dms` → `No package owns`；`which -a dms` → `/usr/local/bin/dms` 先于 `/usr/bin/dms`；journal `dms v2.1.2`、`[DMSService] Connected (API v40, CLI v2.1.2)` | 删除/改名 /usr/local/bin/dms，统一走 dux-shell 包，避免 CLI/服务版本漂移 |
| P3-8 | P3 | niri CLI 与 compositor 版本串不一致，每次 `niri msg` 都报错式警告；stock CLI 不能 validate 补丁配置 | `NIRI_SOCKET=… niri msg version` → `Compositor version: 26.04 (v26.04-modified)` / `CLI version: 26.04 (8ed0da4)` + `Did you forget to restart niri after an update?`；`niri validate -c config-duo.kdl` → `unexpected node device-map`（预期，stock 无补丁） | 无实际危害（同源 commit，仅版本串为 modified）；可在手册 §9.3 注明"看到该警告属正常" |
| P3-9 | P3 | **USB 口枚举失败噪声**：启动后 ~340–830s 出现 10 次 hub 无法 enable、2 次 descriptor 超时、2 次无法枚举；当前无 USB 设备 | `dmesg | grep -c "usb1-port1: Cannot enable"` → 10；`dmesg | grep "1-1"` → `device descriptor read/64, error -110`×2、`unable to enumerate USB device`×2、`device not accepting address 4, error -71`×1；390s 曾识别出 4-port hub 后又断开；当前 `ls /sys/bus/usb/devices/` 为空（usbutils 未装） | 疑似扩展坞/线材热插拔（手册写过"扩展坞网卡/键盘"场景）；建议固定用一根已知良好的线并记录，避免误判"扩展坞坏了" |
| P3-10 | P3 | 蓝牙早启动 QCA 版本读取超时（最终可用） | dmesg：`Bluetooth: hci0: command 0xfc00 tx timeout` ×2、`Reading QCA version information failed (-110)` ×2（t≈2.65/4.80s）；`btmgmt info` 正常 1 item、powered | 记录即可（QCA orn 固件加载慢，重试后成功）；手册 §4.12 可加一句 |
| P3-11 | P3 | thermal_sys 2 个 sensor 缺温度属性/无法解析 trip | dmesg：`thermal_sys: missing temperature property` ×2、`Failed to parse trip points for thermal-sensor@c229000 id=8/id=9` ×2 | 检查 DTS 该 sensor 节点（若有空闲时间）；不影响自动风扇（fan-autod 取现有 zone 最大值） |
| P3-12 | P3 | 音频 DSP 启动瞬态 CMD 超时 1 次 | dmesg：`qcom-apm gprsvc:service:2:1: CMD timeout for [1001021] opcode`（t=9.7s），随后 `Adding APR/GPR dev: gprsvc:service:2:2`；音频后续正常 | 手册 §4.10 可记一句"启动瞬态，可忽略" |
| P3-13 | P3 | upower 电池 energy/energy-full/design 均为 0 Wh（只有百分比/电压） | `upower -i <bat>` → `energy: 0 Wh`、`energy-full: 0 Wh`、`energy-full-design: 0 Wh`；sysfs `capacity=100 status=Full voltage_now=4357960` | dms 显示百分比正常；剩余时间/容量类字段不可用，手册 §4.15 可注明 |
| P3-14 | P3 | 手册称"AP 的 6 条 i2c"；实测 5 条 Geni-I2C + 1 条 DP AUX | `i2cdetect -l` → i2c-0..4 Geni-I2C、i2c-5 dpu_dp_aux；`/dev/i2c-0..5` | 改手册表述；IMU 结论仍缺扫描证据（只读不可扫总线） |
| P3-15 | P3 | 噪声/杂项：bluetoothd 每条启动报 RFCOMM Hands-Free 协议不支持 ×6+6；dms 启动 WARN（GeoClue2 不可用、Tailscale 未运行、PowerProfilesDaemon 起不来、evdev 找不到键盘、QS_DISABLE_CRASH_HANDLER=1）；`/tmp/niri-debug.log` root:root 0666（ly 以 root 起会话留下，多用户可读）；/var/log 330M 全为 journal | `journalctl -b -p err | grep -c RFCOMM`；`journalctl --user -b | grep -E "WARN|GeoClue|Tailscale|PowerProfiles|evdev"`；`ls -l /tmp/niri-debug.log` | 均为非功能性问题；HFP 噪声与本机无 HFP 服务有关，可忽略 |
| P3-16 | P3 | 手册 §4.16「两处都要改（dms 会覆盖）」与 §4.8「故意不 include outputs.kdl」矛盾；实际未 include，但 outputs.kdl 仍是旧 y=636 | config-duo include 列表无 outputs.kdl；`grep position ~/.config/niri/dms/outputs.kdl` → `y=636` | 统一口径：只改 config-duo/config.kdl；删/归档 outputs.kdl 防误改 |
| P3-17 | P3 | 手册若干"实测"数字本次只读无法复测：fan 7/3 档 RPM（7243/3401）、speaker-test 出声、麦克风录音电平、perf 档切换、duopad 手势 | 只读纪律禁止播放/录音/切档/注入 | 报告中区分"上次实测"与"本次间接验证"；建议真机交互测试单独做一次性验收 |

---

## 3. failed units 全清单

```
$ systemctl --failed --no-pager
  UNIT LOAD ACTIVE SUB DESCRIPTION
  0 loaded units listed.

$ systemctl --user --failed --no-pager
  UNIT LOAD ACTIVE SUB DESCRIPTION
  0 loaded units listed.
```

- **无 failed unit（system 与 user 均为 0）**。
- 与本清单相关的历史/瞬态失败（不是当前 failed unit）：
  - `journalctl -b -p err` 有 `Failed to start Dux Modular Shell (DMS).` + systemd-coredump `Process 13201 (qs) … dumped core`（dms 5 次重启中的一次；现 active，见 P2-2）。
  - 手册 §6 的 `systemd-backlight@ae96000.dsi.0` 失败**已不存在**：ae94000/ae96000 两个单元均 **masked**（P3-4）。

---

## 4. dmesg / journal Top 错误去重表

### 4.1 `journalctl -b -p err`（185 行；按消息去重）

| 次数 | 消息（关键部分） | 归属/性质 |
|---|---|---|
| 38 | `qcom-iris aa00000.video-codec: video hw is power on` | iris 探测重试（视频硬解不可用，手册已记） |
| 38 | `qcom-iris aa00000.video-codec: firmware download failed -2` | 同上（缺 vpu30_p2.mbn） |
| 38 | `qcom-iris aa00000.video-codec: core init failed` | 同上（手册 §6 已记） |
| 6 | `bluetoothd: src/profile.c:ext_start_servers() RFCOMM server failed for Hands-Free unit: socket(STREAM, RFCOMM): Protocol not supported (93)` | HFP 不可用噪声（本机无 HFP 服务） |
| 6 | 同上，`Hands-Free Voice gateway` | 同上 |
| 10 | `usb usb1-port1: Cannot enable. Maybe the USB cable is bad?` | USB hub/扩展坞枚举失败（P3-9） |
| 2 | `usb usb1-port1: unable to enumerate USB device` | 同上 |
| 2 | `usb 1-1: device descriptor read/64, error -110` | 同上 |
| 2 | `thermal_sys: missing temperature property` | 2 个 sensor 缺属性（P3-11） |
| 2 | `Bluetooth: hci0: command 0xfc00 tx timeout` | QCA 固件加载超时（P3-10） |
| 2 | `Bluetooth: hci0: Reading QCA version information failed (-110)` | 同上 |
| 1 | `usb 1-1: device not accepting address 4, error -71` | 同上（P3-9） |
| 1 | `ufshcd-qcom 1d84000.ufshc: MCQ resource not found in device tree` | UFS DTS 未配 MCQ（不影响启动） |
| 1 | `ufshcd-qcom 1d84000.ufshc: MCQ mode is disabled, err=-19` | 同上 |
| 1 | `thermal_sys: Failed to parse trip points for thermal-sensor@c229000 id=9` | P3-11 |
| 1 | `thermal_sys: Failed to parse trip points for thermal-sensor@c229000 id=8` | P3-11 |
| 1 | `qcom_pmic_glink: Failed to create device link (0x180) with supplier usb-sbu-mux for /pmic-glink/connector@0` | USB-C mux 依赖未建立（Typec 仍可用） |
| 1 | `qcom_pmic_glink: … supplier a600000.usb …` | 同上 |
| 1 | `qcom_pmic_glink: … supplier 88e8000.phy …` | 同上 |
| 1 | `qcom-apm gprsvc:service:2:1: CMD timeout for [1001021] opcode` | 音频 DSP 启动瞬态（P3-12） |
| 1 | `wlan0: nl80211: kernel reports: multicast RX registrations are not supported` | 内核 nl80211 限制（噪声） |
| 1 | `p2p-dev-wlan0: … multicast RX registrations …` | 同上 |
| 1 | `systemd-coredump: Process 13201 (qs) of user 1000 dumped core.` | quickshell SIGABRT（P2-2） |
| 1 | `systemd[1357]: Failed to start Dux Modular Shell (DMS).` | 同上（dms 自动重启） |
| 1 | `cfg80211/faux_driver: failed to load regulatory.db` | 手册已记（不影响连网） |
| 2 | sudo 相关（sudo 会话记录） | 无实际错误内容 |

> 单位分布：kernel 143、bluetoothd 12、wpa_supplicant 2、systemd-coredump 1、systemd[1357] 1、sudo 2（其余为续行/空行）。

### 4.2 `dmesg` 错误类去重（146 行匹配；Top）

| 次数 | 消息 |
|---|---|
| 38 | `qcom-iris aa00000.video-codec: Direct firmware load for qcom/vpu/vpu30_p2.mbn failed with error -2` |
| 38 | `qcom-iris aa00000.video-codec: firmware download failed -2` |
| 38 | `qcom-iris aa00000.video-codec: core init failed` |
| 10 | `usb usb1-port1: Cannot enable. Maybe the USB cable is bad?` |
| 2 | `usb usb1-port1: unable to enumerate USB device` |
| 2 | `usb 1-1: device descriptor read/64, error -110` |
| 2 | `thermal_sys: Failed to parse trip points for thermal-sensor@c229000 id=8/9`（各 1，共 2） |
| 2 | `Bluetooth: hci0: command 0xfc00 tx timeout` |
| 2 | `Bluetooth: hci0: Reading QCA version information failed (-110)` |
| 1 | `zram_generator::setup: Warning: algorithm "zstd" not recognised` |
| 1 | `usb 1-1: device not accepting address 4, error -71` |
| 1 | `ufshcd-qcom 1d84000.ufshc: ufshcd_populate_vreg: Unable to find vdd-hba-supply regulator, assuming enabled` |
| 1 | `ufshcd-qcom 1d84000.ufshc: ufshcd_populate_vreg: Unable to find vccq*-supply regulator, assuming enabled`（vccq 供电稳压器未在 DTS 找到，按 enabled 处理） |
| 1 | `qcom_pmic_glink: Failed to create device link (0x180) with supplier usb-sbu-mux / a600000.usb / 88e8000.phy`（3 条各 1） |
| 1 | `qcom-apm gprsvc:service:2:1: CMD timeout for [1001021] opcode` |
| 1 | `iommu: DMA domain TLB invalidation policy: strict mode`（信息类，非错误） |

> 结论：除 iris（手册已知，视频硬解）外，全部为 P3 级噪声/瞬时错误；**没有 GPU（msm/adreno/zap）报错，没有 camss/摄像头 probe，没有音频 aw88166 报错**。

---

## 5. 「手册没写但真机这样」清单

1. **`ly@tty2.service` 存在且 disabled**（手册只列 ly@tty1/getty@tty2/getty@tty1）；`display-manager.service` not-found（ly 未注册为 display-manager，开机由 multi-user 直接拉起，无碍）。
2. **`/etc/systemd/system/dsi2-on.service` 是 enabled 且已跑**（active exited，After=sysinit）；手册只在 §4.7 故障排查里提过它，状态表没有。
3. **`~/.config/niri/dms/outputs.kdl` 仍在磁盘上且是旧值**（DSI-1 scale 1.69921875、DSI-2 y=636），只是没被 include，所以无害；但配 §4.16「两处都要改」的说法容易让人改错文件。
4. **dms 有两份二进制**：`/usr/bin/dms`（pacman 包 dux-shell 2.1.2-1，87.8MB，Nov 9）是服务实际执行的；`/usr/local/bin/dms`（83.7MB，Nov 23，无包属主，字符串含 v2.1.2）在 PATH 里抢先。手册 §0 只写"dms 2.1.2"。
5. **两个背光设备额定 max 不同**：ae94000 4095、ae96000 3445，但都是 45%；对应的 `systemd-backlight@…` 单元被 mask（手册未写 mask 的原因/时间）。
6. **zram 算法列表只有 `lzo lzo-rle`**（内核没编 zstd），所以 `/etc/systemd/zram-generator.conf` 的 zstd 永远无效、每次开机 device 上都会报一次 warning。
7. **`/tmp/niri-debug.log` 是 root:root 0666**（ly 以 root 启动会话、stderr 重定向而来），任何本机用户可读会话调试日志——无功能影响，属卫生/安全边角。
8. **`/boot` 只是 rootfs 上的普通目录**（非 ESP、未挂载），里面有 `Image.gz` + `Image.gz.bak-1125-2129` + `rpduo.dtb`，**没有 initramfs**；ESP 真实内容（/loader/entries/arch.conf 等）只能从救援环境核对。
9. **USB-C（typec port0）当前 data_role=host、power_role=source，且存在 UDC `a600000.usb`** → 支持 host/device 切换（手册只写"可切"，没给证据）；`pmic-glink` 的 3 条 device link 失败未影响 typec 工作。
10. **niri 输出里 `niri msg version` 的 Compositor/CLI 版本串不一致**（`v26.04-modified` vs `8ed0da4`）——每次 `niri msg` 都会打印"版本不同，是否忘了重启"的警告；stock CLI 无法 validate 补丁配置（`unexpected node device-map`），这是预期而不是配置坏。
11. **当前 `niri msg focused-output` 是 DSI-2**（两个输出各 1 个工作区）；手册未描述"启动后焦点/工作区落在下屏"的行为，用户可能以为光标丢了（实际是工作区焦点）。
12. **niri 用 socket 名带 pid**：`/run/user/1000/niri.wayland-1.19326.sock`；普通 ssh 不带 `NIRI_SOCKET` 时 `niri msg` 直接报"error connecting to the niri socket"（手册未说明要用 `NIRI_SOCKET=$(ls …)` 或进会话环境）。
13. **系统共 474 个 pacman 包、4 个可更新**；`linux`、`linux-firmware` 不是 pacman 包（内核自编、固件手工铺），`dux-shell 2.1.2-1` 才是 dms 的包；`/var/log` 330M 全是 journal（可 `journalctl --vacuum-size`）。
14. **温度/频率基线**：36 个 thermal zone 当前 32.0–46.1℃（均 43.5℃）；CPU 三簇 schedutil，max 1.84/2.40/2.80GHz、cur≈1.50/1.82/1.77GHz；pwm=0、fan=0（46.1℃ < 48 阈值，风扇逻辑正常停转）。
15. **duopad 二进制与宿主仓库 `Project/duopad/build/duopad` 一致**（sha256 `2a74586e…`，316776B），说明部署链未漂移；`~/bin/niri-input-test.py` 与仓库脚本 sha256 一致（`0815a653…`）。
16. **dms 插件 `duopadToggle` 是 loaded（已启用）**，插件目录 `~/.config/dms/plugins/DuoPadToggle/` 完整；手册说"默认 disabled 必须 enable"，现状已是启用。
17. **ly 的 `auto_login_session="Niri Duo"` 是按 .desktop 的 Name 精确匹配**（改 Name 会破自动登录）；`allow_empty_password=true` 也在 ly 配置里。
18. **`/dev/video0/1` 带 ACL 且属 root:video 0660**；`v4l2-ctl --list-devices` 实测输出为空（工具正常 `v4l2-ctl 1.32.0`，但列不出设备），用 `/sys/class/video4linux/*/name` 才能确认它们是 iris 编解码节点。

---

## 6. 本次无法验证项（只读纪律/权限所限）

| 项 | 原因 | 建议 |
|---|---|---|
| 扬声器实际出声、耳机输出 | 禁止 `speaker-test`/`aplay` 播放 | 交互验收时跑一次 `speaker-test -D default -c2 -t sine` + `dmesg | grep aw88166` |
| 麦克风实际录音/电平 | 禁止 `arecord` 写 /tmp | 按手册 §4.11 批量 UCM 后录 4s 测（本次仅验证 UCM/PCM/增益配置） |
| fan.sh 各档 RPM（7=7243、3=3401、performance=4892） | 禁止 `fan.sh <档>`（会写 /sys 与 /run/fan-mode） | 验收时逐档记录 `fan1_input` |
| perf.sh 档位切换/限频上限验证 | 禁止写 cpufreq | 验收时 `perf.sh eco/balanced/performance` 各跑一次 |
| duopad 手势/滚轮/三指/长按、触摸 device-map 实际效果 | 禁止注入输入设备 | 需人工交互测试 |
| ESP（p1）实际内容、`/root/gpt-backup-*` | 无 root（sudo 需密码；p1 root:disk 0660 且未挂载） | 用 sudo 或救援环境核对 §3.2/§2.3 |
| IMU i2c 扫描（0x6A/0x6B） | `i2cdetect` 会写总线，只读纪律禁止 | 明确允许后单独扫 5 条 Geni-I2C |
| 硬件解方向（USB-C device 模式）/ RTC 写入 | 需改角色/写 RTC | 非本次范围 |
| 手册 §4.13 的 `fan.sh`/`perf.sh` 具体数值 | 同上 | 建议做一次"交互验收清单" |

---

## 7. 复核命令备忘（全部只读）

```bash
# 环境
uname -a; cat /proc/cmdline; uptime; timedatectl
# 存储
findmnt /; lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,MOUNTPOINTS /dev/sda; lsblk /dev/loop0
# 会话/桌面
systemctl is-enabled ly@tty1 ly@tty2 getty@tty1 getty@tty2 dsi2-on 2>/dev/null
systemctl --user is-enabled dms duopad; systemctl --user status duopad dms; diff ~/.config/niri/config.kdl ~/.config/niri/config-duo.kdl
NIRI_SOCKET=$(ls /run/user/1000/niri*.sock | head -1) niri msg outputs
NIRI_SOCKET=… niri msg version
niri validate -c ~/.config/niri/config.kdl     # 预期 config is valid
grep -nE "brightness|animation" /etc/ly/config.ini
# 音频/麦克风
cat /proc/asound/cards; cat /proc/asound/pcm
sha256sum /usr/lib/firmware/qcom/eliza/ELIZA-RetroidPocket-I2S-tplg.bin
dmesg | grep -ic aw88166
# 蓝牙/网络/电源/风扇/电池
btmgmt info; bluetoothctl list; rfkill list
ip -4 addr; ip route; nmcli -t con show "欣怡民宿"
systemctl is-enabled sleep.target suspend.target hibernate.target hybrid-sleep.target
chronyc tracking; systemctl status fake-hwclock chronyd --no-pager
cat /sys/class/thermal/cooling_device3/max_state; cat /sys/class/hwmon/hwmon35/pwm1
/usr/local/bin/perf.sh status; /usr/local/bin/fan.sh status
upower -i "$(upower -e | grep BAT)"; free -h; zramctl
# 健康
systemctl --failed; systemctl --user --failed
journalctl -b -p err --no-pager | sed -E 's/^[A-Za-z]{3} [0-9]{2} [0-9:]+ [^ ]+ [^:]+: //' | sort | uniq -c | sort -rn | head -20
dmesg | grep -iE 'fail|error|timeout|unable|cannot|invalid|warn' | sed -E 's/^\[[ 0-9.]+\] //; s/[0-9]+/N/g' | sort | uniq -c | sort -rn | head -20
```
