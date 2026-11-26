# 03 · `scripts/` 19 个文件静态审核

> 审核人：scripts-auditor（共享 task-3）　日期：2026-11-26
> 范围：`/home/brejce/Project/rpduo-linux/scripts/` 全部 19 个文件。
> 方法：只做静态审查 + 语法检查，**未执行任何脚本、未对真机写操作**；真机仅用 `ssh rpduo` 读文件（只读）。
> 语法：15 个 shell 过 `bash -n`、4 个 python 过 `python3 -m py_compile`，**全部通过**；本机无 `shellcheck`（`command -v shellcheck` 为空）。
> 结论分布：**P0 = 0**、P1 = 6、P2 = 12、P3 = 9。
> 重要判断：**这 19 个脚本里没有任何一个会主动写块设备**——`dd` 只有 `make-gpt-image.sh` / `make-image.sh` 写本地镜像文件、`backup-stock.sh` 从设备读；没有 `fastboot flash`、没有 `mkfs /dev/*`、没有对 `/dev/sda*` 的写。**P0 级毁设备风险不在 scripts/，而在手册的手工步骤**（`fastboot flash userdata`、`sfdisk ... /dev/sda17`、`adb shell su -c 'dd of=/dev/block/by-name/...'`，见 手册.md:159、601-606、恢复手册.md:180），那部分请由对应审核线处理。

---

## 1. 每脚本一行表

| # | 文件 | 用途 | 读写目标 | 危险点 / 硬编码 | 结论 |
|---|---|---|---|---|---|
| 1 | `backup-apps.sh` | adb 备份第三方 app 的 APK、`/data/data`、`/sdcard` 杂项 | 读 Android（`adb exec-out su -c`）；写宿主机目录 `backups/apps-*` | 无 `set -e`；**data 不 skip 已存在文件**（每次全量重拉）；无线回退 `adb connect` 命令拼错；临时改设备全局 `stay_on_while_plugged_in`（trap 恢复） | 基本可用；P1 无线回退、P2 幂等性 |
| 2 | `backup-stock.sh` | 备份原厂各分区与磁盘头 | **只读**设备 `/dev/block/*`（su dd）；写本地 `backups/stock-*` | 16 GB 级长任务；无 `set -e`；`sda..sdf` 无条件 dd（不存在也生成 0 字节文件）；`SU=/product/bin/su` 固定 | 只读安全；P2/P3 |
| 3 | `build-audio-tplg.sh` | 下载官方 m4 → 3 处 `S16_LE`→`S32_LE` → `m4`+`alsatplg` → 比对 sha256 | 写 `rootfs/usr/lib/firmware/qcom/eliza/ELISA…tplg.bin`（默认相对 **CWD**） | **先 cp 后校验，哈希不符只警告不退出**；curl 无 `-m`；重复下载（raw 文件随后被 tarball 覆盖）；替换命中数不校验 | **P1**（错误 tplg 可静默上机） |
| 4 | `cursor-home.py` | uinput 造鼠标，把指针顶回左上（DSI-1） | 写 `/dev/uinput`（需 root/`input` 组） | 仓库版 884 B：**无 shebang、无执行位、无 `EV_KEY`/`BTN_LEFT`**；真机版 1075 B 已修（见 §2 S-02） | **P1**（仓库是旧坏版本） |
| 5 | `device-boot-harden.sh` | 掌机开机加固：mask sleep、logind 配置、fake-hwclock drop-in、grpconv、`ly@tty1`/`getty@tty2` | 写**所运行机器**的 `/etc`、systemd、`/etc/gshadow` | **无目标机判断**（在宿主 CachyOS 上跑会同样生效）；`systemctl start … && echo` 在 `set -e` 下失败即中断后续段；未检查 root | **P1**（文档未写明在掌机执行） |
| 6 | `fan-autod` | 每 5 s 按最高温写 `cooling_device3` | 写 `/sys/class/thermal/cooling_device3/cur_state`、`/run/fan-mode` | 无 root/`set -e`；温度取所有 `thermal_zone*` 最大值；无日志 | P2 |
| 7 | `fan.sh` | 风扇手动档/自动/状态 | 写 `cooling_device3`、`/run/fan-mode`；读 `hwmon35` | **`HWM=/sys/class/hwmon/hwmon35` 硬编码**（真机当前确为 pwmfan，但 hwmon 序号不保证跨启动稳定） | P2 |
| 8 | `fetch-armada-firmware.sh` | 拉 Armada 仓库 5 个 WCN7750 固件并校验字节数 | 写 `rootfs/usr/lib/firmware/ath12k/WCN7750/hw1.0/` | `ROOT="${1:-rootfs}"` 相对 **CWD**（必须在仓库根跑）；代理硬编码 `127.0.0.1:7897`；只校字节不校 sha | P2/P3 |
| 9 | `make-gpt-image.sh` | 生成 GPT 镜像：自带 initramfs（USB ACM debug + losetup -P）+ BLS boot + ext4 root，**全程 512 B 扇区** | **只写本地** `$OUT`（默认 `downloads/rpduo-gpt.img`） | `truncate` 直接覆盖已有 OUT 无确认；工具检查漏 fakeroot/debugfs/readelf/truncate/od/gzip；`offset=` 兜底对块设备无效；`losetup -P` 未显式 `--sector-size 512`；自检只验 ESP 起始 2 字节 | 可用；P1 覆盖保护、P2 健壮性 |
| 10 | `make-image.sh` | 旧 MBR 方案（FAT32 boot + ext4 root） | 只写本地 `$OUT` | **BLS 无 `initrd` 行 → 该镜像不可引导**；手册全文零引用；boot 512 MiB 与手册 256 MiB 矛盾 | **P2（死代码，建议删）** |
| 11 | `make-ly-dur.py` | 把 `.dur` 动画降采样到 120×33 | 读/写本地文件 | 无参数校验；`best is None` 时上行 `best[0]` 崩；`int(sy)` 截断丢最后一行；与文档"列优先"一致 ✅ | P3 |
| 12 | `make-tty-font.py` | TTF → PSF2（512 字形上限、ASCII 1:1） | 写本地 `.psf` | 依赖 PIL；手册随后要自己 gzip 成 `maple-16x32.psf.gz`（脚本不压）；无异常处理 | P3（逻辑与手册一致） |
| 13 | `niri-input-test.py` | uinput 注入鼠标事件，测 niri clamp | 写 `/dev/uinput` | 无 shebang/执行位；`sys.argv[1]` 无检查；**有 BTN_LEFT**（与 cursor-home 相反，可作参照） | P3 |
| 14 | `perf.sh` | eco/balanced/performance 三档 | 写 cpufreq sysfs；调 `/usr/local/bin/fan.sh` | `set_max()` 用 `2>/dev/null` **吞错仍打印成功**；policy0/3/7 与频率硬编码；无 root 检查 | P2 |
| 15 | `pull-firmware.sh` | 从 Android 拉 WiFi/BT 固件 | 读设备（`adb pull`）；写本地 `firmware-from-device` | 无 `set -e`；只拉不校验；不碰仓库目录 | P2/P3 |
| 16 | `restore-apps.sh` | 从备份恢复 APK + `/data/data` + `/sdcard` | **写设备** `/data/data`、`/data/media/0` | **解包/chown/restorecon 全走 `adb shell`（shell 用户），只有检查用了 `su`**；split 逐装不成立；不验 `SHA256SUMS` | **P1**（按文档跑必失败，见 S-01） |
| 17 | `rootfs-run.sh` | 用 fakeroot+qemu 在宿主跑 rootfs 内 aarch64 命令 | 写 rootfs（取决于传入命令） | **usage 示例缺 `-r`，照抄会让 pacman 指向宿主 `/`**；仓库零引用；与 `setup-desktop.sh` 的 `PAC()` 重复 | P1/P2（可删） |
| 18 | `setup-desktop.sh` | 给离线 rootfs 装 niri/quickshell/dms/pipewire 等 | 写 `rootfs/`（pacman `-r`、dms 二进制、fstab/hostname/localepasswd） | 无 `set -e`；`SigLevel` 修改靠 grep 假设；`pacman -Su` 非幂等；`alarm:alarm` 弱口令且 alarm 用户已被改名 `brejce`（死代码）；装 greetd 却使能 ly；**手册零引用** | P2 |
| 19 | `share-net.sh` | 宿主机有线口共享 WiFi（NM `ipv4.method shared`） | 改**宿主机** NetworkManager 连接（需 sudo） | `down` 硬编码 `nmcli connection up home`；无法检测"网线还接路由器"（手册要求人工拔线）；无 root 检查 | P2/P3 |

---

## 2. 问题表（S-xx）

> 严重度：P0 毁设备/丢数据；P1 会失败或结果错误；P2 不幂等/难维护/硬编码；P3 风格。

| 编号 | 文件:行 | 问题 | 严重度 | 建议 |
|---|---|---|---|---|
| S-01 | `scripts/restore-apps.sh:25,53,55,66,68` | `dex() { adb shell "$1"; }` 把 `tar`/`chown`/`restorecon` 全交给 **shell 用户**；脚本只检查了 `adb shell su -c id` 能用，却从不用 su 写。user 版 adbd 下 `shell` 无法写 `/data/data`（0700 app 目录），恢复会逐个 EACCES。**除非事先 `adb root`（文档从未要求、脚本也不检查）** | **P1** | `dex() { adb shell "su -c '$1'"; }`（stdin 管道仍可转发），或开头强制 `adb root` 并断言 `adb shell id` 为 uid=0 |
| S-02 | `scripts/cursor-home.py:1-11` vs `手册.md:757-758`、`手册.md:783` | 手册明说"uinput 不注册 BTN_LEFT（EV_KEY）libinput 不认，cursor-home.py 因此从来没生效过（已修）"。但仓库版 884 B **没有** `UI_SET_EVBIT(0x01)` / `UI_SET_KEYBIT(0x110)`、无 shebang、不可执行；真机 `/usr/local/bin/cursor-home.py`（1075 B，11-26 10:22）已有这两行。**仓库=未修复的旧版本**，重新部署即回退 | **P1** | 用真机版覆盖仓库版（补 `import` KEYBIT、两行 ioctl、`#!/usr/bin/env python3`），`install -m755` |
| S-03 | `scripts/build-audio-tplg.sh:63-71` | 先 `cp "$WORK/tplg.bin" "$OUT"` 再校验；sha 不等时只打印 `⚠`，脚本退出码仍是 0。手册 445 与 `patches/README.md:44` 都声称"生成并校验 sha256" | **P1** | 校验放 `cp` 之前；`[ "$SHA" = "$EXPECT" ] || { echo ❌; exit 1; }`；失败时不覆盖已有正确 tplg |
| S-04 | `scripts/device-boot-harden.sh:1-46` + `手册.md:322` | 脚本无"我是不是在掌机上"的判断，直接改当前机器 systemd/`/etc/gshadow`；手册只写"一键脚本：`scripts/device-boot-harden.sh`"，没写要在掌机执行。宿主 CachyOS 上有 systemd、有 `/etc/gshadow`，误跑会 mask 宿主睡眠、改宿主 logind、跑 grpconv | **P1** | 加机型 guard（如 `grep -q RetroidPocket /sys/firmware/devicetree/base/model` 否则退出）；文档写明"在掌机上跑或 `ssh rpduo bash -s < scripts/device-boot-harden.sh`" |
| S-05 | `scripts/make-gpt-image.sh:291` | `truncate -s "$TOTAL" "$OUT"` 对已有文件无任何确认；`downloads/` 里现在就有 4.5G/8.8G/13G 三个镜像，误传 OUT（或默认名撞车）会先截断再重建，旧镜像即毁 | **P1** | `[ -e "$OUT" ] && [ "${FORCE:-0}" != 1 ]` 时拒绝并提示；`[ -b "$OUT" ] && { echo 拒绝写块设备; exit 1; }` |
| S-06 | `scripts/rootfs-run.sh:3-5,15` | 注释给的用法 `scripts/rootfs-run.sh pacman -S --noconfirm niri` **缺 `-r "$R"`**；真正执行时 aarch64 pacman 会把宿主 `/` 当根（靠文件权限侥幸挡住写入，但结果错误）。仓库里没有任何地方调用此脚本，`setup-desktop.sh:10` 已自带 `PAC()` | P1→P2 | 若保留：usage 补 `-r` 并在 `pacman` 分支自动注入；更建议**删除**（无引用、与 setup-desktop 重复） |
| S-07 | `scripts/make-gpt-image.sh:33` | 工具检查只列 `mke2fs mkfs.vfat mcopy parted cpio`，实际还依赖 `fakeroot`(:264/266)、`debugfs`(:277)、`readelf`(:95)、`truncate`(:291)、`od`(:302)、`gzip`(:238) | P2 | 一次性补全 `command -v` 检查；缺 `fakeroot` 时镜像属主会错（脚本注释已承认这个坑） |
| S-08 | `scripts/make-gpt-image.sh:196-220` | `losetup -P` 未显式 `--sector-size 512`，依赖 initcpio busybox 的默认 512（手册 §2.1:124-129 的关键事实）；`mount -o offset=@BOOT_BYTES@ "$base"` 对**块设备**无效（mount 的 `offset=` 只对 loop 生效），该兜底基本是空转 | P2 | `losetup --sector-size 512 -P`（或 `-b 512`）；块设备分支改 `losetup -o "$BOOT_BYTES"` 后再 mount，或删掉误导性兜底 |
| S-09 | `scripts/make-gpt-image.sh:126` | `switch_root` 只在 `[ -x "$R/usr/bin/switch_root" ]` 时复制，缺失时静默跳过；`init` 末尾 `exec switch_root …` 会直接 panic（busybox 精简版被注释确认没有 switch_root） | P2 | 缺失时回退 `busybox run-init` 并断言其一存在；否则 `exit 1` |
| S-10 | `scripts/make-gpt-image.sh:300-312` | 自检只验 ESP 起始 2 字节 magic（`eb58`/`eb3c`）；root 分区偏移没验（ext4 magic `53ef` @偏移 +0x438）；`sha256sum` 只 `tee`，仓里没有参考值可 `-c` 比对 | P2 | 加 root ext4 magic 检查；把 hash 与"如何比对"（比如写进 `downloads/rpduo-safe.img.sha256` 并在手册给期望值）写清楚 |
| S-11 | `scripts/backup-apps.sh:82` | `awk -F: '/:5555/{print $1":"$2}'` 输出的 `$2` 是 `5555\tdevice`，拼出的 `adb connect "192.168.x.x:5555\tdevice"` 参数非法 → 文档承诺的"USB 断了回退无线 adb"这条显式分支实际失效（若无线已连上，`ensure_device` 仍能兜住，所以不易发现） | P2 | 改为 `adb devices | awk '/:5555/{print $1}'`（字段 1 本身已含 `:5555`） |
| S-12 | `scripts/backup-apps.sh:111-126` | `data/*.tar.zst` **没有**"已存在则 skip"分支（APK 与 sdcard 有），每次重跑都会重新拉取全部应用数据（`com.termux` 单项 1.6 GB）。`恢复手册.md:201` 却写"已存在的 `data/*.tar.zst` 直接 skip，可反复重跑补漏" | P2 | 加 `[ -s "data/$pkg.tar.zst" ] && { echo skip; continue; }`，或反过来改文档为"data 每次刷新快照"（二选一，别两头不一致） |
| S-13 | `scripts/backup-apps.sh:5` | `set -uo pipefail` 无 `-e`（有意为之，靠显式判断），但 `adb connect ""`、`zstd` 失败等都靠后续判断兜；`reconnect()` 在无 5555 设备时会执行 `adb connect ""` | P3 | 保留无 `-e` 可以，但 `reconnect` 里先判空 |
| S-14 | `scripts/device-boot-harden.sh:30,34` | `systemctl start fake-hwclock.service && echo ...`、`systemctl start shadow.service && echo ...`：在 `set -euo pipefail` 下，`&&` 左值失败会让**整脚本退出**，后面的 `ly@tty1` 关键配置段不执行 | P2 | 改为 `systemctl start … \|\| echo "⚠ … 失败（继续）"`，并把 ly/getty 段放到前面或最后统一汇总 |
| S-15 | `scripts/fan.sh:7` | `HWM=/sys/class/hwmon/hwmon35` 硬编码。已核真机当前 `hwmon35/name == pwmfan` 且 `fan1_input` 存在，但 hwmon 编号由 probe 顺序决定，换内核/改驱动顺序即失配（状态页 RPM/pwm 变空） | P2 | 运行时查找：`for h in /sys/class/hwmon/hwmon*; do [ "$(cat $h/name 2>/dev/null)" = pwmfan ] && HWM=$h; done` |
| S-16 | `scripts/perf.sh:4-16` | `set_max() { echo "$2" > … 2>/dev/null; }` 吞掉失败，随后无条件 `echo "eco: 限频…"`；非 root 或 policy 号变化时显示成功但没生效 | P2 | 写入失败要报错/汇总；policy 号用 `/sys/devices/system/cpu/cpufreq/` glob 发现而非写死 |
| S-17 | `scripts/restore-apps.sh:36-44` + `恢复手册.md:109` | split APK 分支是 `adb install -r -d` 逐个装；Android 必须 `adb install-multiple` 才能装 split，文档"有 split 的逐个装，设备自动合成"是错的。当前备份 `apk/` 14 个全是单 base（无 `.splitN.apk`），所以**尚未暴露**，属潜伏 bug | P2 | 用 `adb install-multiple -r -d apk/$pkg.apk apk/$pkg.split*.apk`；文档同步改 |
| S-18 | `scripts/restore-apps.sh`（全文） | 备份目录有 `SHA256SUMS`（`backup-apps.sh:145`），恢复脚本从不校验；文档只在 §3.5 让人手动跑一次 | P2 | 恢复前 `sha256sum -c SHA256SUMS`（或至少 `zstd -t` 已在写侧做过，读侧再来一次） |
| S-19 | `scripts/make-image.sh:34` | BLS `arch.conf` 只有 `linux`/`devicetree`/`options`，**没有 `initrd`**；rootfs 在分区里、内核不扫嵌套分区表（手册 §3 的核心事实），没有自建 initramfs 不可能启动。且手册/README 只认 GPT 方案，此脚本已无引用 | P2 | 删除或移入 `scripts/legacy/` 并在 README 标"MBR 旧方案，不可引导"；避免被误当备选 |
| S-20 | `scripts/setup-desktop.sh:78` | `echo 'alarm:alarm' | … chpasswd -R "$R"`：弱口令，且真机用户已改名 `brejce`、rootfs 里 `alarm` 可能已不存在（`chpasswd` 失败被 `2>/dev/null` 吞）；该脚本手册零引用，重建 rootfs 时没人知道要跑它 | P2 | 删掉这段或改成 `brejce` + 首启强制改密；把脚本补进手册 §5 构建步骤 |
| S-21 | `scripts/cursor-home.py`、`scripts/niri-input-test.py`、`scripts/fan.sh`、`scripts/fan-autod`、`scripts/perf.sh`、`scripts/device-boot-harden.sh` | 这 6 个在仓库里是 `-rw-r--r--`（无执行位），而真机部署后 `fan-autod`/`fan.sh` 由 systemd/`perf.sh` 直接执行、`cursor-home.py` 由 `Mod+Alt+P` 直接执行 | P2 | `install -m755` 部署；仓库里补 `chmod +x`（cursor-home/niri-input-test 还要补 shebang） |
| S-22 | `scripts/fetch-armada-firmware.sh:13,18` | `ROOT="${1:-rootfs}"` 相对 CWD（同目录其它脚本都用脚本位置推仓库根）；代理硬编码 `127.0.0.1:7897`；只校验字节数不校验 sha256 | P3 | 与其它脚本统一用 `$(cd "$(dirname "$0")/.." && pwd)`；代理读 `${http_proxy:-…}`；固件建议加 sha256 |
| S-23 | `scripts/build-audio-tplg.sh:33-40` | 先 `curl` 根目录 m4，再 `curl` 整个 tarball 解到同一目录，**第二次解包会覆盖第一次下载的文件** → 第一次请求纯冗余、多一个失败点 | P3 | 删掉 raw 的那次 curl，只取 tarball |
| S-24 | `scripts/backup-stock.sh:50-53` | `for d in sda sdb … sdf` 无条件 `dd`，设备不存在时 `adb exec-out` 失败仍重定向出 0 字节 `disk-*.bin` 且不计入 FAIL | P3 | 先 `test -b /dev/block/$d`；0 字节视为失败 |
| S-25 | `scripts/backup-stock.sh:9` | `SU=/product/bin/su` 固定路径；真机若用 Magisk（`/system/bin/su`）直接失败 | P3 | `SU=$(adb shell 'command -v su' \| tr -d '\r')` 或两路径回退 |
| S-26 | `scripts/share-net.sh:49` | `down` 里 `nmcli connection up home` 硬编码连接名；`up` 不检查 root（非 root 时 nmcli 报权限错但脚本仍往下走） | P3 | 连接名参数化（`HOME_CON="${HOME_CON:-home}"`）；开头 `[ "$(id -u)" = 0 ]` 检查 |
| S-27 | `scripts/make-ly-dur.py:72,86,54` | 上采样（`ow>W`/`oh>H`）时 `best` 可能为 `None`，`best[0]` 直接 TypeError；`int(sy)` 截断在 67→33 时少采最后一行 | P3 | `if best is None: best=(prev…)` 防空；采样用 `round` 或 `ceil` 覆盖数学区间 |

---

## 3. 与手册声称的不一致清单

> 只列"文档说有/脚本没做"、"脚本做了/文档没说"、"两边说法互相矛盾"三类；行号以当前工作区文件为准。

| # | 文档位置 | 文档声称 | 脚本实际 / 真机实际 | 建议 |
|---|---|---|---|---|
| D-01 | `手册.md:601-603` | "校验：脚本自带 GPT→ESP 偏移自检，并打印 sha256" | ✅ 自检有（`make-gpt-image.sh:300-307`）、sha256 有（:312），但 **hash 只打印不比对**，且只验 ESP 起始 2 字节、不验 root 偏移 | 文档改成"打印 sha256 供人工比对"；脚本补 root magic 检查（S-10） |
| D-02 | `手册.md:143` vs `手册.md:601-606`、`README.md:121` | §2.2："**备份 GPT 必须落在 userdata 的最后一个 LBA**，不能留在小镜像末尾"；README 也说"固定尺寸 GPT 写到大卡上，备份 GPT 落到盘中间，Android vold 会拒卡" | 但 `make-gpt-image.sh` 生成的是**固定 ~5 GiB 镜像**（备份 GPT 在镜像末尾），手册 §5 又直接用 `fastboot flash userdata` 刷它。两者直接矛盾（能启动说明 `NestedDisk.c Probe()` 只要求 `AlternateLba < 总扇区`，不要求落在最后 LBA） | 把 §2.2 改成准确表述：首次刷入可用（Probe 只查范围/CRC）；**扩分区时必须用 `sfdisk --sector-size 512` 重写并把备份 GPT 放到新 LAST_LBA**（§2.3 的实际操作） |
| D-03 | `手册.md:445`、`patches/README.md:44` | "`build-audio-tplg.sh` 从官方 m4 复现并**校验** sha256" | 脚本只 `⚠ 与参考实现不同，扬声器可能无声` 后 **exit 0**，且先安装后校验 | 脚本改为硬失败（S-03）；文档保留"校验"二字才成立 |
| D-04 | `手册.md:548`、`757-758`、`783` | "cursor-home.py 已修（BTN_LEFT 缺失从未生效）"；"uinput 造测试鼠标必须注册 BTN_LEFT" | 真机 `/usr/local/bin/cursor-home.py`（1075 B）已修；**仓库 `scripts/cursor-home.py`（884 B）仍是没 BTN_LEFT、没 shebang、不可执行的旧版** | 同步真机版进仓库（S-02），否则"从仓库重建"必然回退 |
| D-05 | `恢复手册.md:109` | "`adb install -r -d` 装 APK（**有 split 的逐个装，设备自动合成**）" | 事实：split 必须 `adb install-multiple`；`restore-apps.sh:40-43` 的逐个 `adb install` 会失败。当前备份无 split，故未暴露 | 改代码 + 改文档（S-17） |
| D-06 | `恢复手册.md:201` | "**幂等**：已存在的 `apk/*.apk`、`data/*.tar.zst` 直接 skip" | APK/sdcard 会 skip；**data 每次都重拉**（`backup-apps.sh:111-126` 无 skip 分支） | 二选一：加 skip，或文档改"data 每次刷新" |
| D-07 | `恢复手册.md:200` | "**只读设备**，不写任何分区，不删任何东西" | 不写分区属实；但会 `settings put global stay_on_while_plugged_in 7`（全局设置，trap 恢复）并 `am force-stop` 各 app | 文档改为"不改分区；备份期间临时改 stay_on 并恢复；force-stop 只为 sqlite 落盘" |
| D-08 | `恢复手册.md:107-112`、`140-142` | §3.2 说脚本做"zstd→tar 解到 /data/data"；§3.4 手工退路 `adb shell "tar -C /data/data … -xf -"`、只有 chown 用 `su -c` | 两处都**没给 tar 加 su**，shell 用户写不了 `/data/data`（S-01）；文档自己的退路也不成立 | 全部改 `adb shell "su -c 'tar …'"`；或明确要求"先 `adb root`"并加检查 |
| D-09 | `手册.md:322` | "一键脚本：`scripts/device-boot-harden.sh`（同时修 fake-hwclock、gshadow、把 ly 放到 tty1）" | 脚本修改**运行它的那台机器**，无目标机判断；手册没说"在掌机上执行" | 文档补执行位置；脚本加机型 guard（S-04） |
| D-10 | `手册.md:590-607`（§5 构建与刷机） | 构建步骤只有 `make-gpt-image.sh` + fastboot 两条 | 实际 rootfs 还依赖：`setup-desktop.sh`（装 niri/dms，**手册零引用**）、`fetch-armada-firmware.sh`、`build-audio-tplg.sh`、`pull-firmware.sh`；`downloads/desktop-setup.log` 也证明跑过 | 补一条完整构建流水线（按执行顺序 + 每步产物/校验） |
| D-11 | `手册.md`（§9 之前全文）vs `scripts/backup-stock.sh` | 手册正文**零引用** `backup-stock.sh`；只有 `恢复手册.md:17` 提到产物目录 `backups/stock/`（119 项、16 GB），`手册.md` §8 回滚也没有"先跑备份" | 脚本存在且实际产物齐全；读者无法从手册知道它、更不知道如何重做原厂备份 | §8/§9 补一节"原厂分区备份/回滚"并引用脚本 |
| D-12 | `手册.md:260,647`（`psf2header.py`）、`手册.md:241,644`（`~/fix-display.sh`）、`README.md:119`（`backup_abl.sh`/`flash_abl.sh`） | 文档引用这些脚本/工具为"已修/退路/先跑" | 仓库里**都不存在**（`find` 无结果）；`make-tty-font.py` 只产 `.psf`，不产 C 头 | 要么补进仓库（哪怕 `tools/`），要么删掉这些引用避免"照文档找不到" |
| D-13 | `手册.md:120`（p1 256 MiB）vs `scripts/make-image.sh:10`（BOOT_MIB=512） | 手册存储布局写 ESP 256 MiB；`make-gpt-image.sh:19` 默认也是 256 ✅ | 但 `make-image.sh` 用 512 MiB，若被当作备选方案会产生不同布局 | 随 S-19 一起删/标注 legacy，消除二义性 |
| D-14 | `手册.md:249` | `make-tty-font.py … --out /tmp/maple.psf --cell 16x32`，然后安装 `maple-16x32.psf.gz` | 脚本不 gzip、不改名，步骤之间缺"gzip + 命名"一步 | 手册补 `gzip -9` 与改名命令（或脚本加 `--gzip`） |
| D-15 | `手册.md:529-538` / `手册.md:548` | `fan.sh`/`perf.sh`/`cursor-home.py` 按裸命令名调用（隐含 `/usr/local/bin` 可执行） | 真机确在 `/usr/local/bin` 且 755；**仓库副本 644、cursor-home 无 shebang** | 与 S-21 一起修部署方式 |

---

## 4. 重复实现与可删项（含 `tools/bc`）

| 项 | 判断 | 依据 / 建议 |
|---|---|---|
| `make-image.sh` | **建议删除（或 `scripts/legacy/`）** | MBR+FAT32+ext4 旧方案；BLS 无 initrd 不可引导；手册/README 已全面改用 GPT 方案；boot 尺寸 512 与手册 256 冲突。唯一价值是留作历史记录 |
| `rootfs-run.sh` | **建议删除** | 仓库零调用；`setup-desktop.sh:10` 的 `PAC()` 已覆盖同样功能且带 `-r`；自身 usage 还缺 `-r`（S-06），留着是坑 |
| `tools/bc-1.07.1/`、`tools/bc-1.08.1/`、`tools/bc.tar.gz`、`tools/bc-1.08.1.tar.gz`、`tools/bc-inst/` | **不是脚本依赖，是内核构建遗留** | `grep -rn '\bbc\b' scripts/ 手册.md` 零命中；内核 `kernel/time/timeconst.bc` 构建需要 bc，当年宿主缺 bc 才本地编。可从 `tools/` 清走（或至少写清用途） |
| `backup-apps.sh` vs `restore-apps.sh` | 不对称但必要 | 备份走 `exec-out su`（下载流）、恢复走 `adb shell`（上传流）方向相反，但**恢复漏了 su**（S-01）——是缺陷不是设计 |
| `fan.sh` / `fan-autod` | 必要，职责分离清晰 | `fan.sh` 手动、`fan-autod` 守护；`perf.sh` 复用 `fan.sh`。保留 |
| `device-boot-harden.sh` vs `setup-desktop.sh` | 部分重叠（使能服务） | `setup-desktop` 面向 rootfs 构建（chroot 视角），`device-boot-harden` 面向已启动掌机（在线 systemctl）；边界不清但可接受，文档需说明 |
| `niri-input-test.py` vs `cursor-home.py` | 可合并 | 两者 90% 相同（uinput 设备创建 + REL 事件）；建议抽一个 `uinput-tool.py`，共用 BTN_LEFT 初始化，避免这次"一个修了一个没修"的漂移（S-02） |

---

## 5. 最该先修的 5 个

1. **`restore-apps.sh` 全链路补 su**（S-01，P1）。
   这是唯一一个"照文档跑必然失败"的脚本；恢复日才发现会非常难受。改动很小：`dex()` 换成 `adb shell "su -c '$1'"`，并在开头强制断言 uid=0（或文档要求 `adb root`）。顺手把 `SHA256SUMS` 校验加上（S-18）。
2. **把真机版 `cursor-home.py` 同步回仓库**（S-02，P1）。
   仓库现版是手册明确说"从来没生效过"的旧版本；任何"从仓库重建/交付"都会把它带回去。同时统一 6 个文件的执行位/shebang（S-21）。
3. **`build-audio-tplg.sh` 校验失败必须 `exit 1` 且在安装前校验**（S-03，P1）。
   当前行为会把"扬声器无声"的 tplg 静默装进 rootfs，而手册把它当中文"三件套缺一不可"之一；硬失败 + 保留旧文件，才能防止无声回归。
4. **`make-gpt-image.sh` 加覆盖保护、补工具检查、显式 512 扇区**（S-05/S-07/S-08，P1+P2）。
   镜像构建是十几分钟的重流程，返工成本最高；`truncate` 覆盖 13 GB 已有镜像只需一行参数失误。另把 `losetup --sector-size 512` 写死，别赌 busybox 默认值（手册 §2.1 已把 4096/512 列为"关键事实"）。
5. **文档/脚本对账：恢复手册 split+skip+su、手册 §2.2 GPT 备份 LBA、device-boot-harden 执行位置**（D-02/D-05/D-06/D-08/D-09）。
   这四条都是"照着文档做会失败/会误解"的级别；文档是这次审核的消费者，脚本修了但文档不改，下一个人还会踩同一坑。

---

## 6. 审核边界（没做的事，供 Lead 合并时参考）

- 未执行任何脚本；`bash -n` / `py_compile` 之外没有运行时验证（`py_compile` 缓存已清理，仓库无 `__pycache__` 残留）。
- 真机只做了只读 `ssh`：核对 `/usr/local/bin/cursor-home.py`（1075 B 已修）、`hwmon*` → `hwmon35=pwmfan`；**未跑 adb**（设备当前跑 Arch 而非 Android，且 `adb devices` 会起 adb server，按"无副作用"纪律跳过）。
- 因此 S-01（restore 无 su）是静态推断：user 版 adbd 的 `shell` 用户写不了 `/data/data` 是 Android 权限模型事实；若当时 `adb shell` 恰好是 root（`adb root`/定制 adbd），则不触发——但脚本与文档都未要求，仍应修。
- `backups/stock`、`/mnt/work/RPduo-backup` 只列了目录/文件名（确认无 split APK、备份产物齐全），未校验其 SHA256SUMS。
