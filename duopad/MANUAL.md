# duopad 使用手册

> Retroid Pocket 掌机的**下屏全屏键盘 + 触摸板**，splitkey（Android）的 Linux 移植。
> 2026-11-27 定稿，对应当前 `src/`（已部署到掌机，含按键振动）。
>
> 快速开始见 [README.md](README.md)，布局设计取舍见 [LAYOUT-NOTES.md](LAYOUT-NOTES.md)。

![字母层实拍（build/duo-live2.png）](docs/screenshot-alpha.png)

---

## 1. 它是什么

掌机上屏（桌面/游戏）不动，下屏 DSI-2（1280×960）铺一块全屏键盘：

- 触摸 → 一台 uinput 虚拟键盘/鼠标 → **上屏的焦点窗口**，和物理键盘完全等价。
- **只发 ASCII 键码**；中文输入交给上屏的 fcitx5（下屏不需要中文键盘）。
- 触摸板 = 鼠标（移动 / 左右中键 / 滚轮），手势照搬 Android 版。
- 下屏没有物理按键，所以按键有**振动反馈**。

## 2. 掌机上的日常操作

服务是 **systemd user 服务** `duopad.service`：

```
ExecStart=/home/brejce/duopad --output DSI-2
Environment=WAYLAND_DISPLAY=wayland-1
Restart=always（drop-in 20-restart.conf）
```

| 想干什么 | 命令 |
| --- | --- |
| 看状态 | `systemctl --user status duopad` |
| 重启 | `systemctl --user restart duopad` |
| 跟日志 | `journalctl --user -u duopad -f` |
| 取一张下屏截图 | `WAYLAND_DISPLAY=wayland-1 XDG_RUNTIME_DIR=/run/user/$(id -u) grim -o DSI-2 /tmp/duo.png` |

`grim` 在 ssh 里**必须带 `WAYLAND_DISPLAY` 和 `XDG_RUNTIME_DIR`**，否则报 `failed to create display`。

## 3. 界面分区

```
┌────────────────────────────────────────────────────────────┐
│ ┌──────── 触摸板 165,9 948×445 ────────┐  ┌── 滚轮条 ──┐  │
│ │ [⤢]                                   │  │     ▲      │  │
│ │                                       │  │    ▬▬▬     │  │
│ │                                       │  │     ▼      │  │
│ └───────────────────────────────────────┘  └────────────┘  │
│ ┌X ┐ ┌────────────────────── 11.4u ─────────────────────┐  │
│ │PAD│ │ q w e r t y u i o p                    ⌫(图标) │  │
│ │ESC│ │  a s d f g h j k l            Enter            │  │
│ │TAB│ │ Shift z x c v b n m , ↑ .                      │  │
│ └───┘ │ Ctrl Mod Alt [空格] &123 ← ↓ →                  │  │
│       └──────────────────────────────────────────────────┘  │
└────────────────────────────────────────────────────────────┘
```

- **左竖列**（x 15–155，y 15–454）：`X` 退出程序、`PAD` 切全屏触摸板、`ESC`、`TAB`。
- **主键区**：4 行，每行 y 见 §11；底行 8 键，箭头和上一行的 `, ↑ .` 三列对齐。
- **触摸板**（165,9，948×445）：左上角 [⤢] 是放大按钮，点一下触摸板铺满全屏（再点回来）。
- **滚轮条**（1123–1265）：手指在上面上下拖 = 滚轮，与触摸板双指滚动等价。

## 4. 键位

### 4.1 字母层（44 键）

| 行 | 键 |
| --- | --- |
| 1 | `q w e r t y u i o p`（顶上数字 1–0 是长按直出）+ 回退图标（1.4u） |
| 2 | `a s d f g h j k l`（整行右移半个键）+ `Enter`（2.0u） |
| 3 | `Shift`(1.4u) `z x c v b n m` `,` `<` `↑` `.` `>` |
| 4 | `Ctrl`(1.4u) `Mod`(1.0u) `Alt`(1.0u) `空格`(4.33u) `&123`(1.0u) `←` `↓` `→` |

### 4.2 符号层（43 键，点 `&123` 进入，见 [screenshot-symbol](docs/screenshot-symbol.png)）

| 行 | 键 |
| --- | --- |
| 1 | `1 2 3 4 5 6 7 8 9 0`（副标签 `! @ # $ % ^ & * ( )`）+ 回退图标 |
| 2 | `- = [ ] \ ; , . /` + `Enter` |
| 3 | `Shift` `'` `~` `?` `!` `"` `:` `(` `)` `↑` |
| 4 | 与字母层底行相同（`ABC` 回字母层） |

> 第 3 行是 Android 版 `¥ … — • ° × ÷` 七个 Unicode 键的替代：本移植只发 ASCII keycode，
> 所以放 ASCII 标点 `? ! " : ( )`；**中文输入法下 fcitx 会转成 `？！“”：（）`**。
> `↑` 占第 10 列，正好在底行 `↓` 的正上方。

### 4.3 按键行为

| 操作 | 效果 |
| --- | --- |
| 点一下字母 | 出该字符（Shift 生效时发 shift 组合，即大写 / 副字符） |
| **长按 400ms** | 有副标签的键 → **直出副标签**（如 `q` → `1`，`1` → `!`）；空格/⌫/方向键 → 连发（每 55ms） |
| 点 `Shift` / `Ctrl` / `Alt` / `Mod` | 三态循环：**armed**（下次有效，用完自动清）→ **locked**（一直有效）→ **off** |
| 按住修饰键再用别的键 | 只在出键那一刻成对发送，设备侧不留状态 |
| `Mod` | = Super / Windows 键（`KEY_LEFTMETA`） |
| `&123` / `ABC` | 切换符号层 / 字母层（两层底行都保留） |
| `X` | 退出 duopad（下屏回到 compositor） |
| `PAD` | 全屏触摸板 ↔ 键盘 |

抬起时手指还在原键上才触发（滑出去即取消）；所有键都是**按下就振动**，不等抬起。

## 5. 触摸板

| 手势 | 效果 |
| --- | --- |
| 单指滑动 | 移动鼠标（惯性会停，一碰即停） |
| 单指单击 | 左键 |
| 双击（320ms 内第二下）后按住拖 | 左键拖拽 |
| 双指上下/左右滑 | 滚轮（10px 起锁方向，40px = 一格，带惯性） |
| 双指点按 | 右键 |
| 三指点按 | 中键 |
| 三指左右滑（>90px） | `Alt+Tab` / `Alt+Shift+Tab`（右滑为反向） |
| 三指上下滑 | 丢弃（Linux 没有任务视图/回桌面） |

- 在**滚轮条**上拖动 = 垂直滚轮，不移动指针。
- 触摸板点击（左/右/中/拖动）也会振动，比按键长 6ms。

## 6. 振动反馈

- 设备：`aw86927-haptics`（本机 `/dev/input/event7`），能力只有 `FF_RUMBLE`；按设备名找，不写死 event 号。
- 强度 **50%**（`0x8000`，满档是 `0xffff`），时长默认 **45ms**。
- 时长环境变量 `DUOPAD_HAPTIC_MS`（毫秒，`0` = 关闭），改完重启服务生效。
- 自检：`./duopad --probe-haptics`（不需要 compositor），会打印节点并振三下。

实现注意：驱动是 `input_ff_create_memless` 薄壳，play 回调只在振幅变化时才驱动芯片，而 memless 的
`EV_FF value=0` 不会回调驱动（直接停会一直振）。所以预传一个 0 振幅 effect，停时先 abort 正在播的、
再播 0 振幅 effect 把 level 拉回 0 —— 见 `src/input/haptics.cpp` 的 `stop()`。

## 7. 构建、安装、升级

### 构建（宿主交叉编译）

依赖：clang + lld、aarch64 sysroot（默认 `../sysroot`，可用 `-DDUOPAD_SYSROOT=<path>` 覆盖）、wayland-client、libm。

```sh
cd duopad
cmake -B build && cmake --build build
file build/duopad        # ELF 64-bit LSB pie executable, ARM aarch64
```

宿主上想只看布局/截图（不需要 wayland）：

```sh
clang++ -std=c++17 -O2 -Isrc tools/render_dump.cpp src/layout.cpp src/render.cpp -o build/rd
./build/rd out.ppm        # 字母层 + 几何断言
./build/rd out.ppm s      # 符号层
./build/rd out.ppm k      # 打印每个键的矩形（跳过断言）
```

### 首次配置（只需一次）

```sh
scp -r scripts brejce@192.168.110.250:/tmp/duopad-scripts
ssh brejce@192.168.110.250 'sudo /tmp/duopad-scripts/install-device.sh'   # udev + input 组
```

用户 `brejce` 在 `input` 组、`/dev/uinput` 是 `crw-rw---- root:input`，才能独占触摸并注入按键。

### 升级部署（日常）

```sh
# 本机
scp build/duopad rpduo:/home/brejce/duopad.new
ssh rpduo 'sha256sum /home/brejce/duopad.new'

# 掌机：备份 → 替换 → 重启
ssh rpduo 'cp -p /home/brejce/duopad /home/brejce/duopad.prev &&
           mv -f /home/brejce/duopad.new /home/brejce/duopad &&
           systemctl --user restart duopad &&
           journalctl --user -u duopad -n 5 --no-pager -o cat'
```

### 回滚

```sh
ssh rpduo 'mv /home/brejce/duopad.prev /home/brejce/duopad && systemctl --user restart duopad'
```

## 8. 自检与排错

### 三个自检开关（都不需要 compositor）

| 命令 | 作用 |
| --- | --- |
| `./duopad --list-outputs` | 列出 compositor 的输出（找 DSI-2 的名字） |
| `./duopad --probe-touch` | 打印下屏触摸的 evdev 节点与 MT-B 支持情况 |
| `./duopad --probe-haptics` | 打印振动马达节点并振三下 |

### 常见问题

| 现象 | 原因 / 处理 |
| --- | --- |
| 启动报找不到输出 | `WAYLAND_DISPLAY` 不对（掌机是 `wayland-1`），或该输出被别的 layer-shell 占着 |
| 下屏触摸没反应 | 用户不在 `input` 组 / `/dev/input/event6` 权限不够；跑 `--probe-touch` 看名字（`DUOPAD_TOUCH_NAME` 可覆盖） |
| 上屏收不到按键 | `/dev/uinput` 权限；或窗口没焦点（duopad 只注入到焦点窗口） |
| 按键偶发丢失 | uinput 注入太快，`DUOPAD_UINPUT_DELAY` 调大（毫秒，默认 500） |
| 没有振动 | 日志里应为 `duopad: 按键振动 /dev/input/event7（45ms…）`；没有则是 `aw86927-haptics` 节点没找到；`DUOPAD_HAPTIC_MS=0` 会关闭 |
| 振动一直不停 | 只可能是旧版（memless 的 `EV_FF value=0` 坑），升级到含 `Haptics::stop()` 的版本 |
| 截图失败 | 见 §2，`grim` 要带 wayland 环境变量 |

日志关键字：`独占触摸`、`按键振动`、`没有振动设备`、`uinput`。

## 9. 工作原理

```
下屏触摸 /dev/input/event6 (bottom_touchscreen)
  │  evdev + EVIOCGRAB（独占，niri 拿不到；否则 niri 只把触摸映射到第一个输出）
  ▼
duopad 进程
  ├─ 键区命中 → Keyboard → uinput「duopad virtual input」（全量 EV_KEY）
  ├─ 触摸板   → REL_X/Y + BTN_LEFT/RIGHT/MIDDLE + REL_WHEEL/HWHEEL
  ├─ 滚轮条   → REL_WHEEL
  └─ aw86927-haptics (/dev/input/event7) ← FF_RUMBLE
  ▼
上屏焦点窗口（wayland-1）
```

- **为什么自己读 evdev**：niri 只把触摸屏映射到第一个输出，且 duopad 需要拿到未加速的原始多点位置
  做手势状态机——所以按设备名打开、`EVIOCGRAB` 独占、自己解析 MT-B（协议 B），再统一走 uinput。
- **单台 uinput 设备**：键盘和鼠标都从同一台 `duopad virtual input` 出，焦点窗口只会看到一台。
- **渲染**：纯软件光栅（PPM/ARGB），字号来自 `src/font_maple.h` 的 8×16 / 16×32 ASCII 点阵，
  图标是 `src/icons.h` 里的 1-bit 掩码；没有阴影/抗锯齿。
- **主循环**：一个 `poll` 等 wayland fd + 触摸 fd，超时取「下一个要发生的定时事件」
  （长按 400ms、连发 55ms、触摸板惯性、振动收尾）。

## 10. 源码结构

| 文件 | 职责 |
| --- | --- |
| `src/main.cpp` | 参数、事件循环、触摸路由、按下/长按/连发、振动调度 |
| `src/wayland.cpp/.h` | layer-shell 全屏窗口（OVERLAY）、输出绑定、双 shm 缓冲 |
| `src/layout.cpp/.h` | 两层键位数据 + 几何算法（单位宽度、居中底行、触摸板/滚轮/缩放按钮矩形） |
| `src/render.cpp/.h` | 软件光栅：圆角键、点阵文字、图标掩码、三态高亮 |
| `src/touchpad.cpp/.h` | 手势状态机（点按/双击拖/双指滚动/三指、惯性） |
| `src/keys.cpp/.h` | 粘滞修饰键三态、字符/键码注入 |
| `src/input/uinput_device.*` | uinput 设备封装（400+ EV_KEY 全量） |
| `src/input/uinput_kbd.*` | 键盘注入：字符 → keycode，修饰键成对按下/抬起 |
| `src/input/uinput_mouse.*` | 鼠标注入：REL_X/Y、按键、滚轮 |
| `src/input/touch_evdev.*` | 按名字找触摸节点、独占、解析 MT-B |
| `src/input/haptics.*` | 振动马达：FF_RUMBLE 上传/播放/收尾 |
| `src/font_maple.h` | 点阵字模（8×16 / 16×32，ASCII 0x20–0x7E，唯一文字来源） |
| `src/icons.h` | 方向键 / 回退键图标（45×45 1-bit 掩码，`tools/gen-icons.sh` 生成） |
| `src/evdev.h` | 用到的 evdev 常量 |
| `scripts/` | `install-device.sh`（udev + input 组）、`make-tty-font.py`（字模生成） |
| `tools/render_dump.cpp` | 宿主离屏渲染 + 几何自检 |
| `tools/gen-icons.sh` | SVG → 1-bit 掩码（rsvg-convert + ImageMagick + python3） |
| `tools/mt_selftest.cpp` | MT-B 解析自测 |
| `assets/icons/` | 图标 SVG 源文件 |

## 11. 布局几何（速查）

- 基准：`PAD=15`、`GAP=11`、`ROW_H=1.13`、`BOTTOM=10`、`LEFT_WIDTH=1.4`；
  `unit_w=100`、`key_h=113`、主区行宽 `full_w=1250`（15–1265）。
- 主区 4 行 y：`465–578`、`589–702`、`713–826`、`837–950`（每行都是 113 高）。
- 左竖列 x 15–155：`X 15–117`、`PAD 128–229`、`ESC 240–342`、`TAB 353–454`。
- 底行 x：`Ctrl 15–155`、`Mod 166–266`、`Alt 277–377`、`空格 388–821`、`&123 832–932`、
  `← 943–1043`、`↓ 1054–1154`、`→ 1165–1265`。
  **对齐规则**：空格右缘 = `n` 右缘，`&123` 左缘 = `m` 左缘，`←↓→` 分别正对上一行 `, ↑ .`。
- 触摸板 `165,9,948×445`；滚轮条 `1123–1265, 9–454`；放大按钮 `52×52 @ 179,23`。
- 底行参与「居中」而不参与「键宽基准」：`max_units/max_cols` 只看前三行，所以底行可以自由加键
  而不反压其它行。

## 12. 已知限制 / 未验证

- **只支持 ASCII**：点阵字只有 0x20–0x7E，`ascii_to_key()` 也只映射 ASCII；Unicode 字符（¥ ° × 等）打不出。
- 触摸板手感（速度/惯性/40px 一格）是安卓原值换算，没在真机上长期调过。
- 独占 evdev 意味着 niri 收不到下屏触摸——这正是想要的；但也意味着触摸板手势和 niri 的触摸手势不能共存。
- 双 shm 缓冲没有 release 事件处理（够用，但理论上可能丢帧）。
- **未验证**：振动强度手感（当前 50%，真机主观）、长时间使用的发热、USB-C/无线充电等（见 rpduo-linux 文档）。
- 中文标点依赖上屏 fcitx5 的行为（英文模式就是 ASCII 标点）。

## 13. 变更记录

**2026-11-27**
- 底行重排：`&123` 移到空格右边，原槽位给 `Alt`、原 `Alt` 给新 `Mod`（Super）；
  `Ctrl`/`Shift` 同宽 1.4u，空格 4.33u，右缘对齐 `n` 键；箭头全 1.0u 与标准键同大。
- `Shift` 行删掉 `/`（符号层本来就有），原 `,` 位置换成 `↑`。
- 方向键/回退键改成 chevron 图标（45×45，SVG → 1-bit 掩码）。
- 符号层第三行补 `? ! " : ( )` + `↑`（替代 Android 的 7 个 Unicode 键）。
- 标签改名：`ENT`→`Enter`、`Win`→`Mod`、`SHIFT`→`Shift`；`DEL` 改为回退图标。
- 部署到掌机（rpduo），`grim` 实拍与本地渲染逐键一致。
- 新增振动反馈：`aw86927-haptics` 的 `FF_RUMBLE`，按下即振，默认 45ms / 50% 强度，
  `DUOPAD_HAPTIC_MS` 可调，`--probe-haptics` 自检。
