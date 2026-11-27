# Retroid Pocket Duo · Arch Linux ARM

把 **Retroid Pocket Duo**（eliza / Q7790 / SM7750，8GB/128GB，双屏掌机）跑成一台能日常用的
Arch Linux ARM 桌面：双屏 niri、双触屏分离、扬声器、WiFi/蓝牙、风扇温控、合盖不挂起。

> 本仓库**只保留 3 份文档**（2026-11-26 整合）：本文是索引，`手册.md` 是唯一技术事实源，
> `审核报告.md` 是 2026-11-26 的全量审核 + 执行记录。历史稿已并入并标注，不再单独维护。
> `duopad/` 子项目自带 `README.md` / `MANUAL.md`。
> **厂商固件、预编译二进制等外部资源不入库**，见下文「外部资源」。

## 从这里开始

| 你想… | 看 |
|---|---|
| 装/修这台机器、查某个功能怎么配 | **`手册.md`**（§0 总览 → §4 逐项配置 → §7 故障排查） |
| 回滚系统 / 恢复 Android app / 原厂分区备份 | `手册.md` **§8**（回滚）与 **§11**（app 恢复） |
| 重建镜像、刷机、补丁与构建 | `手册.md` **§5**（镜像/刷机）、**§9.5**（补丁总表）、**§10**（scripts） |
| 知道哪里还坏着、为什么这么改 | **`审核报告.md`**（P0/P1 清单 + 执行记录 + 文末审核明细） |
| 找历史方案（SD 卡启动、第三方路线核对） | `手册.md` **附录 A**（已废弃，仅供追溯） |

## 当前状态（2026-11-26 真机实测）

内核 `7.3.0`（自编，clang 23.1.5，`LLVM=1`），systemd + ly 自动登录，桌面 **niri 26.04 + niri-duo 补丁** + dms。
`systemctl --failed` system/user 均为 0。

| 能力 | 状态 |
|---|---|
| 启动链 | eMMC `userdata` 内嵌 GPT → ESP(BLS) → `PARTLABEL=archroot`，✅ 可用 |
| 双屏 / 触摸 | DSI-1 上屏 1080×1920、DSI-2 下屏 1280×960@(0,**676**)；双 FT5452 分离，✅ |
| 音频 | 扬声器 S32 后端补丁 + 32 位 tplg + `asound.conf` plug，✅（麦克风两条链路资源就绪） |
| 网络 | WiFi 静态 **192.168.110.250/24**，MAC 不随机化；SSH 免密，✅ |
| 蓝牙 / 风扇 / 电源 | ✅ 可用；合盖/休眠已 mask，风扇 7 档自动 |
| 已知不行 | 视频硬解（缺 `vpu30_p2.mbn`）、摄像头（无）、中文输入（未装 fcitx5） |
| 已知小坑 | ly F5/F6 背光键（`brightnessctl` 未装）；dms/quickshell 偶发崩溃自愈；USB hub 枚举噪声 |

## 目录结构

| 路径 | 内容 | 大小 |
|---|---|---|
| `手册.md` / `审核报告.md` | 唯一技术手册 / 审核与执行记录 | 文本 |
| `rootfs-overlay/` | 设备上那套手改配置（`files/` 51 文件 + 16 symlink，含 fcitx5/会话栈/字体）+ `apply-overlay.sh` / `pull-overlay.sh` | 432 KB |
| `rootfs-overlay/local-bin/` | `niri-duo`(161 MB) + `niri-src.tar.gz` 兜底（gitignore，仅本机） | — |
| `patches/` | 内核补丁 ×3（0001/0002 扬声器、0003 BT MAC）+ `niri-duo.patch`(208 行)；总表见手册 §9.5 | 11 KB |
| `scripts/` | 29 个脚本（备份、镜像、风扇、性能、固件、内核/ESP 构建、设备侧修复…），清单见手册 §10 | 189 KB |
| `config/` | `duo-arch.config`（190 条补充 CONFIG） | 8 KB |
| `duopad/` | 下屏屏幕键盘 + 触摸板源码（C++/Wayland，交叉编译成 aarch64），文档见 `duopad/README.md` | 384 KB |
| `backups/stock/` | 原厂分区镜像 111 个 `.img` + `disk-sd?-head.bin` + `partitions.txt` | 16 GB |
| `backups/apps-20261125-full/` | 14 个 Android app 的 APK + 数据（33 项校验全过） | 2.1 GB |
| `backups/fw-extract/` | 抽出的原厂固件（839 文件，参考用） | 192 MB |
| `downloads/` | 当前可用镜像 `rpduo-safe.img`(4.57 GB) + 源码 tarball；删除记录见 `DELETED-20261126.md` | 5.2 GB |
| `kernel/` | `RetroidPocket/linux` `retroidpocket/v7.3` 源码 + 构建产物（未入库 git） | 9.5 GB |
| `sysroot/` / `rootfs/` | 交叉编译 sysroot / ALARM rootfs（镜像基底） | 2.3 GB / 3.3 GB |
| `firmware/` | 固件暂存树（**仅供参考，部署以 `rootfs/` 内为准；厂商二进制不入库**） | 38 MB |

## 外部资源（不入库，脚本拉到本地）

仓库只放文本层（配置、脚本、补丁、文档、duopad 源码）。厂商固件、预编译二进制、
交叉 sysroot/rootfs、镜像等第三方或可重建的东西一律 `.gitignore`，按下面方式在本地补齐：

| 资源 | 落地路径 | 怎么来 |
|---|---|---|
| Qualcomm/厂商固件 | `firmware/qcom/`、`rootfs/usr/lib/firmware/` | `bash scripts/pull-firmware.sh`（adb 从 Android `/vendor` 抽，手动摆到 DTS 路径）；WCN7750 的 ath12k 用 `bash scripts/fetch-armada-firmware.sh` |
| 交叉 sysroot / ALARM rootfs / 内核源码 | `sysroot/`、`rootfs/`、`kernel/` | 手册 §5 |
| 镜像、源码 tarball | `downloads/` | 手册 §5 |
| duopad 二进制 | `rootfs-overlay/files/home/brejce/duopad` | `cd duopad && cmake -B build && cmake --build build`，再 `scp build/duopad` 到设备 |
| duopad 点阵字模 | `duopad/src/font_maple.h` | `bash duopad/tools/gen-font.sh <MapleMono-NF-CN-Regular.ttf>` |
| 控制台字体 | `rootfs-overlay/files/usr/share/kbd/consolefonts/maple-16x32.psf.gz` | `python3 scripts/make-tty-font.py --font <ttf> --out <psf.gz> --cell 16x32` |
| `niri-duo` 构建产物 | `rootfs-overlay/local-bin/` | `bash scripts/build-niri.sh` |
| Mesa PKGBUILD 参考 | （已移出仓库） | 原文见 Arch/ALARM 官方仓库，仅作对照，见 `audit/07-firmware-mesa.md` |

## 常用入口

```bash
# 真机（免密；固定 IP 见手册 §0）
ssh rpduo
# 设备配置改动后同步回仓库（等价于手工 scp）
bash rootfs-overlay/pull-overlay.sh && bash rootfs-overlay/apply-overlay.sh --root /tmp/x
# 重打镜像（覆盖保护内置；烧写前务必 sha256sum -c）
bash scripts/make-gpt-image.sh downloads/rpduo-safe.img 4096
# 备份原厂分区 / Android app
bash scripts/backup-stock.sh backups/stock          # 原厂分区（跳 userdata/rawdump/logdump）
bash scripts/backup-apps.sh /mnt/work/RPduo-backup  # Android app（幂等增量）
```

## 文档约定

- `手册.md` 是**唯一现行事实源**；命令都标了是否实测过（✅ = 2026-11-26 真机跑过）。
- 历史信息不删除，改为「历史注记 / 附录 A」保留，避免后来者重复踩坑。
- 改动过大时先看 `审核报告.md` 里对应 P0/P1 条目：根因、证据、取舍都记在那里。
