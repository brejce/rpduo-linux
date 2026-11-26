# 01 文档一致性审核（6 份文档 vs 仓库 vs 真机）

- 审核对象：手册.md（784 行）、README.md（128）、恢复手册.md（224）、patches/README.md（65）、REVIEW-外部方案核对.md（107）、设备到货清单.md（166）。
- 方法：逐份通读；对可验证断言在仓库与真机（`ssh rpduo`，2026-11-26）做只读核对；建立「主题 → 各文档说法」对照。
- 限制：审核阶段未修改任何文档；真机查询均为只读。ESP 当前未挂载，其内容未独立验证；`/root/gpt-*.bin` 因 sudo 需密码无法只读验证，文中标注「未核实」。
- 判定基线：**当前实际在跑的系统**优先于历史计划；同一事实以真机实测 / 仓库实文件 / 当前配置为准。

## ① 问题表

| 编号 | 位置 | 问题 | 证据与正确说法 | 严重度 | 建议修法 |
|---|---|---|---|---|---|
| D01 | 手册.md:58-65（§1.1） | 原厂分区表标错关键分区：`sda1..4` 写成「xbl / xbl_config 等」，`sda16` 写成「全零，未使用」 | 真机 `lsblk -o NAME,SIZE,PARTLABEL`：sda1=nvdata1、sda2=nvdata2、sda3=reserve1、sda4=reserve2、sda16=rawdump；xbl_a/xbl_config_a 实际在 `/dev/sdb1`/`sdb2`。backup-stock.sh:22-23 明确把 rawdump 当日志区跳过；手册.md:497 又说 bluetooth_a 在 `/dev/sde3`，不在本表。按此表做 dd/备份会写错设备（NV 校准数据不可再生） | **P0** | 按真机 lsblk 重写 §1.1：列全 sda~sdf 各 LUN 与 PARTLABEL，标明可写/只读/危险目标；xbl 改到 sdb |
| D02 | 恢复手册.md:17-20,160,178-180；手册.md:662-666 | 系统分区回滚**没有可执行流程**：恢复手册称「先 backups/stock/ 回滚原厂分区」「完整见 手册.md §9」，但 §9 是仓库清单，§8 回滚表没有 stock；全仓仅恢复手册.md:179 一行 `adb push` 示例 | `grep backups/stock` 仅命中恢复手册 3 处，手册 0 处；手册.md:670-682 为 §9「仓库清单」；backups/stock 现有 119 项/16G、SHA256SUMS 111 行，资产齐全但无恢复顺序、无 slot 检查、无校验、无失败回退 | **P0** | 在手册新增独立「备份与恢复」章（资产台账 + slot 检查 + 逐分区恢复命令 + SHA256SUMS 校验 + 恢复后验收 + 回滚演练记录）；恢复手册 §5 改为指向该章 |
| D03 | 手册.md:566,585,589 | 下屏 y 坐标三处仍写 636，与同节 676 冲突 | 正确值 **676**：手册.md:569 自述「636 下沿 + 40px 缝隙 → 676」、:652/:729 均 676；真机当前 niri 用 config-duo.kdl:680 `position x=0 y=676`（config.kdl:672 同为 676）；dms/outputs.kdl:13 的 636 所在文件被手册.md:355 明示「不 include」，是旧值 | **P1** | 566 表格、585 片段、589 命令统一改 676；正文不再硬编码坐标，改为「以 config-duo.kdl 为准」并给 grep 校验命令 |
| D04 | 手册.md:284-292 vs 手册.md:19,28 | §4.4 称「静态已删、现在 DHCP .62、要重新钉死需执行…」，整段已过期 | 真机 `ip -4 addr show wlan0`=192.168.110.250/24；`nmcli`「欣怡民宿」ipv4.method=manual、addresses=192.168.110.250/24、mac-address-randomization=never；§0/:28 也写 .250。正确说法是「固定 IP .250 + MAC 不随机化」 | **P1** | 改写 §4.4 为现状 + 校验命令 + 故障排查；DHCP/.62 仅保留为历史注记 |
| D05 | README.md:5,66-70,117-128 | README 仍把项目写成「WiFi/BT 全不可用、上机步骤未执行、没有真机在手」，且 :5「已验证」与 :126「都未验证」自相矛盾 | 真机已运行：wlan0 .250 在线、BT controller B0:06:EC:87:A5:A5 up、niri 26.04 在跑（手册.md:13-47 状态表）；README 自身是 2026-11-13 交付快照 | **P1** | 顶部加「历史交付快照（2026-11-13），现状见 手册.md」横幅；删除/改写状态与上机章节，不再与手册争事实源 |
| D06 | README.md:62,87-97；手册.md:274-282 | 固件来源与清单三处不一致：README 称 ath12k 只能从设备 `/vendor` 抽、文件名 `m3/amss/board-2`；手册称 ath12k 固件只在 armada system_files、wpss 才由设备 `wpss.mdt+b00..b12` 合成 | 仓库/真机 `ath12k/WCN7750/hw1.0/` 实际 6 个：aux_ucode.bin、board.bin、m3.bin、phy_ucode.bin、qdss.cfg、regdb.bin；qcom 目录实际 22 个文件（README.md:62 写 19）；手册.md:280 列 5 个，漏 phy_ucode。README 的 amss.bin/board-2.bin 实际不存在 | **P1** | 以「目录实文件 + sha256」写固件清单；统一 ath12k 来源表述（armada 抽取 vs 设备抽取分开写）；README 计数改为命令生成 |
| D07 | README.md:120-121；设备到货清单.md:94-97；REVIEW-外部方案核对.md:56-76 vs 手册.md:180-190,206-212 | 启动链存在三套互斥说法：SD 卡 MBR / mkbootimg header-v0 / 优先 BLS，读者无法判断哪条有效 | 现状：userdata 内嵌套 GPT → loop0p2 archroot，ESP(loop0p1) 用 BLS 启动（真机 lsblk、`root=PARTLABEL=archroot`；手册 §2/§3 记录）。SD+MBR 与 mkbootimg v0 均为旧路线；README.md:121 自己也写「不要 mkbootimg v0」，与设备到货清单/REVIEW 冲突 | **P1** | 手册固化「当前启动链」一节（GPT→ESP→BLS→archroot，含验证命令）；其余文档标历史并删除旧路线操作指令 |
| D08 | 设备到货清单.md:1-4,91,94-97 | 整份状态已过期：开头称「剩下全部依赖真机」、:91「SD 卡镜像还没打」、:94-97 仍写 MBR/mkbootimg 计划 | 现状已在 eMMC userdata 嵌套 GPT 上运行，无 SD 卡启动依赖（真机 lsblk / 手册 §2）；该文档是到货时计划稿 | **P1** | 标「历史计划（已完成/被取代）」；仅把 §5 首启验收清单（:101-137）迁入手册验收章，其余归档 |
| D09 | 手册.md:176,665 | GPT 回滚资产路径与仓库实际不符：文档指 `/root/gpt-backup-*.bin`、`/root/gpt-before-merge-*`，仓库实际是 `backups/stock/disk-sda-head.bin`(32768B) 与 `partitions.txt`；无恢复命令/偏移，且未被 SHA256SUMS 覆盖 | `ls -l backups/stock/disk-sda-head.bin`=32768B（backup-stock.sh:51 `dd bs=512 count=64`）；SHA256SUMS 111 行中 disk-*/partitions 0 条；`/root` 文件未核实（sudo 需密码）。按:665 现文无法直接执行 | **P1** | 资产统一存 `backups/stock/`；备份脚本同时生成 sha256 与 `partitions.txt` 校验；§8 写实测过的 dd 命令（先备份当前 GPT，再写 LBA0..33 与末尾 34 扇区），并注明「未核实」项已消除 |
| D10 | 手册.md:403 vs :593,:654 | duopad 自启描述为 `Restart=on-failure`，同文档另两处写 `Restart=always` | 真机基础 unit 为 on-failure，但 drop-in `~/.config/systemd/user/duopad.service.d/20-restart.conf:2` 覆盖为 always；实际生效 always | P2 | :403 改为「基础 on-failure，drop-in 覆盖为 always」；给出 `systemctl --user show duopad -p Restart` 验证 |
| D11 | 手册.md:631 | 称 `systemd-backlight@ae96000.dsi.0`「失败」 | 真机两个 backlight 服务均 masked/inactive/dead，`systemctl --failed` 为空；背光亮度正常 45% | P2 | 改为「已 masked（故意屏蔽）」，删除「失败」；若曾失败标注已解决 |
| D12 | 手册.md:42 | zram 写「zstd」 | 真机 `zramctl`：3.5G、algorithm=lzo-rle | P2 | 改 lzo-rle，或删算法细节只写容量 |
| D13 | 手册.md:17 | 根分区「用 4%」 | 真机 `/`=/dev/loop0p2 ext4，101G 中 8.9G=9% | P2 | 改「约 9%（8.9G/101G）」，或不写易漂移百分比 |
| D14 | 手册.md:3-5 vs :24,:622,:783 | 头部日期 2026-11-25，正文含 11-26；:5「所有命令都在真机上跑过」与大量「未验证」矛盾 | 手册.md:24/:622/:783 均为 11-26；状态表中多项标「未验证」 | P2 | 头部改「最后核验 2026-11-26」；:5 改为「标 ✅ 为实测，其余待验证」，避免过度承诺 |
| D15 | 手册.md:195 | 记录的 cmdline 漏 `vt.default_utf8=1` | 真机 `/proc/cmdline`：`... allow_mismatched_32bit_el0 vt.default_utf8=1`，其余与文档一致 | P2 | 原样贴 `/proc/cmdline`，或用「关键项」并注明省略项 |
| D16 | 手册.md:618；§6（:622-632） | `rpduo-formal.img` 黑屏未定位，只写在 §5，未进 §6 已知问题 | 手册.md:618 自述黑屏；§6 表无此条；该镜像是 8.86G 正式备份，影响回滚选择 | P2 | 加入 §6：现象/复现/已排除项/当前状态；并说明与 safe.img 的取舍 |
| D17 | 手册.md:613-618 | 镜像清单不全且无预校验：只列 safe/formal | `downloads/` 实有 3 个镜像 + 各自 .sha256：rpduo-arch-20261123.img（13.4G）、rpduo-formal.img（8.86G）、rpduo-safe.img（4.57G）；文档未写烧写前 `sha256sum -c` | P2 | 补齐清单与大小/日期；§5 加「先校验 .sha256 再烧写」强制步骤 |
| D18 | patches/README.md:3-65 | 补丁说明只覆盖 2 个内核补丁，`patches/` 已有 `niri-duo.patch`（208 行）却只出现在手册.md:717-765；无索引/适用顺序/适用版本 | `ls patches/` 3 个 .patch；README.md:3 自称「这两个补丁」；niri 补丁无 README 条目 | P2 | 扩为补丁总表：文件｜作用｜适用内核/niri 版本｜应用顺序｜验证命令；niri 构建步骤与手册互链 |
| D19 | REVIEW-外部方案核对.md:4,56-76,86-88,105-107 | 11-13 的核对稿没有历史标记；其中 mkbootimg v0、Vulkan/固件等待核实项多数已被现行方案取代或已实现 | :4 核对日 2026-11-13；:56-76 推荐 mkbootimg；:86-88 固件/Mesa 判断；:105-107 未核实清单。现行：BLS 启动、自编 Mesa、固件已落地（手册 §3/§4） | P2 | 加「历史核对记录」头；每条加状态列（仍成立/已被取代/已实现），不再作为操作依据 |
| D20 | 恢复手册.md:221-222 | 旧 IP 192.168.110.129，并称「设备 IP 会变」，与固定 .250 冲突 | 真机固定 192.168.110.250/24（manual）；手册 §0/§4.4 同 | P2 | 改为 `.250`，或写「以 `nmcli -g IP4.ADDRESS dev show wlan0` 实际值为准」 |
| D21 | 恢复手册.md:15,17,160 | 称「119 项、16 GB、SHA256 全通过」「全部工件」，给出过高保证 | `backups/stock/SHA256SUMS` 111 行只含 .img；disk-*-head.bin 与 partitions.txt 未校验；119 项/16G 是目录统计。app 备份 29 行=14 APK+14 data+misc，不含 packages.txt/device-info 等元数据 | P2 | 区分「镜像已校验 / 元数据未校验」；补校验覆盖或明确缺口；app 备份写精确构成 |
| D22 | README.md:16,62；设备到货清单.md:163 | 硬编码计数漂移：qcom 固件 19（实 22）；config 189（实 190） | 仓库 `ls rootfs/usr/lib/firmware/qcom | wc -l`=22；`grep -c '^CONFIG_' config/duo-arch.config`=190（无重复） | P2 | 删除硬编码计数，改成「统计命令 + 统计日期」，或注明生成方式 |
| D23 | 恢复手册.md:3-5 vs 手册.md:12 | 设备标识混用无映射：CQ7790S / sun / Android 16 与 Q7790 / SM7750 / eliza 并列，读者无法确认是同一台机 | 真机 device-info：qti/sun/sun:16/...，SoC SM7750（Q7790）；手册称 eliza 平台。属命名体系不同 | P3 | 加一行「设备代号对照（Retroid Pocket Duo = Q7790/SM7750/eliza；Android 侧 = CQ7790S/sun）」 |
| D24 | 手册.md:32,460,482 | 耳机 PCM 未区分方向：:32/:482 写 hw:0,1（播放），:460 写 hw:0,2（采集） | 真机 `aplay -l`：card0 device0/1 为 Playback；`arecord -l`：device2/3 为 Capture；UCM HiFi.conf:82-83 VA_DEC0/1 Volume 80 | P3 | 统一写「播放 hw:0,1 / 采集 hw:0,2」，并注明 device 号来源 |
| D25 | 手册.md:167-168 vs :127-129 | sfdisk 示例用 `/dev/sda17p1`/`p2`，但文档自己说内核不暴露嵌套分区 | 真机实际节点是 `/dev/loop0p1`、`/dev/loop0p2`（losetup /dev/loop0 → /dev/sda17） | P3 | 示例改 loop0p1/p2，或注明「由 losetup -P 生成」 |
| D26 | 手册.md:750 | cargo 缓存写 967MB | 真机 `du -sh ~/.cargo`=984M；:735 的 161MB 与 :741 的 config diff 说法均属实 | P3 | 改「约 980MB」或不写具体值 |
| D27 | 手册.md:782-783（§10） | 变更记录非时序：11-23、11-26、11-25 | 手册.md:782-783 顺序即如此 | P3 | 倒序排列，补 11-24 等缺失项，并注明「最后核验」 |
| D28 | 设备到货清单.md:58,63,82 | 历史文档内操作自相矛盾：:58 用 `su -c`，:63 说 root 不走 su；:82 按 VOL-，手册.md:72 是 VOL-+电源 | 两处原文冲突；真机 Enter 键已可用（手册 §0 状态） | P3 | 该文档整体归档后无需修；若保留，按手册实测步骤统一 |
| D29 | 恢复手册.md:15 | 「全部工件」措辞过宽 | 29 项=14 APK+14 data+杂项，不含 packages.txt/device-info 等元数据（前项已列） | P3 | 写「14 APK + 14 data + 杂项，SHA256SUMS 29 行」 |

## ② 按主题的一句话结论

- **整体状态**：手册 §0 的真机状态表大部分可核项一致（kernel 7.3.0、niri 26.04、IP .250、BT MAC、背光 45%、tplg 哈希、ly/服务），但有 6 处数值/描述已漂移（y 坐标、DHCP 段、zram、根占用、backlight 失败、计数）。
- **显示/输入**：y 坐标唯一正确值是 676（config-duo.kdl:680）；636 是历史值，dms/outputs.kdl 旧值所在文件已被明示排除，继续沿用 636 会让读者改错配置。
- **网络**：现状是 manual 192.168.110.250/24 + MAC 不随机化；手册 §4.4 的「DHCP .62」与恢复手册的「.129 / IP 会变」都是过期信息。
- **启动链**：现状是 userdata 内嵌套 GPT + ESP BLS；README/设备到货清单/REVIEW 的 SD-MBR、mkbootimg-v0 三条旧路线互相矛盾且与现状不符，是第二严重的误导源。
- **备份/恢复**：app 备份完整且校验通过（/mnt/work 2.1G、29 行校验），但系统分区恢复没有可执行流程、GPT 回滚资产路径与文档不一致、stock 元数据未被校验——这是全项目最大的操作风险。
- **固件/音频**：tplg 哈希与音频设备/增益描述正确；固件清单三处不一致（3/5/6 个），README 的 amss/board-2 与实际目录不符，会误导重建镜像。
- **文档职责**：手册是唯一现行事实源；README、设备到货清单、REVIEW 三份是 11-13 前的历史快照却无历史标记，正在与手册抢事实源。
- **可维护性**：无 git、无依赖/服务/验收/隐私/资产台账，交接后无法复现或回滚。

## ③ 文档结构缺失清单

1. **版本控制**：`git status` 报「不是 Git 仓库」；784 行手册、patches、scripts 无历史、无 diff、无回滚点。
2. **依赖清单**：真机 474 个包，文档无关键包版本表（niri/dms/mesa/linux-firmware/upower/chrony 等）；niri 构建依赖仅散见手册.md:751。
3. **服务/单元清单**：ly@tty1、getty@tty2、duopad(user)、fan-auto、upower、chrony、fake-hwclock、dsi2-on、masked sleep/backlight 等无集中表，也没有 enable/disable 回退说明。
4. **验收清单**：设备到货清单.md:101-137 §5 是唯一验收步骤，但位于历史文档；手册 §0 状态表不可一键复验，缺「命令+期望」smoke test。
5. **内核/ESP 更新流程**：§5 只有整盘镜像烧写；日常内核 patch→build→装 ESP/BLS→模块的步骤缺失；ESP 当前未挂载（/mnt/esp 空、/boot 无 loader/），仅 patches/README.md:34 一行挂载命令。
6. **密钥/隐私清理**：SSID「欣怡民宿」、固定 IP .250、BT MAC B0:06:EC:87:A5:A5、serial d3fbc1d5、ssh 免密，无敏感级别与外发清理说明。
7. **备份资产台账**：backups/stock（119 项/16G）、/mnt/work/RPduo-backup（2.1G/29 校验）、backups/apps-20261125（data 0B）、firmware-stock（空）、fw-extract（192M）、fw-stock.tar 的权威性、关系、恢复顺序均未记载。
8. **回滚演练**：§8（:654-668）只有一行表格，无演练记录、无 GPT/stock 恢复后的验收命令。
9. **已知问题闭环**：§6（:622-632）无状态/负责人/验证方法；formal.img 黑屏、duopad 交互未验证未入表。
10. **术语/环境常量表**：Q7790/SM7750/eliza 与 CQ7790S/sun 混用；SSID/IP/MAC/serial 散落全文。
11. **文档状态标记**：README、设备到货清单、REVIEW 无「历史/现行」横幅；patches/README 无补丁索引。
12. **脚本清单**：scripts/ 19 个脚本，文档仅引用约 12 个；backup-stock.sh、make-image.sh、setup-desktop.sh、rootfs-run.sh 等无说明。
13. **变更记录**：§10（:776-784）非倒序、缺项，未与「最后核验日」联动。

## ④ 建议的文档重构方案（≤10 行）

1. 手册.md 定为唯一现行事实源，头部加「状态/适用系统指纹/最后核验日」，并把 §10 改倒序。
2. 修正 §0/§1.1/§4.4/§4.16/§8 的错误数值与分区表；坐标改为引用 config-duo.kdl，不抄字面值。
3. 新增「备份与恢复」章：stock/app 两套资产台账、SHA256SUMS 覆盖、slot 检查、GPT/分区恢复命令、回滚演练记录。
4. 新增「依赖与服务清单」：关键包版本、unit enable 状态、版本升级注意、回退命令。
5. 新增「验收清单」：把设备到货清单 §5 改造成现行 smoke test，每条给命令+期望。
6. 新增「更新流程」：内核 patch/build/装 ESP+BLS/模块、niri-duo 重编、pacman 升级注意。
7. 新增「环境常量与隐私」：SSID/IP/MAC/serial 敏感级别 + 外发前清理步骤。
8. README.md 标「2026-11-13 历史交付快照，勿照做」或并入手册后删除。
9. 设备到货清单.md 标历史、仅迁出 §5；REVIEW 加历史头并逐条标「仍成立/已取代」；patches/README 扩为全补丁索引。
10. `git init` + `.gitignore`（downloads、内核 tarball、backups），让文档与补丁有可追溯历史。
