# 中文输入：fcitx5 落地说明

> 目标：**装一次包 + 跑一次 `apply-overlay.sh`**，注销重登即可用中文输入，不需要手改任何配置文件。
> 对应共享任务 task-14。相关 overlay 文件已在 `MANIFEST.tsv` 里（第 12/13 行附近、以及 `config-duo.kdl`、`niri-duo-session` 两行的「本地增补」字样）。

## 0. 设备现状（2026-11-26 只读实测）

| 项目 | 现状 | 结论 |
|---|---|---|
| 输入法包 | 一个都没装（`pacman -Q \| grep -iE 'fcitx\|ibus'` 为空） | 需要装 |
| `LANG` | 运行中的 niri 进程 `LANG=C`，内核/会话都是 C | 中文会出问题，需要 UTF-8 |
| `locale -a` | 只有 `C` / `C.utf8` / `POSIX`（**没有 zh_CN.UTF-8**，`/etc/locale.gen` 空） | 用现成的 `C.UTF-8`，**不需要** locale-gen |
| 合成器 | niri 26.04 (`v26.04-modified`)，二进制里 `zwp_text_input_manager_v3` 出现 125 次 | **原生支持 text-input-v3**，Wayland 应用无需 im module |
| XWayland | `xorg-xwayland` **未装** | 没有 X11 程序 → `XMODIFIERS` 目前是空转，只为将来兼容保留 |
| 中文字体 | 只有 `MapleMono-NF-CN-{Regular,Bold}.ttf`（`fc-list :lang=zh` = 2） | 够用 |
| dbus / qt6-base | dbus 1.16.4-1、qt6-base 6.12.0-5 已装 | fcitx5 依赖满足 |
| 磁盘 | `/` 93G 可用 | 装 qt6-webengine 无压力 |

## 1. 装包（照抄即可）

**最小可用集（推荐）**：

```bash
sudo pacman -S --needed fcitx5 fcitx5-chinese-addons
```

**加上 GUI 配置工具 / 老 GTK 程序兜底（也推荐）**：

```bash
sudo pacman -S --needed fcitx5 fcitx5-chinese-addons fcitx5-gtk
```

为什么是这几个：

| 包 | 版本（设备仓库） | 下载 / 安装 | 作用 | 要不要 |
|---|---|---|---|---|
| `fcitx5` | 5.1.23-1 | 8.32 / 20.79 MiB | 核心 + **Wayland 前端**（text-input-v3）+ 配置框架 | 必须 |
| `fcitx5-chinese-addons` | 5.1.15-2 | 约 5.3 MiB 安装 | **拼音引擎**（`pinyin` improve 词库）、双拼、云拼音 | 必须 |
| `fcitx5-qt` | 5.1.16-2 | 2.33 MiB | Qt5/Qt6 集成。**不是手动装的**：`fcitx5-chinese-addons` 的依赖自动带入 | 自动 |
| `fcitx5-gtk` | 5.1.7-1 | 516 KiB | GTK2/3 im module，只有 X11/XWayland 的 GTK 程序才真用得上；装了无副作用 | 建议 |
| `fcitx5-configtool` | 5.1.16-3 | 456 KiB / 2.72 MiB | 图形配置界面（`fcitx5-configtool`）；纯命令行改文件可以不装 | 可选 |
| `fcitx5-rime` | — | — | 想要 RIME 方案时再装 | 可选 |

> ⚠️ 唯一大件：`fcitx5-chinese-addons` 硬依赖 **`qt6-webengine`**（6.140.0-1，下载 **81.62 MiB** / 安装 **272.88 MiB**，设备未装）。这是上游打包决定的成本，不是我们引入的；桌面本来就是 Qt6（dms/Quickshell），装完对其它东西无害。总占用约 **300 MiB**，磁盘 93G 可用，可忽略。

## 2. 应用 overlay（一次）

```bash
cd <仓库>/rootfs-overlay

# 先看它要写哪些文件（不写盘、不联网）
./apply-overlay.sh --dry-run

# 真写（需要 root；只碰 MANIFEST 里的路径）
sudo ./apply-overlay.sh
```

这一次会落下 4 处改动：

| 路径 | 改动 | 作用 |
|---|---|---|
| `~/.config/fcitx5/profile` | 新增（644） | 输入法组：`keyboard-us` + `pinyin`，默认英文，`Ctrl+Space` 切中文 |
| `~/.config/fcitx5/config` | 新增（644） | 触发键仍是 **Control+space**（未改默认）；每窗口独立输入状态；内联预编辑 |
| `~/.config/niri/config-duo.kdl` | 新增 1 处 `spawn-at-startup "fcitx5" "-d"` | 会话启动即拉起 fcitx5 守护进程（位置在原有 spawn 注释块后、`hotkey-overlay` 前） |
| `/usr/local/bin/niri-duo-session` | 新增 3 个 `export` | `LANG=C.UTF-8`、`LC_CTYPE=C.UTF-8`、`XMODIFIERS=@im=fcitx` |

`profile` 内容就是 fcitx5 的标准格式，想调默认输入法（比如开机即拼音）把 `DefaultIM=keyboard-us` 改成 `DefaultIM=pinyin` 即可——我们**故意保留上游默认**，不改你的习惯。

> 单屏回退配置 `~/.config/niri/config.kdl` **没有**加这行（只有 `niri-duo-session` 用的 `config-duo.kdl` 加了）。万一你手动用回退配置起 session，输入法需要自己 `fcitx5 -d`；这样改是为了只动真正在用的那份配置。

## 3. 生效与使用

```bash
# 1) 注销 → 重登（ly）。这样 niri 会读到新 config-duo.kdl，session 脚本的新环境变量也才生效
# 2) 重登后在任意输入框按 Ctrl+Space 切到「拼音」
# 3) 状态查询
fcitx5-remote          # 0=关闭 1=未激活 2=中文（pinyin 激活）
fcitx5-remote -o       # 临时打开
fcitx5-remote -c       # 临时关闭
```

不想注销的临时验证（当前会话还是 `LANG=C`，所以要先补环境变量）：

```bash
export LANG=C.UTF-8 LC_CTYPE=C.UTF-8
fcitx5 -d
```

## 4. 自检

```bash
# 关键几行：Wayland 前端有没有起来、LANG 对不对、text-input-v3 有没有被合成器提供
fcitx5-diagnose 2>&1 | grep -iE 'wayland|text-input|LANG|Frontend|DISPLAY' 

# 进程与版本
pgrep -a fcitx5; fcitx5 --version

# 合成器确实支持 text-input-v3
strings /usr/local/bin/niri-duo | grep -c zwp_text_input_manager_v3   # 应 >>> 0（实测 125）
```

`fcitx5-diagnose` 里应该看到 `Frontend: Wayland ... running` 且 **没有** `ERROR` 级别的 X11/DBus 报错（会有 X11 相关 WARNING，正常，因为没装 XWayland）。

## 5. 排错

| 症状 | 原因 / 处理 |
|---|---|
| Ctrl+Space 完全没反应 | `pgrep fcitx5` 有没有？没有就 `fcitx5 -d` 看报错；再看 niri 有没有加载配置：`niri validate -c ~/.config/niri/config-duo.kdl` |
| fcitx5 起来就退，日志说连不上 Wayland | 只在 SSH 里裸跑才会这样（没有 `WAYLAND_DISPLAY`）；在桌面会话里跑正常 |
| 应用里没有候选框，英文能打中文打不出 | 该应用不是 Wayland 原生（但设备没 XWayland，理论上不存在）；或它不支持 text-input-v3 → 只能换应用/等上游 |
| 中文显示为方块/乱码 | 先确认 `echo $LANG` 是 `C.UTF-8`；再看 `fc-list :lang=zh` 是否非空（应该 2 条 maple） |
| 候选框跑到屏幕角落 | 极老的 fcitx5 + wlroots 组合的坑；5.1.23 + niri 26.04 实测正常，若出现记 issue |
| 装完中文输入正常但菜单变英文 | 正常：`C.UTF-8` 不带中文翻译（本来设备也是英文环境的） |

**不要**设置 `GTK_IM_MODULE` / `QT_IM_MODULE`：Wayland 原生程序靠 text-input-v3 与合成器协商，强制 im module 是 fcitx4 时代的做法，反而会绕过 text-input-v3、导致候选框定位异常。`XMODIFIERS` 只对 XIM(X11) 有效，设备没装 XWayland，所以是空转——保留它是为了将来加 XWayland 时免改脚本。

## 6. 为什么动 `LANG`（唯一"非输入法"的改动）

`/etc/locale.conf` 是 `LANG=C`，且没生成 `zh_CN.UTF-8`。`LANG=C` 时：
- fcitx5 会警告 locale 非 UTF-8，部分程序把中文当字节串处理，终端/CJK 宽度计算错；
- GTK/Qt 程序的文本输入在非 UTF-8 locale 下可能截断。

设备上 `locale -a` 有现成的 `C.utf8`，所以 `niri-duo-session` 里 `export LANG=C.UTF-8` 就够了，**不需要** `locale-gen`、也**不改**系统全局 `/etc/locale.conf`（只影响这个桌面会话）。

副作用：排序/大小写折叠仍按 C 规则（本来就是），界面语言仍是英文。如果你想让整个系统（含 tty）都是 UTF-8，那是另一件事：改 `/etc/locale.conf` 为 `LANG=C.UTF-8` 即可，但本项目默认不做。

## 7. ⚠️ 与 `pull-overlay.sh` 的顺序坑

本 overlay 有两种内容：

1. **设备真源镜像**——`pull-overlay.sh` 从设备拉回来的真实文件；
2. **本地增补**——这次 fcitx5 的 4 处（设备上还不存在）。

设备**还没装包/还没 apply** 之前跑 `pull-overlay.sh` 会：把 MANIFEST 里 `~/.config/fcitx5/*` 两行**删掉**（设备没有这个文件），并把 `config-duo.kdl`、`niri-duo-session` **覆盖回设备旧版**（丢掉 spawn 与 env）。

正确顺序：**装包 → apply → 上机验证 OK → 需要固化时再 pull**。若只是想备份设备现状，先 `git stash`/`git diff` 留个本地提交（或 `cp -a rootfs-overlay /tmp/ov-backup`）。

## 8. 回滚

```bash
# 右键关掉（当前会话）
fcitx5-remote -e          # 退出 fcitx5

# 恢复配置：删两行 spawn/env（或用 git 里 apply 之前的版本覆盖）
rm -rf ~/.config/fcitx5

# 卸包（会连带卸掉 qt6-webengine、fcitx5-qt）
sudo pacman -Rns fcitx5 fcitx5-chinese-addons fcitx5-gtk
```

## 9. 待真机验证清单（本次只能离线验证，未上机）

- [ ] `sudo pacman -S ...` 装包成功，无依赖冲突（尤其 qt6-webengine）
- [ ] 注销重登后 `pgrep fcitx5` 有进程，且 `echo $LANG` = `C.UTF-8`
- [ ] 终端里 Ctrl+Space 切拼音、打中文、候选框跟随光标位置
- [ ] 浏览器/GTK4 程序里中文输入正常
- [ ] `fcitx5-diagnose` 无 ERROR；Wayland 前端 running
- [ ] dms（Quickshell）不因 fcitx5 崩溃次数增加（现状是反复自动重启）
- [ ] 内存：fcitx5 常驻 RSS（预期 50–100 MiB）在 8G 上无感
- [ ] 触屏上屏（DuoPad 键盘）+ fcitx5 候选框不抢焦点

## 10. 本次已做的离线验证

| 检查 | 结果 |
|---|---|
| `bash -n apply-overlay.sh` / `pull-overlay.sh` | ✅ 通过（未改动脚本） |
| MANIFEST 60 行、每行 4 字段 | ✅ 46 文件 + 14 symlink，sha256 全部与仓库内文件一致 |
| `apply-overlay.sh --dry-run --root /tmp/ovt14` | ✅ 59 个 would 动作（45 install + 14 ln，stale 的 `dms/outputs.kdl` 故意跳过） |
| `apply-overlay.sh --root /tmp/ovt14` 连跑 3 次 | ✅ 树指纹（路径+模式+sha+link 目标）完全一致，fcitx5 两文件 644、session 755 |
| `niri validate -c /dev/stdin`（用设备上的 `niri-duo` 校验本地 `config-duo.kdl`） | ✅ `config is valid`（include 警告是因为 stdin 相对路径，正常） |
| 设备侧 | 只读操作，未装包、未写任何文件 |
