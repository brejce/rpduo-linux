# 06 运行时深挖（A-E 未通项）

真机只读审核（device-auditor / task-11）。设备：Retroid Pocket Duo，Arch Linux ARM aarch64，kernel 7.3.0 #10（clang 23.1.5），会话 niri-duo v26.04-modified + dms 2.1.2。
时间基线：2026-11-26 12:08 CST，uptime 3:11。全程 `ssh rpduo` 免密，只读：未 sudo、未启停服务、未写设备。下文命令均在设备上以 brejce 执行（sudo 需密码，无法用）。

---

## A) dms 双二进制：哪个在跑、为什么有两份、NRestarts=5 从哪来

### A1 实测事实

| 项目 | `/usr/bin/dms` | `/usr/local/bin/dms` |
|---|---|---|
| 大小/时间 | 87,860,552 B / Nov 9 17:20 | 83,755,168 B / Nov 23 12:22 |
| sha256 | `faf6efcf2e47369f31c137c2174b8592c451156fa2e0856e89d607aef93d218f` | `4e4563a34510143bec3924ecdab091b6da4b5c93290fbdd655da6cd684249e53` |
| 包属主 | **dux-shell 2.1.2-1（extra）** | 无（No package owns） |
| 链接方式 | ELF aarch64 pie, dynamically linked | ELF aarch64, **statically linked**（Go） |
| BuildID | `c3bf5d9ef399971be2a5469fc564d6705f915697` | `71f7ae5e906373b2644c133eee36dcfd01eb4e08` |
| 引用者 | `dms.service` `ExecStart=/usr/bin/dms run --session` | 无任何 unit/desktop/脚本引用（`grep -rIl /usr/local/bin/dms /usr/share /etc` 空） |

- **实际在跑：`/usr/bin/dms`**。`systemctl --user show dms -p ExecMainStartTimestamp` = Thu 2026-11-26 10:21:43；`ps` MainPID 19384 命令行 `/usr/bin/dms run --session`。日志 `dms v2.1.2`、`[DMSService] Connected (API v40, CLI v2.1.2)`。
- PATH=`/usr/local/sbin:/usr/local/bin:/usr/bin`，`which -a dms` 先返回 `/usr/local/bin/dms`。即：**服务跑包版，用户 shell 里手敲 `dms` 跑的是无包静态版**（同一 2.1.2 版本，IPC 走 socket 通常仍工作，但版本/行为漂移时排障会踩坑；两者 `--version` 都不支持）。
- **第二份的来源（镜像构建，非手工乱装）**：仓库 `rootfs/usr/local/bin/dms` 与设备 `/usr/local/bin/dms` 同 sha256；`scripts/setup-desktop.sh:44-52` 注释「装 dms（dux shell，预编译静态 arm64 二进制）」，`DMS_TAR` 默认 `/tmp/dms-full-arm64.tar.gz`（dux-shell GitHub Release 静态包），`install -Dm755 "$T/bin/dms" "$R/usr/local/bin/dms"`。即镜像构建阶段先装了上游静态包，之后 dux-shell 包又装了 `/usr/bin/dms` + `dms.service`。
- 设备上还有第三份：`/usr/local/bin/dms-distropkg` 83,755,168 B，sha256 `a31d9db6a44d3779bffc60e4459b1c2b44bd37884f39e1ca710a43eaac30bc67`（与 dms 字节不同）→ `/usr/local/bin` 下 **2×80 MB 冗余**。
- 服务单元 `/usr/lib/systemd/user/dms.service`（dux-shell 包，无用户覆盖）：`PartOf=graphical-session.target`、`After=graphical-session.target`、`Requisite=graphical-session.target`、`Before=tray.target`；`Type=notify`、`BusName=org.freedesktop.Notifications`、`Environment=QS_DISABLE_CRASH_HANDLER=1`、`Restart=on-failure`、`RestartForceExitStatus=TEMPFAIL`、`SuccessExitStatus=TEMPFAIL`、`RestartSec=1.23`、`TimeoutStartSec=90s`、`WantedBy=graphical-session.target`。

### A2 NRestarts=5 的完整时间线（journal 实测）

```
09:04:57  Start dms（本 boot 首启）
09:43:33.379  dms[1477] Wayland connection error (1/20): dispatch: unable to read msg: EOF ×3
09:43:33.937  dms: ERROR go: UI exited: exit status 1
09:43:33.948  dms.service: Main process exited, code=exited, status=1/FAILURE
09:43:35.227  dms.service: Scheduled restart job，restart counter is at 1
09:43:35.315  新 dms[13190] 起：Failed to create shared Wayland context: …… no wayland display
              available: dial unix /run/user/1000/wayland-2: connect: no such file or directory ×3
09:43:35.960  Main process exited, code=exited, status=134/n/a（=SIGABRT，qs 平台插件 FATAL）
09:43:37.228  restart counter is at 2
09:43:43.991  Started ……（回到可用 niri 会话，恢复正常）
09:44:36.790  exit 1 → counter 3 → 09:44:44.712 Started
10:09:33.743  exit 1 → counter 4 → 10:09:41.062 Started
10:21:41.863  exit 1 → counter 5 → 10:21:43 ExecMain 起（当前实例 active since 10:21:49）
```

**根因不是 dms bug，而是外部重启会话的连锁**：
- 每次 dms exit 1 前，niri 先被 SIGTERM：`09:43:33.084 niri[1438]: INFO niri::utils::signals::platform: quitting due to receiving signal SIGTERM`；`09:43:33.109 session-c2.scope: Deactivated successfully`；`09:43:33.399 niri.service: Consumed 2min 57.533s CPU … 303M peak`；随后 user systemd 停 `Session services which should run early…` / `XDG autostart` 等 target（graphical session teardown）。
- 其余三次 exit 1 与 **root 重启 ly@tty1** 精确同秒：`journalctl -u ly@tty1` → 09:44:35.8 Stopped/Started、10:09:32.6 Stopping（status=15）/Started、10:21:40.7 Stopping（status=15）/Started（10:21:40 正是 `/usr/local/bin/niri-duo` 新 mtime 的部署时刻）。09:43:33 那次是 09:43:32.9 来自 192.168.110.159 的 ssh 会话后 niri 被 SIGTERM（疑似外部执行 `systemctl --user stop/restart niri` 或 ly 重启，只读环境无法再归因）。
- **唯一真实缺陷**：dms `Restart=on-failure` 在会话 teardown 瞬间把「Wayland EOF 退出 1」判为失败并立刻重启；重启时 niri socket 已消失，qs 起不来 → SIGABRT → 再重启一次。修复：`Restart=no`（`PartOf=graphical-session.target` 会在会话结束时停掉它，下次会话由 `WantedBy` 正常拉起），或加 `ExecStartPre` 等 `$WAYLAND_DISPLAY` socket 出现（带超时）再启动。

---

## B) quickshell SIGABRT（10 次 coredump）根因

### B1 当前可见证据
```
$ coredumpctl list
Thu 2026-11-26 09:43:35 CST 13201 1000 1000 SIGABRT present /usr/bin/quickshell 1M
```
早前（11:03）有 10 条（含 11-25 22:28:50/52/54/56/58 连续 5 次、11-26 09:43:35 pid 13201），旧 dump 已被 systemd-coredump 轮转清理，现只剩 1 条。

### B2 崩溃栈（`coredumpctl info 13201`）
```
Signal 6 (ABRT) si_code=SI_TKILL；CmdLine: qs -p /run/user/1000/dms-shell/13e2e34644f9af14
CGroup: …/user@1000.service/app.slice/dms.service
#3 libQt6Core → #5 QMessageLogger::fatal
#7 QGuiApplicationPrivate::createPlatformIntegrationEv
#8 createEventDispatcher → #9 QCoreApplicationPrivate::init
#10 QGuiApplicationPrivate::init → #11 QApplicationPrivate::init (libQt6Widgets)
#12-14 quickshell(+0xf0310/+0xead60/+0xd8200) → __libc_start_main
```
→ 崩溃点在 **Qt 平台插件初始化阶段的 qFatal**，与 QML 插件/业务逻辑/GPU 无关。

### B3 直接原因（journal 原文）
```
qt.qpa.plugin: Could not load the Qt platform plugin "wayland" in "" even though it was found.
qt.qpa.plugin: From 6.5.0, xcb-cursor0 or libxcb-cursor0 is needed to load the Qt xcb platform plugin.
qt.qpa.plugin: Could not load the Qt platform plugin "xcb" in "" even though it was found.
FATAL: This application failed to start because no Qt platform plugin could be initialized.
Available platform plugins are: minimalegl, wayland-brcm, wayland-egl, wayland, vkkhrdisplay,
offscreen, xcb, minimal, eglfs, vnc, linuxfb.
```
同刻 dms[13190] 已报 `no wayland display available: dial unix /run/user/1000/wayland-2: connect: no such file or directory` → **WAYLAND_DISPLAY 指向的 socket 不存在，Qt wayland 插件初始化失败 → abort**。崩溃实例的 qs 日志目录 `/run/user/1000/quickshell/by-id/p6an463pt` 为空（QML 未开始加载），同批其它实例日志正常，进一步佐证「启动即崩、非运行期崩溃」。

### B4 结论与修法
- 10 次 SIGABRT 全是**同一模式**：会话重启（niri/ly）瞬间 dms 被 systemd 重启，而 Wayland socket 尚未重建。
- 修法同 A2：dms 单元 `Restart=no`（首选）或 `ExecStartPre` 等 socket；另外可给 dms 增加 `RestartPreventExitStatus` 不解决根因。修复后不会再有 coredump，代价仅会话重启后 dms 由下次 graphical-session.target 启动（本来就如此）。
- 不是 GPU/plugin API 问题，无需动 quickshell 版本。

---

## C) 中文输入（fcitx5 未装）

### C1 字体覆盖（实测）
```
$ fc-list :lang=zh        → 仅 2 个文件：Maple Mono NF CN Bold / Regular
$ fc-match "sans-serif:lang=zh"   → Adwaita Mono（无 CJK 字形 → sans 中文可能 tofu）
$ fc-match "monospace:lang=zh"    → Maple Mono NF CN（终端中文 OK）
$ fc-match "sans-serif:lang=zh-cn"→ Maple Mono NF CN
```
已装：noto-fonts 1:2026.11.01-1、ttf-dejavu、adwaita-fonts、fontconfig 2:2.18.4-1；**未装 noto-fonts-cjk**（extra 有 20240730-1，Download 181.85 MiB / Installed 298.79 MiB）。
→ 终端（monospace 走 Maple）中文没问题；**UI sans 缺 CJK 字体**，建议补 noto-fonts-cjk。

### C2 niri 的输入法协议支持：已确认支持 text-input-v3
- 源码：`niri-src/src/handlers/mod.rs:71` 与 `:145 delegate_text_input_manager!(State)`；`niri-src/src/niri.rs:108` `use smithay::wayland::text_input::TextInputManagerState`、`:293 text_input_state`、`:2326 TextInputManagerState::new`、`:2531` 注入；`niri-src/src/handlers/xdg_shell.rs:1317-1333` 用 `text_input_rectangle` 做候选框定位。
- 已部署的 `/usr/local/bin/niri-duo` strings 含 `zwp_text_input_v3` / `zwp_text_input_manager_v3`。
- 会话里**没有**任何 IM 环境变量：`/usr/local/bin/niri-duo-session` 只有 `export RUST_LOG=niri=debug` + `exec /usr/local/bin/niri-duo …`；`/etc/environment` 为空；无 `~/.config/environment.d`；`/etc/ly/setup.sh` 是默认 KDE 派生 env 脚本（只影响 shell）；未装 XWayland（`xorg-xwayland` 未装），所以无需关心 XIM。

### C3 待装包（aarch64 extra，实测可用）
```
fcitx5 5.1.23-1            Download 8.32 MiB  Installed 20.79 MiB
fcitx5-chinese-addons 5.1.15-2  1339.46 KiB   5394.88 KiB（含拼音/五笔等）
fcitx5-configtool 5.1.16-3     456.49 KiB    2719.91 KiB
fcitx5-qt 5.1.16-2 / fcitx5-gtk 5.1.7-1（按需，Wayland 原生客户端可不用）
```
网络可用：`curl -sI https://archlinuxarm.org` → HTTP/2 200（ping ICMP 被网关丢弃，属正常）；`pacman -Si` 对 extra 包有返回。

### C4 建议步骤（需 root 装包）
1. `pacman -S fcitx5 fcitx5-chinese-addons fcitx5-configtool noto-fonts-cjk`（Qt 应用如需 IM 模块再加 fcitx5-qt，GTK 应用加 fcitx5-gtk；纯 Wayland 原生应用走 text-input-v3 可不装）。
2. 会话自启：在 `~/.config/niri/config-duo.kdl` 增加 `spawn-at-startup "fcitx5" "-d"`（或建 user 服务）。
3. 环境变量（可选，给 GTK/Qt/XWayland 兼容；systemd user 单元读取）：`~/.config/environment.d/im.conf` 写 `GTK_IM_MODULE=fcitx`、`QT_IM_MODULE=fcitx`、`XMODIFIERS=@im=fcitx`（niri 本体由 ly 直接启，不受 environment.d 影响；dms 由 systemd user 启，会生效）。
4. 用 `fcitx5-configtool` 加拼音（首次可 `fcitx5 -d` 后配置），验证：终端/浏览器里 Ctrl+Space 切中文。

---

## D) iris 硬解：缺的是固件文件，不是 IOMMU/驱动

### D1 现场
```
$ dmesg | grep qcom-iris
qcom-iris aa00000.video-codec: Direct firmware load for qcom/vpu/vpu30_p2.mbn failed with error -2
qcom-iris aa00000.video-codec: firmware download failed -2
qcom-iris aa00000.video-codec: video hw is power on
qcom-iris aa00000.video-codec: core init failed      （boot 起每轮 4 行，共约 38 轮）
```
- `qcom_iris` 已加载（lsmod 147456，ko=`/lib/modules/7.3.0/kernel/drivers/media/platform/qcom/iris/qcom-iris.ko`）；`/dev/video0=qcom-iris-decoder`、`/dev/video1=qcom-iris-encoder` 存在。
- 驱动要的文件名（本仓库内核源码）：`kernel/drivers/media/platform/qcom/iris/iris_platform_vpu3x.c:40-43` `iris_vpu30_p2_gen2_desc` → `.fwname = "qcom/vpu/vpu30_p2.mbn"`；`:106` `eliza_data.firmware_desc_gen2 = &iris_vpu30_p2_gen2_desc`、`.vpu_ops = &iris_vpu33_ops`。
- 固件目录（`ls -R /usr/lib/firmware/qcom/`）：只有 `eliza/`、`gen71700_gmu.bin`、`gen71700_sqe.fw`；`eliza/` 内是音响/ADSP/CDSP/ZAP（adsp.mbn、cdsp.mbn、*_dtb.mbn、*.jsn、gen71700_zap.mbn、retroidpocket/rpduo/{wpss.mbn,aw883xx_acf.bin,…}），**没有 vpu/ 子目录、没有 vpu30_p2.mbn**；`find /usr/lib/firmware /lib/firmware -iname "*vpu*"` 只命中 amphion/intel/mediatek 无关文件。仓库 `rootfs/usr/lib/firmware` 同样没有 qcom/vpu。
- IOMMU 侧无报错：`dmesg | grep -iE "iommu|smmu" | grep -iE "fail|error"` 为空；内核 IOMMU/ARM_SMMU 配置齐全。
→ **结论：缺的是固件文件 `qcom/vpu/vpu30_p2.mbn`（error -2 = ENOENT），不是驱动缺配置或 IOMMU 报错。**

### D2 手上已有的近似材料
- 本机 `backups/fw-extract/vendor/firmware/` 有 Android 命名的 `vpu20_1v.mbn / vpu20_4v.mbn / vpu30_2v.mbn / vpu33_4v.mbn / vpu35_4v.mbn`（各含 `_unsigned`），**与内核要的 `vpu30_p2.mbn` 命名不同**；不能直接确认等价，需比对/试装（本次只读未验证）。
- 注意用户关心的 `vpu33_p2_s7.mbn`：本树 kernel 源码里**不存在该文件名字符串**；vpu3x 平台表里出现的固件名为 `vpu30_p4_s6.mbn / vpu30_p4.mbn / vpu30_p1_s7.mbn / vpu33_p4.mbn`（`iris_platform_vpu3x.c:25/31/37/49`），Eliza 实际走 `vpu30_p2.mbn`。

### D3 修法（需 root 且需外网/安卓包）
1. 取得 `qcom/vpu/vpu30_p2.mbn`（上游 linux-firmware 的 qcom vpu 固件，或从 SM8550/Eliza 系 Android 固件提取并按内核命名放置）。
2. `mkdir -p /usr/lib/firmware/qcom/vpu && cp vpu30_p2.mbn /usr/lib/firmware/qcom/vpu/`，`modprobe -r qcom_iris && modprobe qcom_iris`（或重启）后 `dmesg | grep qcom-iris` 应不再出现 `firmware download failed -2`，`v4l2-ctl --list-devices` 应看到 iris 节点。
3. 本次环境**无法验证上游 linux-firmware 是否确实携带该文件**（web 检索额度用尽；`/lib/firmware/qcom/vpu` 在本机不存在），需有网环境确认后加入 `scripts/setup-desktop.sh`/镜像构建的固件拷贝清单。

---

## E) IMU（LSM6DSO）现状与可修性

### E1 现状（全部实测）
- AP i2c 上绑定的设备：`0-0038 ft5452`、`1-0018 es8326`、`2-005a aw86927`、`3-0034 aw88166`、`3-0035 aw88166`、`4-0038 ft5452`（触控/音频/马达/功放），**没有任何 0x6a/0x6b 或其它 IMU 地址**；`i2cdetect -l` = i2c-0..4 Geni-I2C + i2c-5 dpu_dp_aux。
- 无 IIO：`/sys/class/iio` 不存在、`/sys/bus/iio/devices/` 空；`lsmod` 无 lsm/iio/ssc/fastrpc；驱动模块在但未加载：`/lib/modules/7.3.0/kernel/drivers/iio/imu/st_lsm6dsx/{st_lsm6dsx,st_lsm6dsx_i2c,st_lsm6dsx_spi}.ko`；dmesg 无 lsm6/imu/ssc 相关行。
- 设备树无 IMU 节点：本仓库 `kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-common.dtsi` 只有 es8326/aw86927/aw88166 等，无 lsm6/accel；`eliza.dtsi` 的 i2c 节点无 sensor 子节点；设备 `/sys/firmware/devicetree/base` 内 grep lsm6/sensor 无命中。
- 无 SSC/协处理器通道：remoteproc0/1/2（adsp/cdsp/wpss）均 running，但**无 `/dev/fastrpc-*`、无 `/dev/adsprpc*`、无 `/dev/ssc*`**；内核里 `modinfo qcom_fastrpc` → **Module not found**（本内核未编译 fastrpc；只有 slimbus 驱动）；`/vendor`、`/system` 不存在。安卓侧 IMU 由 SLPI/SSC 传感器服务管理（Android 的 `sensors.ssc.so` 路径），本机无对应 userspace。
- 结论：**当前 Linux 完全没有任何 AP 侧访问路径**（无 i2c 节点、无 IIO 驱动绑定、无 fastrpc/SSC）。

### E2 可修性判断
- 若 IMU 实际挂 AP i2c（只是 DTS 没写）：需确认硬件走线 → 加 DTS 节点 + 用已存在的 `st_lsm6dsx` 驱动（工作量小，但**本机 DTS 与 i2c 绑定列表里都找不到，可能性低**；需先扫描/对照原理图，本次只读不能 i2cdetect 写总线）。
- 若走 SLPI/SSC（安卓现状，可能性高）：需移植 qcom fastrpc 驱动（内核未编译）+ SSC 服务+固件，属大工程，当前无 `/dev/fastrpc` 基础。
- → 分类：**无解（当前架构下）**；短期不可期望；长期需驱动/SSC 移植或硬件确认。

---

## 三栏表（可修 / 需 root / 无解）

| # | 问题 | 分类 | 具体做法 / 所需权限 |
|---|---|---|---|
| A1 | dms 双二进制：/usr/local/bin/dms（+dms-distropkg）无包属主、PATH 遮蔽包版 | **可修**（需 root 删除文件） | 删除 `/usr/local/bin/dms`、`/usr/local/bin/dms-distropkg`（省 ~160 MB），或改为指向 `/usr/bin/dms` 的符号链接；同时从 `scripts/setup-desktop.sh` 去掉静态包安装步骤 |
| A2 | dms NRestarts=5 / 会话重启时被 on-failure 拉起 | **可修**（改 drop-in，需 root 写 `/etc/systemd/user/dms.service.d/`） | `Restart=no`（首选）或 `ExecStartPre` 等 `$WAYLAND_DISPLAY` socket 超时；不必改 dms 源码 |
| B1 | quickshell SIGABRT 10 次（会话 teardown 竞态） | **可修**（同 A2 即可消除） | 修 A2 后不再复现；无需升级 quickshell |
| C1 | 无中文输入法 | **可修**（需 root 装包 + 用户配置） | `pacman -S fcitx5 fcitx5-chinese-addons fcitx5-configtool`；`spawn-at-startup "fcitx5" "-d"`；environment.d 可选；`fcitx5-configtool` 加拼音 |
| C2 | sans 中文字体缺失（fc-match 落到 Adwaita Mono） | **可修**（需 root 装包） | `pacman -S noto-fonts-cjk`（298.79 MiB 装机尺寸） |
| D1 | iris 硬解缺 `qcom/vpu/vpu30_p2.mbn` | **需 root + 外部文件** | 从上游 linux-firmware / 同 SoC 安卓固件取得后放 `/usr/lib/firmware/qcom/vpu/`，重载 qcom_iris；文件可得性待有网环境确认 |
| E1 | IMU（LSM6DSO）无任何访问路径 | **无解**（当前架构） | DTS/AP i2c 无节点、无 fastrpc/SSC；需确认硬件走线或移植 SSC/fastrpc（大工程） |

## 附：证据命令速查
```bash
# A/B
which -a dms; sha256sum /usr/bin/dms /usr/local/bin/dms /usr/local/bin/dms-distropkg
systemctl --user show dms -p NRestarts -p Restart -p ExecMainStartTimestamp -p PartOf
journalctl --user -b -u dms -o short-precise | grep -E "restart counter|Main process exited|Started"
coredumpctl list; coredumpctl info 13201
journalctl -b -u ly@tty1 -o short-precise | tail -12
journalctl -b --since "09:43:20" --until "09:43:40" | grep -iE "niri|SIGTERM|Deactivated"
# C
fc-list :lang=zh; fc-match "sans-serif:lang=zh"; fc-match "monospace:lang=zh"
grep -n "text_input" ~/niri-src/src/niri.rs ~/niri-src/src/handlers/mod.rs | head
pacman -Si fcitx5 fcitx5-chinese-addons fcitx5-configtool noto-fonts-cjk | grep -E "^(Name|Download|Installed)"
# D
dmesg | grep -i qcom-iris | sort | uniq -c
sed -n '40,50p;100,112p' /home/brejce/Project/rpduo-linux/kernel/drivers/media/platform/qcom/iris/iris_platform_vpu3x.c
find /usr/lib/firmware /lib/firmware -iname "*vpu*"
# E
ls /sys/bus/i2c/devices/; i2cdetect -l; ls /sys/bus/iio/devices 2>&1
find /lib/modules/7.3.0 -iname "*lsm6*"; modinfo qcom_fastrpc; ls /dev/fastrpc-* 2>&1
grep -rniE "lsm6|accel|gyro" kernel/arch/arm64/boot/dts/qcom/eliza-retroidpocket-common.dtsi
```
限制说明：全程无 sudo（密码未知）、无外网检索额度，D3 的上游文件可得性、E2 的 i2c 物理走线无法在本次只读环境内进一步验证。
