# duopad

下屏（DSI-2，1280x960）全屏 split 键盘 + 触摸板。界面照 [splitkey](../splitkey) 抄：
左竖列 X/PAD/ESC/TAB、主区四行错列键、上方触摸板 + 右侧滚轮条、左上角缩放按钮。
触摸按键、触摸板手势 → **一台 uinput 设备同时当键盘和鼠标** → 上屏焦点窗口直接收到。
只处理 ASCII/键码；中文由 fcitx5 走上屏输入法，这里不碰。

> 完整使用手册（键位/手势/振动/安装/排错/原理）：**[MANUAL.md](MANUAL.md)**；
> 布局设计取舍记录：[LAYOUT-NOTES.md](LAYOUT-NOTES.md)；
> 搬到 Armada 上跑（双屏 gamescope + Decky 插件）的调查手册：**[ARMADA.md](ARMADA.md)**。

## 构建

宿主机交叉编译到 aarch64，`CMakeLists.txt` 里已经把工具链写死（clang `--target=aarch64-linux-gnu`
+ sysroot `../sysroot` + `-fuse-ld=lld`），先按仓库根 README「外部资源」生成
`src/font_maple.h`，然后：

```sh
cd duopad
cmake -B build && cmake --build build
file build/duopad     # ELF 64-bit LSB pie executable, ARM aarch64
```

依赖：wayland-client + **libX11 / x11-xcb / xcb**（`--x11` 后端，Armada 下屏用）+ libm。
X11 头从发行版装（pacman `libx11` / dnf `libX11-devel`）。没有 X11 时可删 CMakeLists 里的
`pkg_check_modules(X11 ...)` 并去掉 `src/x11.cpp` 与 `PkgConfig::X11`，wayland 路径不受影响。

依赖只有 wayland-client 和 libm（没有 freetype/xkbcommon 之类）。
wayland 协议代码由 `wayland-scanner`（宿主装的那个）生成 `wlr-layer-shell` 和 `xdg-shell`；
`protocols/virtual-keyboard-unstable-v1.xml` 只留档，不再生成也不再链接。

## 部署

第一次要在掌机上装 udev 规则 + 模块配置（否则普通用户打不开 `/dev/uinput`）：

```sh
scp -r scripts brejce@192.168.110.250:/tmp/duopad-scripts
ssh brejce@192.168.110.250 'sudo /tmp/duopad-scripts/install-device.sh'
```

`install-device.sh` 做的事：装 `/etc/udev/rules.d/99-duopad-uinput.rules`
（`/dev/uinput` → `GROUP="input", MODE="0660"`）、装 `/etc/modules-load.d/uinput.conf`、
`modprobe uinput`、`udevadm control --reload-rules` + `trigger`、检查 `/dev/uinput` 存在、
把运行用户加进 `input` 组（**要重新登录/重启才生效**），最后打印下一步命令。

二进制：

```sh
scp build/duopad rpduo:/home/brejce/duopad/
```

掌机上跑（要点：必须带上 compositor 的 WAYLAND_DISPLAY，`ssh` 进去时不一定有）：

```sh
cd /home/brejce
chmod +x duopad
./duopad --probe-touch                      # 不需要 compositor：查下屏触摸的 evdev 节点
./duopad --probe-haptics                    # 不需要 compositor：查振动马达并振三下
DUOPAD_HAPTIC_MS=80 ./duopad                # 振动时长（默认 45，0 = 关闭）
WAYLAND_DISPLAY=wayland-1 ./duopad          # 默认画在 DSI-2
WAYLAND_DISPLAY=wayland-1 ./duopad --list-outputs   # 输出名排错
WAYLAND_DISPLAY=wayland-1 ./duopad --output DSI-1   # 画到别的输出
```

`--probe-touch` 输出（一行一台设备）：

```
path=/dev/input/event4 name="bottom_touchscreen" ABS_MT_POSITION_X=0..1279 ABS_MT_POSITION_Y=0..959 protocol=B
```

退出码：`0` 找到且打得开、`1` 找到了但打不开（多半是当前用户不在 `input` 组）、`2` 没找到
（这时会把现有输入设备全列出来，用 `DUOPAD_TOUCH_NAME` 指定正确的名字）。

如果报连不上 compositor，再显式给 `XDG_RUNTIME_DIR=/run/user/1000`（按掌机上实际 uid 改）。
文字直接用编译进二进制的 `src/font_maple.h` 点阵字（8x16 / 16x32，ASCII 0x20-0x7E），
运行时不读任何字体文件。
退出：点左上角 `✕` 键。找不到 DSI-2 会打印可用输出名并返回 1。

## 代码

| 文件 | 职责 |
|---|---|
| `src/main.cpp` | 参数、事件循环、触摸路由（zoom 按钮 → 键盘 → 触摸板）、长按连发、换层 |
| `src/wayland.cpp/.h` | 连接、全局绑定、layer surface、shm 双缓冲、wl_touch 转发、`--list-outputs` |
| `src/layout.cpp/.h` | 键位数据（照 `KeyboardLayout.java`）+ 几何（照 `KeyboardView.layout()`）+ 触摸板区（照 `TouchpadView`） |
| `src/render.cpp/.h` | 圆角键帽、触摸板/滚轮条/缩放按钮，配色取 splitkey `Theme.DARK` |
| `src/touchpad.cpp/.h` | 手势状态机（照 `TouchpadView.java`）→ 鼠标动作 |
| `src/keys.cpp/.h` | 粘滞修饰键三态 + 字符→键码 |
| `src/input/touch_evdev.*` | 独占下屏触摸：按设备名找 evdev 节点、`EVIOCGRAB`、解析多点触控协议 B、坐标归一化 |
| `src/input/uinput_device.*` | **唯一**的那个 uinput 设备（名字 `duopad virtual input`）：EV_KEY 全量键码 + EV_REL X/Y/WHEEL/HWHEEL |
| `src/input/uinput_kbd.*` | 按键序列（移植自 switch-ime-term），保留原 ASCII→KEY_* 表；写共享设备 |
| `src/input/uinput_mouse.*` | 鼠标按钮/移动/滚轮（REL_WHEEL/REL_HWHEEL）；写共享设备 |
| `src/evdev.h` | 用到的 Linux evdev 键码 |
| `src/font_maple.h` | 8x16 / 16x32 点阵字，唯一的文字来源（`tools/gen-font.sh` 生成） |
| `src/icons.h` | 键面图标 45x45 掩码（4 个方向 chevron + DEL 回退箭头；`tools/gen-icons.sh` 从 `assets/icons/*.svg` 生成） |
| `scripts/install-device.sh` + 两份配置 | 设备端一次性安装 |
| `tools/render_dump.cpp` | 离屏渲染成 PPM（宿主跑，看布局不用上机）+ 1280x960 几何断言（unitW/keyH/左列/四行/触摸板） |
| `tools/mt_selftest.cpp` | 多点触控协议 B 解析的自检（pipe 喂事件，不需要硬件） |
| `tools/gen-icons.sh` | 从 `assets/icons/*.svg`（chevron-* 与 arrow-left）生成 `src/icons.h`（rsvg-convert + magick） |

从 `KeyboardLayout.java` / `KeyboardView.java` 抄到的数值：`PAD=15`、`GAP=11`、`ROW_H=1.13`、
`BOTTOM=10`、`LEFT_WIDTH=1.4`、`ROW_OFFSET={0, 0.5, 0, 0}`；主区最大行 11.4 单位 + 左列 1.4
= 总 **12.8 单位**，1280 宽 → unitW=100、keyH=113、键盘顶边 y=465。左列四键自顶等分
（X 顶边 15，TAB 底边 = 键盘顶边 - GAP = 454）。字母层每行键数 11/10/11/8，
符号层 11/10/**10**/8（安卓版第三行后 7 个是 ¥ … — • ° × ÷ 这类 Unicode 键，本移植发不出，
换成可打的 ASCII 标点 ? ! " : ( )，中文模式下由 fcitx 转成 ？！“”：（）；空出的第 10 列
放 ↑，和字母层同一列（1054..1154，正好在 ↓ 正上方）。全键盘：字母层 44 键、符号层 43 键。
底行 Ctrl / Mod / Alt / 空格 / &123(ABC) / ← ↓ →：Mod = Super（KEY_LEFTMETA），空格 4.33 单位（右边缘
对齐 n 键的右边缘，388..821），&123 和三个方向键都是标准 1.0 单位宽。
触摸板：`leftInset=165`、`padRight=1113`、滚轮条 1123..1265、上下边距 9、
缩放按钮 52x52 距板面左上各 14（照 `TouchpadView` 的实测常量）+ 10px 圆角。

长按 400ms 后每 55ms 连发（只对空格/⌫/方向键）；字母键长按直出副标签（q 键上的 1）。
修饰键粘滞：点一次 armed（一次性），再点 locked，再点 off；修饰键在目标键按下前后成对 send。

## 触摸板手势（照 TouchpadView）

| 手势 | 动作 |
|---|---|
| 1 指滑动 | 指针相对移动（位移 <1px 攒着，不丢） |
| 1 指点按 | 左键单击 |
| 1 指双击不松 | 拖动（左键按住） |
| 2 指滑动 | 滚动（40px = 1 格，方向锁定 + 惯性衰减 0.93/帧） |
| 2 指点按 | 右键 |
| 3 指点按 | 中键 |
| 3 指横滑 | 左 = Alt+Tab，右 = Alt+Shift+Tab（上一个/下一个应用） |
| 右侧滚轮条 | 垂直滚动 |
| 左上角缩放按钮 / `PAD` 键 | 触摸板全屏 / 恢复（键盘隐藏） |

多指手势结束后留在板上的手指不再移动指针，直到全部抬起（抬指防跳）。

## 为什么自己读 evdev（不走 compositor 的 wl_touch）

niri 把所有触摸设备统一映射到**第一个输出**，没有"哪个触摸属于哪块屏"的概念
（上游限制，PR #1856 未合入）。结果就是：下屏的触摸被当成了对上屏的点击，
duopad 的 layer surface 一条 `wl_touch` 都收不到，同时还多出一堆"点下屏却点到上屏"的鬼点击。

所以 duopad 自己来：

1. 扫 `/sys/class/input/event*/device/name`，按**设备名**找节点（默认 `bottom_touchscreen`，
   `DUOPAD_TOUCH_NAME` 可覆盖），不写死 event 编号；
2. `open(O_RDONLY|O_NONBLOCK)` + `ioctl(EVIOCGRAB, 1)` **独占**这块屏 —— compositor 从此收不到
   它的触摸，鬼点击一起消失；
3. 自己解析 Linux 多点触控协议 B（`ABS_MT_SLOT` / `ABS_MT_TRACKING_ID` / `ABS_MT_POSITION_X/Y`
   + `SYN_REPORT` 成帧），坐标用 `EVIOCGABS(ABS_MT_POSITION_X/Y)` 的 min/max 归一化到
   surface 尺寸（不是写死 0..1279）；
4. 解析出的触点集合按 (id, x, y) 喂给原来的触摸状态机 —— 单指按键命中、多指触摸板手势用的
   仍是同一套 `down/motion/up` 接口，`src/touchpad.cpp` 一行没改；
5. 主循环用一次 `poll()` 同时等 wayland fd 和 evdev fd，evdev 可读就批量读到 EAGAIN，
   不阻塞 wayland dispatch。

找不到设备 / 打不开 / `EVIOCGRAB` 失败时只打一行警告，**退回 compositor 的 `wl_touch` 路径**
（代码保留，能用，只是多指可能又被路由到上屏）。退出时 `EVIOCGRAB, 0` + close。

需要一个不需要 compositor 的检查就用 `./duopad --probe-touch`；
解析逻辑本身有离屏自检：`clang++ -std=c++17 -O2 -Isrc tools/mt_selftest.cpp
src/input/touch_evdev.cpp -o /tmp/mt && /tmp/mt`（用 pipe 喂合成事件，核对多指 down/move/up
与两种坐标范围的归一化）。

## 振动反馈

下屏没有物理按压，按下时给一次短振动，实现在 `src/input/haptics.cpp`。

- 马达是 `aw86927-haptics`（本机 `/dev/input/event7`），evdev 里只有 `FF_RUMBLE`。
  按**设备名**扫节点，不写死 event 编号；找不到就只打一行日志，键盘照常跑。
- 一次反馈 = 上传一个 `FF_RUMBLE` effect（振幅 50%，`0x8000`；满档 `0xffff`）→ `EV_FF(id, 1)` 播 → 到时间收尾。
  **收尾要绕一下**：驱动是 `input_ff_create_memless` 的薄壳，play 回调只在振幅变化时
  才动芯片，而 memless 的 `EV_FF value=0` 不会回调驱动（直接"停"会一直振）。所以另传
  一个 0 振幅 effect，停时先 abort 正在播的、再播 0 振幅 effect 把 level 拉回 0
  （`Haptics::stop()` 里有注释）。
- 触发点：按键**按下**（不等抬起，抬手再震会滞后）、缩放按钮、触摸板点击
  （左/右/中键、双击拖动）——和安卓版一致。
- 强度 50%、时长默认 45ms（安卓「中」档）；时长用 `DUOPAD_HAPTIC_MS` 可调，`0` = 关闭。
- 自检：`./duopad --probe-haptics`（不需要 compositor），打印节点并振三下。

## 与安卓版的差异

| 项 | Android | duopad | 原因 |
|---|---|---|---|
| 输出通道 | `injectInputEvent` / IME 提交 | uinput（EV_KEY / EV_REL） | Wayland 侧没有注入 API，uinput 与 compositor 无关 |
| `⚙` 键 | 打开 SettingsActivity | `PAD` 键：切「全屏触摸板」（等同左上角缩放按钮） | 本移植版没有设置页；这是对 SettingsActivity 的语义替代 |
| 图标标签 ✕/⚙/⇧/⌫/⏎/←/→ | 图形字形 | `X` / `PAD` / `Shift` / 回退图标 / `Enter` / 方向图标 | 点阵字只有 ASCII 0x20-0x7E；⌫ 和 ←/→ 改成 `assets/icons/*.svg` 生成的 1-bit 掩码 |
| `¥ … — • ° × ÷` 7 键 | 通过 IME 提交真字符 | 换成 ASCII 标点 `? ! " : ( )`（第 10 列放 ↑），中文标点交给 fcitx | uinput 只能发 keycode，这 7 个 Unicode 键打不出来 |
| 空格键上的 `EN / 中, / 中，` | 显示当前输入法状态 | 不显示 | 中文由 fcitx5 在上屏管，下屏不知道状态 |
| 中英切换（Ctrl/Alt + 空格） | 本地切 Rime | 直接发 Ctrl+Space | 同上，交给 fcitx5 的热键 |
| `Ctrl+Space` 之类组合键 | 走 META 注入 | 真修饰键先按下再抬起 | uinput 语义，效果一致 |
| 三指上下滑 | 任务视图 / 回桌面 | 不响应 | Linux 没有对应动作 |
| 长按拖动 | 有（备用入口） | 没做，只有双击拖动 | 笔记本式手势里长按拖动是可选入口 |
| 修饰键锁定 | 320ms 内连点第二次才 locked | 点第二下就 locked（固定 0→1→2→0） | 沿用上一版 duopad 的粘滞语义，只是少了双击时间窗 |
| 震动反馈 | 有（Vibrator，25/45/80ms 三档） | 有（`aw86927-haptics` 的 `FF_RUMBLE`，按下就震，50% 强度、默认 45ms） | uinput 没有振动，直接写 evdev FF；没做设置页，只有 `DUOPAD_HAPTIC_MS` |
| 键帽阴影 / 抗锯齿圆角 | 有 | 无 | 软件光栅只有圆角矩形和 alpha 文字 |
| 主题 | 白天/黑夜 | 只有 DARK | 不做主题切换 |
| 文字排版 | Paint 自动缩放 | 点阵字：`pick_scale()` 先降 scale → 换 8x16 → 按宽度截断补 `..` | 点阵字只能整数倍放大 |

## 已知限制 / 未验证

- **已部署到掌机**（`rpduo`，systemd user 服务 `duopad.service`，2026-11-27 起跑的就是本版；
  `grim -o DSI-2` 实拍截图和宿主渲染逐键一致、下屏触摸 `EVIOCGRAB` 正常、`duopad virtual input`
  设备正常出现、按键振动（aw86927 `FF_RUMBLE`，45ms / 50% 强度）正常）。交互手感（触摸板 40px/格、惯性系数等）还是安卓原值，要实际用着调。
  已验证：交叉编译干净通过、aarch64 ELF、qemu 下 `--help` / `--list-outputs`
  路径跑通、宿主离屏渲染出的 PNG 与安卓截图（ASCII 标签）逐键核对、几何自检
  （`tools/render_dump.cpp` 里的 assert：unitW=100 / 键盘顶边 465 / 触摸板 165,9,948,445 /
  滚轮条 1123 宽 142 / 缩放按钮 179,23）。
- **`/dev/uinput` 与 compositor 的实际响应未验证**：只建**一台** uinput 设备
  （`duopad virtual input`，键盘+鼠标能力合一），建立后要等 udev/libinput 认到，
  代码里 sleep 500ms（`DUOPAD_UINPUT_DELAY` 可调）；太短会整串丢键。
- **触摸板手感的数值（40px/格、惯性 0.93、锁定 10px）是安卓的触屏像素值**，直接搬到
  1280x960 上偏灵敏/偏钝都正常，需要真机调。
- **触摸走 evdev 独占，未真机验证**：设备名、`EVIOCGRAB` 权限（要在 `input` 组里）、
  协议 B 的报点顺序都只在离屏自检里验证过；真机上先跑 `--probe-touch` 确认节点和 abs 范围。
- 独占期间 compositor 完全看不到这块屏的触摸，所以**退出 duopad 后**触摸才回到桌面/应用。
- 双 shm 缓冲没跟踪 `wl_buffer.release`（只有两块轮换，重绘频率很低）。
- 只有 ASCII：字母/数字/标点之外一律发不出（中文靠上屏输入法）。
