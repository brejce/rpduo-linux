# rootfs-overlay —— 设备的配置层镜像（Retroid Pocket Duo / Q7790）

> 一句话：**这台机器所有"只存在于 eMMC 上"的手改配置，都在这里有一份逐字节副本和一份可一键装回的清单。**
> 设备挂了不等于配置丢了。

---

## 1. 为什么需要它（P0：设备是唯一副本）

仓库里的 `rootfs/` 还是 **11-13 的 alarm 基线**；而 11-25/11-26 调声音、调双屏、调输入、调风扇时改的东西全在设备上，没有任何备份：

- 改过/新建的 `/etc` 配置和 `/usr/local/bin` 脚本；
- 家目录里 niri 的 `config-duo.kdl`、dms 的设置与插件、用户 systemd 单元；
- 两个自己编译/手工放的二进制：`niri-duo`（161 MB）与 `duopad`；
- `~/niri-src` 里**未提交**的源码改动（4 个文件 modified，HEAD `8ed0da4`）。

eMMC 一坏、或者重刷一次 rootfs，这些全部归零，且**没有第二份**。本目录就是把它们捞出来的结果：

| 层 | 大小 | 是否进 git | 在哪 |
|---|---|---|---|
| 文本配置层（60 个路径） | 432,094 B ≈ 422 KiB | ✅ 进 | `MANIFEST.tsv` + `files/` |
| 设备二进制 `niri-duo` | 161,277,696 B ≈ 154 MiB | ❌ 不进（`.gitignore`） | `local-bin/niri-duo` |
| `~/niri-src` 源码快照（排 `target/`） | 2,635,310 B ≈ 2.5 MiB | ❌ 不进（`*.tar.gz`） | `local-bin/niri-src.tar.gz` |

`local-bin/` 虽然不进 git，但**必须有**：它就在这个工作区里，eMMC 坏掉时它是唯一能拿回 `niri-duo` 的地方。
如果哪天要把仓库挪走，记得 `local-bin/` 单独拷一份（里面有 `SHA256SUMS` 可校验）。

---

## 2. 目录结构

```
rootfs-overlay/
├── MANIFEST.tsv           # 唯一真源清单：<绝对路径> TAB <8进制模式> TAB <sha256> TAB <说明>
├── files/                 # 设备文件的逐字节镜像，路径 = 设备上的绝对路径
│   ├── etc/…  usr/…  home/brejce/…
│   ├── stale/             # [stale] 标记的陈旧文件：只存档，永不安装
│   └── optional/secrets/  # [optional-secret]：WiFi PSK 等，默认不安装；见 RECOVER.md
├── local-bin/             # 不进 git：niri-duo + niri-src.tar.gz + SHA256SUMS
├── apply-overlay.sh       # 装回目标 rootfs（--root / --dry-run / --enable-units / --install-secrets / --force）
├── pull-overlay.sh        # 反向：从设备重新拉取并刷新 MANIFEST 的 mode/sha256
├── .gitignore             # 排除 local-bin/ 与 *.tmp
├── FCITX5.md              # 中文输入（fcitx5）落地手册：装包命令 + 排错 + 真机验证清单
└── README.md              # 本文件
```

`MANIFEST.tsv` 没有表头，一行一个路径。**第 4 列（说明）的前缀决定归属和安装策略**，这是整套机制的开关：

| 说明列前缀 | 落在哪 | `apply-overlay.sh` 行为 |
|---|---|---|
| （无） | `files/<路径>` | 正常安装 |
| `[stale]` | `files/stale/<路径>` | **永不安装**（陈旧/故意不启用的文件） |
| `[optional-secret]` | `files/optional/secrets/<路径>` | 默认跳过，`--install-secrets` 才装 |

symlink 行固定 `mode=777`、`sha256=-`，说明列以 `symlink -> <目标>;` 开头——目标在拉取时从设备 `readlink` 保留，
安装时用 `ln -sfn` 重建（`install(1)` 建不了 symlink，见 §6）。

---

## 3. 两条命令

```bash
cd ~/Project/rpduo-linux/rootfs-overlay

# —— 装回去 ——
sudo ./apply-overlay.sh                              # 装到本机 /（救援盘 / chroot 里重建时）
sudo ./apply-overlay.sh --root /mnt/rootfs           # 装到挂载好的新 rootfs
./apply-overlay.sh --root /tmp/ovtest --dry-run      # 演练：只打印，不写盘，不需要 root
sudo ./apply-overlay.sh --enable-units               # 装完再 daemon-reload + 重建 .wants 链接（幂等）
sudo ./apply-overlay.sh --install-secrets            # 连 files/optional/secrets/ 也装（默认不装）
sudo ./apply-overlay.sh --force                      # 本地文件被改过、sha256 不匹配时强制装

# —— 拉回来（设备是唯一真源，改完设备就跑这个）——
./pull-overlay.sh                                    # 刷新配置层（秒级）
./pull-overlay.sh --local-bin                        # 顺带刷新 niri-duo + niri-src.tar.gz（约 170 MB）
./pull-overlay.sh --dry-run                          # 只列将拉哪些路径，不连设备
RP_DUO_SSH=rpduo ./pull-overlay.sh                   # 覆盖 ssh 目标
```

两条命令都**只碰 MANIFEST 里列出的路径**：

- `apply` 不会删目标 rootfs 里的任何其它文件，也从不 `rm -rf /etc`；
- `pull` 只读设备（`ssh` + 远端 GNU tar），**不写设备**，符合"设备只读"纪律。

---

## 4. 清单里到底有什么（68 行 = 51 文件 + 16 symlink + 1 stale）

| 区域 | 行数 | 其中 symlink | 字节 | 管什么 |
|---|---:|---:|---:|---|
| `/etc`（不含 systemd） | 9 | 0 | 15,090 | 声卡、登录、字体、console、hostname、sshd、udev、logind、zram |
| `/etc/systemd` | 18 | 11 | 1,362 | 自建服务 + drop-in + mask + `.wants`（= 开机启用状态） |
| `/usr/local/bin` | 6 | 0 | 5,399 | fan / perf / tty-utf8 / cursor-home / niri-duo-session |
| `/usr/share` | 5 | 1 | 9,210 | consolefont、wayland session、ALSA UCM 定义 |
| `~`（`/home/brejce`） | 21 | 2 | 400,787 | niri 配置、dms 设置与插件、fcitx5 配置、用户 systemd、duopad 二进制 |
| `stale`（只存档） | 1 | 0 | 246 | `dms/outputs.kdl`（未被 include，y=636 是旧值） |
| **合计** | **60** | **14** | **432,094** | |

> 其中 4 行是**本地增补**（设备上还不存在，由本仓库定义目标状态，说明列已标「本地增补」）：
> `~/.config/fcitx5/{profile,config}` 两行新增，`~/.config/niri/config-duo.kdl` 与 `/usr/local/bin/niri-duo-session` 两行被改写。详见 §11 与 `FCITX5.md`。

按功能看（这些文件为什么重要）：

| 功能 | 关键文件 | 说明 |
|---|---|---|
| 双屏 / 下屏点亮 | `etc/systemd/system/dsi2-on.service`（`After=sysinit.target`，跑 `echo on > /sys/class/drm/card0-DSI-2/status`）、`~/.config/niri/config-duo.kdl`（DSI-2 `y=676`、block-pointer、触摸 device-map） | 下屏不亮是这台机器的头号坑 |
| 音频 | `etc/asound.conf`（`plug` 把 S16 转 32 位到 `hw:0,0`）、`usr/share/alsa/ucm2/RetroidPocket/ELIZA/{ELIZA-RetroidPocket-I2S,HiFi}.conf` + `conf.d/eliza/` 相对 symlink | 三件套齐全才出声 |
| 风扇 | `etc/systemd/system/fan-auto.service` + `usr/local/bin/fan-autod` + `fan.sh` | 7 档，5 s 一次按温度决策 |
| 挂起 / 合盖 | mask `sleep/suspend/hibernate/hybrid-sleep.target → /dev/null`、`etc/systemd/logind.conf.d/10-no-suspend.conf`（6 行 `Handle*=ignore`，`PowerKey=poweroff`） | duo 上挂起会醒不过来 |
| 输入 | `etc/udev/rules.d/99-duopad-uinput.rules`（`/dev/uinput` → `root:input 0660`）、`99-retroidpocket-gamepad.rules`（`ID_INPUT_JOYSTICK=1` 让 libinput 别把手柄当鼠标）、`etc/modules-load.d/uinput.conf`、`usr/local/bin/cursor-home.py`、`~/.config/systemd/user/duopad.service` | 手柄乱飞/光标乱跑的根因都在这 |
| 下屏键盘 | `~/duopad`（316,776 B）+ 上面的 duopad.service + dms 插件 `DuoPadToggle` | 源码在宿主 `Project/duopad`，不在本目录 |
| tty 中文 | `etc/vconsole.conf`（`FONT=maple-16x32`）、`usr/share/kbd/consolefonts/maple-16x32.psf.gz`、`usr/local/bin/tty-utf8.sh` + `tty-utf8.service` + `ly@tty1.service.d/10-utf8.conf` | 没有它 tty1 全是方块 |
| 登录 | `etc/ly/config.ini`（`auto_login_user=brejce`、`auto_login_session="Niri Duo"`）、`usr/share/wayland-sessions/niri-duo.desktop`、`usr/local/bin/niri-duo-session`、`etc/systemd/system/ly@tty1.service` + `multi-user.target.wants/` | `Name` 必须和 `auto_login_session` **逐字匹配** |
| 桌面 / 状态栏 | `~/.config/dms/{settings.json,plugin_settings.json,plugins/DuoPadToggle/*}`、`~/.config/niri/dms/{colors,layout,alttab,binds,cursor,input,windowrules,wpblur}.kdl` | 8 个 dms 生成文件被 `config-duo.kdl` 以 `include optional=true` 引用 |
| CPU 档位 | `usr/local/bin/perf.sh` | eco / balanced / performance |
| sshd | `etc/ssh/sshd_config.d/99-archlinux.conf` | `KbdInteractiveAuthentication no` / `UsePAM yes` / `PrintMotd no` |
| 时钟 | `etc/systemd/system/fake-hwclock.service.d/10-ignore-rtc.conf` | RTC 只读，让 exit 1 视为成功 |
| 中文输入 | `~/.config/fcitx5/{profile,config}`、`config-duo.kdl` 的 `spawn-at-startup "fcitx5" "-d"`、`niri-duo-session` 里的 `LANG=C.UTF-8` | 设备**尚未安装**，属本地增补；装包 + `apply` 一次即用，见 `FCITX5.md` |

---

## 5. 已知问题（跟着这些文件一起搬家，别当新 bug 查）

1. **zram 每次开机 warning**：`etc/systemd/zram-generator.conf` 写的是 `zstd`，但当前内核只支持 `lzo-rle`，于是 zram0 建不出来。修法二选一：把配置改成 `lzo-rle`，或换带 zstd 的 zram 模块。
2. **亮度键无效**：`ly/config.ini` 的 F5/F6 调 `/usr/bin/brightnessctl`，但该包没装（`/usr/local/bin/brightnessctl` 是另一个东西/或不存在）→ 装 `brightnessctl` 包后 F5/F6 才有用。
3. **dms / quickshell 反复崩溃重启**：`systemctl --user status dms` 里 `NRestarts=5`；`~/.config/systemd/user/` 没给它 Restart 策略时由 dms 自己拉起。属已知不稳，不是 overlay 造成的。
4. **`files/stale/home/brejce/.config/niri/dms/outputs.kdl` 故意不生效**：它没被 `config-duo.kdl` include（写了会破坏 transform），且内容是旧的 `y=636`（实测当前 676）。**不要**为了"整齐"把它 include 进来。
5. **`/usr/local/bin/dms` 与 `/usr/local/bin/dms-distropkg` 各 83.7 MB** 是 dux-shell 包的手工重复产物，`/usr/local/bin` 在 PATH 里抢先。**没有**纳入 overlay（太大且应由包管理），重装后如果 dms 行为不对，先查这两个文件是谁覆盖了谁。
6. **`/boot` 是普通目录、不是 ESP、没有 initramfs**：内核与引导不在本目录，见 `手册.md` / `scripts/make-gpt-image.sh`。

7. **家目录路径绑定用户 `brejce`**：MANIFEST 里是 `/home/brejce/...`。换用户名重建时，`apply` 后要把这些路径 `sed` 成新用户名（或改 MANIFEST）。`apply-overlay.sh` 在 root 身份下会对 `/home/<user>/` 下的文件自动 `chown` 给该用户（用户存在时）。

8. **设备当前没有任何输入法，且 `LANG=C`**：`pacman -Q` 里没有 fcitx5/ibus；`locale -a` 只有 `C`/`C.utf8`/`POSIX`（没生成 `zh_CN.UTF-8`）；没装 `xorg-xwayland`（所以没有 X11 程序）。中文化按 `FCITX5.md` 走：装 `fcitx5`+`fcitx5-chinese-addons`，会话里把 `LANG` 设成现成的 `C.UTF-8`。

---

## 6. 设计决定（为什么脚本长这样）

1. **一份清单，不搞两份。** 路径、模式、sha256、说明全在 `MANIFEST.tsv`；归属靠说明列前缀（`[stale]`/`[optional-secret]`），不需要额外的排除列表。加文件 = 加一行。
2. **sha256 是回归测试，不是装饰。** `pull` 后重算并写回清单；`apply` 前逐条比对，本地被误改就拒绝安装（`--force` 越过）。所以"清单与磁盘一致"随时可验，也可以拿设备独立复核（本次核过 58/58 全对）。
3. **mode 从设备抄，不从习惯猜。** 脚本 755、配置 644、mask/`.wants` 777，全部 `stat -c %a` 实取；`install -D -m <mode>` 原样落盘。
4. **symlink 单独处理。** `install(1)` 无法创建 symlink，而设备上两类关键状态**就是** symlink：
   - `.wants/*` = 开机启用状态（等价于 `systemctl enable` 的产物）；
   - `sleep.target → /dev/null` = mask。
   于是 `apply` 用 `ln -sfn` 重建，等于把"enable 过、mask 过"的事实一起版本化了。`--enable-units` 只是在此基础上补一次 `daemon-reload` / udev reload。
5. **一次 ssh 拉一整批。** `tr '\n' '\0'` 把路径列表 NUL 分隔喂给设备上的 `tar --null -T -`，中文/空格文件名安全；`--ignore-failed-read` 让个别 root-only 文件缺失只 warning 不中断（这是当初能一次拉完 58 个的原因）。
6. **只读设备。** `pull` 全程 `ssh ... tar -c`，没有写操作；`apply` 也只写目标 rootfs。
7. **大件与源码分开处理。** `local-bin/` 存 `niri-duo` 与 `tar czf - --exclude=target .` 的源码快照（1.8 GB → 2.5 MB，因为 `target/` 占 1.8 GB）；`.git` 和未提交改动**保留**在快照里，所以 `git diff` 能看到那 4 个 modified 文件。
8. **允许少量"本地增补"行。** 绝大多数行是设备镜像（`pull` 写、`apply` 读）；fcitx5 这类"设备上还没有、但目标状态需要"的条目也放进同一份清单，说明列标「本地增补」。代价：设备装好之前跑 `pull` 会把这些行删掉/覆盖回设备旧版（见 §9 的注意事项）。

---

## 7. 不在这里的东西（以及为什么）

| 没拉 | 原因 | 需要怎么办 |
|---|---|---|
| WiFi 密码 `欣怡民宿` | `/etc/NetworkManager/system-connections` 是 `0700 root`，普通用户读不到（`nmcli` 也返回空） | 见 `files/optional/secrets/RECOVER.md`：设备上 `sudo cat` 一次即可，模板已写好其余字段 |
| `/etc/shadow`、`~/.ssh/`、ssh host key | 敏感凭据，泄露 = 设备被接管 | 永远不要入库；重建时重新生成 |
| `/usr/local/bin/dms*`（各 83.7 MB） | dux-shell 包产物，应由包管理重建 | 见 §5-5 |
| `*.bak`（`/etc` 下一堆） | 11-25 手改残留，不是配置 | 想要就单独加 MANIFEST 行（`[stale]`） |
| `/boot`、内核、firmware | 不走配置层，走镜像/引导流程 | `手册.md`（分区/引导）与 `scripts/{make-image,make-gpt-image,pull-firmware}.sh` |
| `~/niri-src/target/`（1.8 GB） | 构建产物，可重建 | 直接 `cargo build --release` |

---

## 8. 重建流程（配合仓库其它部分）

1. **装基线 rootfs**：`rootfs/`（11-13 alarm 基线）或 `scripts/make-image.sh` / `make-gpt-image.sh` 产出的镜像。
2. **应用配置层**：`sudo ./apply-overlay.sh --root /mnt/rootfs`（或在 chroot 里 `--root /`）。
3. **装包**：按 `手册.md` 的包列表（niri、dms/dux-shell、ly、alsa-ucm、字体等）。`niri-duo` 是自建分支，**编译与部署步骤见 `手册.md` §9.3**；`niri-duo` 与 `duopad` 都不是 pacman 包：
   - `niri-duo` ← `local-bin/niri-duo`（`sha256sum -c local-bin/SHA256SUMS` 后 `install -Dm755` 到 `/usr/local/bin/niri-duo`；想重编就 `tar xzf local-bin/niri-src.tar.gz -C ~/niri-src` 后按 `手册.md` §9.3 走）；
   - `duopad` ← `local-bin/files/home/brejce/duopad`（即 `files/home/brejce/duopad`，`apply` 会自动装）；
   - `~/niri-src` ← `tar xzf local-bin/niri-src.tar.gz -C ~/niri-src`（要重编 niri-duo 时）。
4. **中文输入（可选）**：`sudo pacman -S --needed fcitx5 fcitx5-chinese-addons fcitx5-gtk`，其余（配置、开机自启、`LANG=C.UTF-8`）已由第 2 步的 `apply` 落好，注销重登即生效。完整说明与验证清单见 `FCITX5.md`。
5. **开机启用**：`.wants/` symlink 已随 `apply` 落盘，等于已 enable；`sudo ./apply-overlay.sh --enable-units` 可再补 daemon-reload。
6. **首次启动自检**：
   ```bash
   systemctl --failed                      # 应该干净（dms 的用户单元可能崩，见 §5-3）
   systemctl is-enabled dsi2-on fan-auto tty-utf8 ly@tty1
   cat /sys/class/drm/card0-DSI-2/status   # 期望 on
   aplay -l                                # 期望 ELIZA / RetroidPocket I2S
   niri validate -c ~/.config/niri/config-duo.kdl
   cat /proc/swaps                         # zram0 在不在（§5-1 的 warning 会不会出现）
   ls -l /dev/uinput                       # root:input 0660
   ```
7. **WiFi**：拿到 PSK 后按 `files/optional/secrets/RECOVER.md` 放进 `system-connections/`（`chmod 600`）。

---

## 9. 维护（改了设备怎么办）

```bash
cd ~/Project/rpduo-linux/rootfs-overlay

# 1) 在设备上改完配置后，把它拉回来（自动重算 mode/sha256、缺失的行会被剔除并告警）
./pull-overlay.sh

# 2) 看差异（仓库已 git init）
git diff -- files/ MANIFEST.tsv

# 3) 新增一个要纳管的文件：MANIFEST 追加一行，再 pull 一次
#    <绝对路径>\t000\t-\t<说明>       ← mode/sha 先占位，pull 会填真值
$EDITOR MANIFEST.tsv && ./pull-overlay.sh

# 4) 刷新大件（改了 niri 源码重编后）
./pull-overlay.sh --local-bin
```

约定：

- **设备是真源**。要改配置就在设备上改，然后 `pull`；不要在 `files/` 里手改（下次 `pull` 会覆盖）。
- **不要 commit `local-bin/`**（已在 `.gitignore`），但别删它。
- `MANIFEST.tsv` 里的 sha256 是"设备当前状态"的指纹；`pull` 后如果某行 sha 变了，说明设备上真的改了，不是噪音。
- 需要 root 才能读的东西（PSK、shadow）走 `files/optional/secrets/` + `[optional-secret]`，绝不进 `files/` 主体。
- ⚠️ **本地增补行（fcitx5）与 `pull` 的顺序**：设备还没装 fcitx5 时跑 `pull`，会删掉 `~/.config/fcitx5/*` 两行、并把 `config-duo.kdl`/`niri-duo-session` 覆盖回设备旧版。正确顺序：**装包 → `apply` → 上机验证 OK → 需要固化时再 `pull`**。

---

## 10. 本次交付的验收记录（2026-11-26）

| 检查 | 结果 |
|---|---|
| `bash -n apply-overlay.sh` / `bash -n pull-overlay.sh` | ✅ 通过 |
| MANIFEST 每条 sha256 与 `files/` 磁盘一致 | ✅ 44 个文件全对 |
| 独立复核：直接问设备 `sha256sum`+`stat -c %a` | ✅ 58/58 一致（含 14 个 symlink 的目标） |
| `./pull-overlay.sh` 实跑 | ✅ 58 行 / 430,258 B，一次 ssh 拉完 |
| `./pull-overlay.sh --local-bin` 实跑 | ✅ `niri-duo` 161,277,696 B / `niri-src.tar.gz` 2,635,310 B + `SHA256SUMS` 校验通过 |
| `./apply-overlay.sh --root /tmp/ovtest --dry-run` | ✅ 43 文件 + 14 symlink，跳过 stale 1（合计 58 = 43+14+1） |
| `./apply-overlay.sh --root /tmp/ovtest` 实装 | ✅ 43 文件 + 14 symlink，模式/sha/target 与 `files/` 全等；连跑两次树指纹不变（幂等） |
| 缺失 / 需 root 未拉到 | ⚠️ 仅 WiFi PSK（`0700 root` 目录），见 `files/optional/secrets/RECOVER.md` |

### 追加：fcitx5 增补（task-14，2026-11-26，离线验证）

| 检查 | 结果 |
|---|---|
| MANIFEST 变为 68 行（51 文件 + 16 symlink + 1 stale） | ✅ 每行 4 字段，sha256 全部与 `files/` 一致 |
| `./apply-overlay.sh --root /tmp/ovt14 --dry-run` | ✅ 59 个 would 动作（45 install + 14 ln；stale 1 跳过） |
| `./apply-overlay.sh --root /tmp/ovt14` 连跑 3 次 | ✅ 树指纹（路径+模式+sha+link 目标）完全一致；fcitx5 两文件 644、session 755 |
| `niri validate`（把本地 `config-duo.kdl` 喂给设备上的 `niri-duo validate -c /dev/stdin`） | ✅ `config is valid` |
| 设备侧 | 只读：未装包、未写文件（`pacman -Ss/-Si` 只读本地 db） |

## 11. 中文输入 → 见 `FCITX5.md`

装包命令、生效步骤、`fcitx5-diagnose` 自检、排错表、`pull` 顺序坑、回滚、**待真机验证清单**都集中在 `FCITX5.md`，本文件不重复。
