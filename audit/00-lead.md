# Lead 自查：横切问题（截至 2026-11-26 11:0x）

> 这份是 5 条并行审核线之外、由 Lead 自己核的「跨目录/跨文档」问题。各线的细节见 01-05。

## 0. 事实基线

| 项 | 实测 |
|---|---|
| 真机 | `ssh rpduo` 通，192.168.110.250，`Linux rpduo 7.3.0 #10 SMP PREEMPT Wed Nov 25 22:56:49 CST 2026`，uptime ~2h |
| 工作区 | 约 70 GB：downloads 33G / backups 16G / kernel 9.5G / rootfs 3.3G / sysroot 2.3G / kernel-v7.3.tar.gz 258M |
| 宿主磁盘 | /home 400G，已用 169G（43%） |
| 版本控制 | **仓库和 kernel/ 都没有 .git**（`git rev-parse` 失败；kernel/ 只有 .gitignore/.gitattributes） |
| 今晨改动 | niri-duo 10:21、niri-duo-session 10:09、cursor-home.py 10:22、config-duo.kdl 10:38、config.kdl 10:40、patches/niri-duo.patch 10:42、niri-input-test.py 10:42、手册.md 10:44 —— 说明 11-26 上午做了 niri 补丁收尾 |

## 1. 【P0，结构性】设备是「唯一副本」，仓库重建不出当前系统

仓库 `rootfs/` 是 11-13 的 ALARM 基线 + 部分后期文件，**与真机不是同一套**：

| 关键运行时文件 | 仓库 rootfs | 真机 |
|---|---|---|
| 用户 | `alarm`（uid 1000），`home/alarm` 只有 3 个 bash 文件 | `brejce`（uid 1000），home 下有 .config/.cargo/bin/duopad 等 |
| `/etc/ly/config.ini`（自动登录） | 缺 | 有（auto_login_user=brejce / Niri Duo） |
| `/etc/asound.conf`（音频三件套之一） | 缺 | 有 |
| `/etc/systemd/system/dsi2-on.service` | 缺 | 有（且是 ordering cycle 的修复点） |
| `/etc/systemd/system/fan-auto.service`、`tty-utf8.service` | 缺 | 有 |
| `/etc/systemd/zram-generator.conf`、`/etc/systemd/logind.conf.d/10-no-suspend.conf` | 缺 | 有 |
| `/etc/udev/rules.d/99-duopad-uinput.rules`、`99-retroidpocket-gamepad.rules` | 缺 | 有 |
| `/etc/modules-load.d/uinput.conf` | 缺 | 有 |
| `/usr/local/bin/{niri-duo,niri-duo-session,cursor-home.py,fan.sh,fan-autod,dms}` | 缺 | 有 |
| `~/.config/niri/config-duo.kdl`、`~/.config/dms/settings.json` | 缺（仓库里 grep 不到 block-pointer） | 有 |
| `patches/niri-duo.patch` | 有（208 行快照） | 源码在设备 `~/niri-src` |

结论：**手册描述的能力基本只存在于设备磁盘上**。设备 eMMC 坏 / 误刷 / 重装 = 11-13 到 11-26 的全部配置工作丢失，只能照 784 行手册重新手打。这是本项目当前最大的单点故障，比任何单个功能缺失都严重。

建议（二选一，别都不做）：
- 最小方案：把设备上的「配置清单」整体拉回仓库（`/etc` 相关文件 + `~/.config/{niri,dms}` + `/usr/local/bin` 自制脚本 + systemd user unit + udev 规则），放 `rootfs-overlay/`，并写一个 `apply-overlay.sh`；总大小只有几 MB。
- 完整方案：给仓库上 git（先加 .gitignore 排除 downloads/backups/kernel/sysroot/*.tar.gz/*.img），overlay 进版本控制，每次改动先改 overlay 再 scp。

## 2. 【P1，安全】仓库里的凭据与设备暴露面

- `rootfs/etc/shadow` 里 root 是**真实 SHA-512 口令哈希**（`$6$pu9baElLk810X9g6$...`），该 rootfs 是交付镜像的基底；手册 §9.3 又出现 `echo root | su -c ...`，强烈暗示设备 root 口令就是 `root`。若该哈希与真机一致，等于把 root 口令明文级泄露（字典秒破）。**至少应在交付/归档前把 rootfs 的 shadow 置为 `!`，真机口令另设。**
- 设备 `sshd` 在 `0.0.0.0:22` 监听，`sshd_config` 未显式关闭 `PasswordAuthentication`（OpenSSH 默认开），`brejce` 账户状态 `P`（有口令）且在 `wheel` 组；设备常年连家庭 WiFi 且 IP 固定。建议 `PasswordAuthentication no` + 仅密钥（已有一把 ed25519 authorized_keys），或至少 `AllowUsers brejce` + 强口令。
- sudo 需要口令（`sudo -n -l` → `a password is required`），这点是好的。
- 文档里散布设备序列号 `d3fbc1d5`、BT MAC、SSID、固定 IP —— 个人项目可接受，若仓库要公开需脱敏。
- rootfs 里没有 ssh host key（好事，首次启动会生成）。

## 3. 【P2，卫生】设备 /etc 里的操作残留

真机 `/etc` 有一批改名/修复留下的备份：`group.bak.*`、`gshadow.bak.*`、`shadow.bak.*`、`passwd.bak.*`、`shadow.bak.1795611977`、`ly/config.ini.bak`、`niri/config.kdl.bak.*`（7 个）、`config.kdl.bak2/3/4`。这些：
- 没有任何清理策略，越积越多；
- `.bak` 的 shadow/passwd 里可能含旧 `alarm` 账号与旧口令哈希，属敏感残留；
- 无助于回滚（因为不知道哪个 .bak 对应哪个状态）。

建议：统一收到 `~/.local/share/backups/` 或 `/root/etc-backups/` 并写一个 README 说明每份的时间与原因；`/etc` 下只留当前生效文件。

## 4. 【P2，可观测】日志与时间

- `/var/log` 已 **330 MB**（系统只跑了 2 天）；/ 分区 100.8G 虽不急，但 journal 未限容，长期会涨。
- `last` 里 boot 记录是 `Fri Jan 2 03:58`（RTC 只读 + fake-hwclock + chrony 校时的副产物），时间线在 wtmp 里是乱的，排查问题时别信 `last`。
- 待更新包 4 个（cryptsetup/flex/kmod/pacman-mirrorlist）；`systemctl --failed` system 与 user **均为 0**（Lead 已复核）。
- **交叉复核（Lead 亲自跑，11:04）**：`brightnessctl` 不存在 ✓；`dms NRestarts=5` ✓；根分区 9% ✓；`zram=[lzo-rle]` ✓；设备 `zcat /proc/config.gz | sha256sum` 与 `kernel/.config` **完全相同（93e9185e…）** ✓ —— 这条是「设备跑的内核可由本树重建」的决定性证据；cmdline 确实多 `vt.default_utf8=1` ✓；downloads/test 15G / formal 8.3G / arch 13G / safe 4.3G ✓。

## 5. 待各线回填

- 文档漂移全量 → 01-docs.md
- 工件完整性/可回收空间 → 02-repo.md
- 脚本危险点 → 03-scripts.md
- 真机逐项实测 → 04-device.md
- 内核可复现性 → 05-kernel.md
