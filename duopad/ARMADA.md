# Armada 上跑 duopad：调查手册

目标：在 **Armada**（SteamOS-like ARM 掌机发行版）的 Game Mode 里，把 duopad 显示在下屏
（DSI-2）当键盘/触摸板，并给它做一个 Decky 插件按钮（点一下开/关）。

> 调查对象：`github.com/armada-os/armada` main 分支，**2026-11-27** 的源码状态；
> 本机对照：`github.com/brejce/rpduo-linux` 的 `duopad/`。
> Armada 是 prototype 软件，文件会改名/挪位置，引用前先 `git log -1` 看你还差多远。

结论先行：**技术上通，duopad 只需换两个运行参数（输出名、触摸设备名）**；4 个必须真机确认的点见 §5。

## ✅ 实测结果（2026-11-28，机器 Armada 20261109.dfed5d6 / 内核 7.2.6，已全部验证）

**duopad 在 Armada 下屏正常跑起来了**，但路线和 §2 预想的不同：

| 预想 | 实测 | 
|---|---|
| layer-shell OVERLAY 显示 | ❌ 协议全部握手成功（configure→ack→attach→commit），但 **gamescope 3.17.0-ogc1 不重画 shm wayland 客户端的后续帧**：只逐帧交替显示两块 buffer 各自的首帧 |
| `--toplevel`（xdg-shell 全屏）| ❌ 同上：首帧可见，按键高亮/换层 UI 不刷新 |
| **`--x11`（XWayland `:2`）** | ✅ **全功能正常**：按键高亮、换层、触摸板、上屏 Steam 输入都验证通过 |

运行命令（Game Mode 下，一行）：

```sh
XDG_RUNTIME_DIR=/run/user/1000 DISPLAY=:2 DUOPAD_TOUCH_NAME=bottom_touchscreen ~/.local/bin/duopad --x11
```

实测环境事实：

| 项 | 实际值 |
|---|---|
| 下屏 wayland socket | `/run/user/1000/gamescope-secondary → gamescope-1`（这个版本镜像里**没有** `armada-run-bottom`，要自己 source `/run/user/1000/armada-bottom-env`）|
| wl_output 名 | `gamescope`（不是 DSI-2，也不是 gamescope-0/1）|
| XWayland | 下屏 `:2`（`Xwayland :2 -rootless -terminate -listenfd 42/43`），`xdpyinfo` 报 1280×960 |
| 下屏触摸 | `/dev/input/event5`，`bottom_touchscreen`，0..1279 × 0..959，protocol B |
| 权限 | `armada` 用户已在 `input` 组；`/dev/uinput` root:input 0660+ → **无需任何 udev 配置** |
| 振动 | ❌ 该版本内核没注册 aw86927-haptics，无振动反馈 |
| Decky | 已装（`~/homebrew/plugins`），armada-control / armada-store 范式可抄 |
| 下屏 Plasma | 这个版本**没跑**（无 armada-bottom-screen.service），下屏空着，正好给 duopad |

duopad 代码为此新增/修改（详见仓库 `duopad/src/`）：
- **`--x11` 后端**（`src/x11.{h,cpp}`）：XOpenDisplay/XCreateWindow/XPutImage，与 Steam 同一条渲染路径
- `--toplevel`：xdg-shell 全屏窗口（niri/其它支持 layer 合成的可作后备）
- 唯一输出时 `--output` 名不匹配则自动选它（gamescope 起的输出名不可预测）
- wayland 路径双 buffer 都重画 + present 重建 wl_buffer（对抗不重绘；最终解是 X11）
- **X / PAD 键动作已禁用**（`ActionKind::None`，键面保留）：误触 X 退出→黑屏；PAD 切全屏触摸板后依赖双 buffer 重画，在 gamescope 下就是闪屏源

---

## 0. 状态矩阵

| 环节 | 结论 | 依据 |
|---|---|---|
| gamescope 支持 layer-shell | ✅ 支持 v4 | `gamescope/src/wlserver.cpp`：`wlr_layer_shell_v1_create(display, 4)`，layer surface 标 `isExternalOverlay` |
| 下屏有独立 wayland socket | ✅ `gamescope-secondary` | `system_files/usr/libexec/armada/bottom-gamescope-ready` |
| 有官方"往下屏跑程序"的入口 | ✅ `armada-run-bottom -- <cmd>` | `system_files/usr/bin/armada-run-bottom` |
| Duo 双屏已适配 | ✅ 上下屏 + 各自触摸名 + 方向 | `system_files/usr/lib/armada/devices/retroid-pocket-duo.conf` |
| duopad 直接就能起来 | ⚠️ 要改 `--output` + `DUOPAD_TOUCH_NAME` | §2 |
| Decky 插件能启动进程 | ✅ 插件以 root 运行 | `plugin_loader.service` = `User=root`，Armada 自有插件 `"flags": ["root"]` |
| 下屏没有别的窗口抢焦点 | ✅ 下屏默认只有 Plasma，duopad 是 OVERLAY 全屏覆盖 | `armada-bottom-screen.service` |
| 触摸独占不与 gamescope 打架 | ⚠️ 需实测 | §5.3 |

---

## 1. Armada 的下屏架构

### 1.1 设备层

`system_files/usr/lib/armada/devices/retroid-pocket-duo.conf`：

```sh
ARMADA_DEVICE_ID=retroid-pocket-duo
ARMADA_SOC_CLASS=SM7750
ARMADA_PRIMARY_CONNECTOR=DSI-1          # 上屏，ARMADA_PANEL_ORIENTATION=left
ARMADA_PRIMARY_TOUCHSCREEN=top_touchscreen
ARMADA_SECONDARY_CONNECTOR=DSI-2        # 下屏，orientation=normal
ARMADA_SECONDARY_TOUCHSCREEN=bottom_touchscreen
ARMADA_SECONDARY_FORCE_LINEAR=1         # 下屏gamescope加 --force-composition
ARMADA_VIRTUAL_KEYBOARD_CONNECTOR=DSI-2 # KWin 虚拟键盘固定输出（见 1.4）
```

### 1.2 Game Mode = 两个 gamescope，不是一个多输出合成器

```
上屏：gamescope-session-plus@steam.service   → gamescope + Steam（上屏，DSI-1）
下屏：armada-bottom-gamescope.service        → gamescope (DRM lease, DSI-2)
      └─ armada-bottom-screen.service        → armada-run-bottom -- armada-plasma-session bottom
```

`system_files/usr/libexec/armada/bottom-gamescope` 的实际命令行：

```sh
gamescope --backend drm \
  --drm-lease-client /tmp/gamescope-lease.sock --drm-lease-yield \
  --expose-wayland --force-windows-fullscreen --xwayland-count 1 \
  --default-touch-mode 4 --force-orientation "$ARMADA_SECONDARY_PANEL_ORIENTATION" \
  --force-composition-rotation \
  -- /usr/libexec/armada/bottom-gamescope-ready
```

要点：

- 下屏不是"被合成器管理的第二个 output"，而是被 **DRM lease** 整块借给第二个 gamescope；
- `--expose-wayland` 暴露 wayland socket，名字由 gamescope 定，`bottom-gamescope-ready` 把它固定成
  `$XDG_RUNTIME_DIR/gamescope-secondary`（软链）；
- 同时把 gamescope 对子进程做的环境增删快照写进 **`$XDG_RUNTIME_DIR/armada-bottom-env`**；
- 官方入口 `armada-run-bottom -- <cmd>` 就是 source 这个文件再 exec：

```sh
armada-run-bottom -- duopad ...        # 等价于 WAYLAND_DISPLAY=gamescope-secondary duopad ...
armada-run-bottom --defaults -- ...    # 额外补 KDE/Qt 环境（跑 Qt 程序才需要）
```

前置条件：`$XDG_RUNTIME_DIR/armada-bottom-env` 必须存在，否则直接报
`bottom screen is not running`。

### 1.3 gamescope 对 layer-shell 的支持程度

```c
// gamescope/src/wlserver.cpp
wlserver.layer_shell_v1 = wlr_layer_shell_v1_create(wlserver.display, 4);
...
surface_info->win->isExternalOverlay = true;   // layer_shell_surface_new
...
if ( wlserver_xdg_surface_info->layer_surface )
    wlr_layer_surface_v1_configure( wlserver_xdg_surface_info->layer_surface,
                                    g_nNestedWidth, g_nNestedHeight );
```

结论：**协议层面支持**（duopad 用 `OVERLAY` 层 + `exclusive_zone=-1`，语义对得上），但
gamescope 会在 configure 时把 layer surface 强制成整个嵌套尺寸 —— 见 §5.1 的验证。

### 1.4 Armada 自己的"下屏键盘"（只覆盖 Plasma，不覆盖游戏）

`packages/kwin/patches/0001-input-panel-allow-configuring-output-by-env.patch`：
把 KWin 的 `InputPanelV1Window` 从"跟随 active output"改成"读 `ARMADA_VIRTUAL_KEYBOARD_CONNECTOR`"。
所以下屏 Plasma 里点输入框时，Plasma 的虚拟键盘会弹在 DSI-2。

**但这不解决 Steam 游戏里打字**：Plasma 键盘的按键只进下屏自己的窗口，不会注入上屏焦点应用 ——
这正是 duopad 存在的理由（uinput 全局注入）。

---

## 2. duopad 接进 Armada 要改什么

### 2.1 运行参数

| 参数 | 我们 niri 上的值 | Armada 上 | 说明 |
|---|---|---|---|
| `--output` | `DSI-2` | `--list-outputs` 查出来的名字（大概率 `gamescope-0`） | gamescope 自己起名，不是 connector 名 |
| `DUOPAD_TOUCH_NAME` | `FT5452...`（真机名） | `bottom_touchscreen` | `--probe-touch` 列出真实 evdev 名再定 |
| `WAYLAND_DISPLAY` | `wayland-1`（niri） | `gamescope-secondary`（Game Mode）/ `wayland-0`（Desktop Mode） | 用 `armada-run-bottom` 就不用自己设 |

### 2.2 建议的两处代码小改（各 3~5 行）

1. **输出名自动回退**：`--output` 指定名找不到、且当前只有 1 个 wl_output 时，直接用那一个并打一行警告。
   现状：`src/main.cpp` → `App::init()` → `wl_.find_output(name)` 找不到就退出。
   这样 `--output auto` 在两套系统上都能用，插件也不用先跑一次 `--list-outputs`。
2. **触摸设备名不要只认一个**：`DUOPAD_TOUCH_NAME` 仍优先，但 `scan_input_devices()` 已经能列出所有
   设备，可在名字匹配失败时打印候选（现状只在 `--probe-touch` 里列），排错成本更低。

两处都不改也能跑（靠环境变量），只是插件要多探测一步。

### 2.3 权限

| 方式 | 代价 | 适合 |
|---|---|---|
| **root 直跑**（Decky 插件默认就是 root） | `/dev/uinput` 直接可写、触摸直接 grab；缺点是留下 root 进程，`HOME`/XDG 路径得手动指 | 先验证 |
| **armada 用户 + udev** | 要先跑 `duopad/scripts/install-device.sh` 那套（`/dev/uinput` → `GROUP=input 0660` + `input` 组） | 长期用 |

### 2.4 duopad 二进制从哪来

- **推荐：Armada 上原生编**（glibc/wayland 版本与目标一致）：
  ```sh
  sudo rpm-ostree install clang cmake pkgconf-pkg-config wayland-devel wayland-protocols-devel
  # 包名用 dnf provides /usr/bin/wayland-scanner 核对；rpm-ostree 装完要重启
  cd duopad && cmake -B build -DCMAKE_C_COMPILER_TARGET= -DCMAKE_CXX_COMPILER_TARGET= -DDUOPAD_SYSROOT=
  cmake --build build -j8
  ```
  （上面两条清空交叉参数的 `-D` 是为了在本机 arm64 上原生编；变量名以当前 `CMakeLists.txt` 为准。）
- 备用：在我们机器上交叉编好 `scp` 过去。风险是 Arch 的 glibc 比 Fedora 新，`GLIBC_2.4x not found`
  要现场处理，所以只在原生编不了时才用。

字体：`src/font_maple.h` 不入库，见仓库根 README「外部资源」。

---

## 3. 真机验证步骤（按顺序，失败就停在这一步）

进 Armada Game Mode，SSH 进去（`ssh armada@<ip>`，用户名按你的安装）。**所有命令都带超时**，
hang 住就是问题，别等。

```sh
# 3.1 下屏 gamescope 在不在
ls -l $XDG_RUNTIME_DIR/gamescope-secondary $XDG_RUNTIME_DIR/armada-bottom-env
systemctl --user is-active armada-bottom-gamescope.service armada-bottom-screen.service
# 期望：softlink + 文件都在，两个 unit 都 active

# 3.2 duopad 能不能连上下屏、看到几个输出
timeout 10 armada-run-bottom -- /usr/local/bin/duopad --list-outputs
# 期望：只列出 1 个输出（下屏）；名字记下来 → 下一步的 <OUT>
# 失败：连不上 → 看 §5.4（seat/权限）

# 3.3 触摸设备名
timeout 10 armada-run-bottom -- /usr/local/bin/duopad --probe-touch
# 期望：能看到下屏触摸。名字不是 bottom_touchscreen 的话，以这里为准

# 3.4 真正画出来（另开一个终端观察，超时 30s 自动退出）
timeout 30 env DUOPAD_TOUCH_NAME=<3.3 的名字> \
  armada-run-bottom -- /usr/local/bin/duopad --output <3.2 的名字>
# 期望：下屏被键盘铺满，敲键能进上屏焦点窗口；30s 后自动退回 Plasma

# 3.5 振动（可选）
timeout 10 armada-run-bottom -- /usr/local/bin/duopad --probe-haptics
```

3.4 成功 = 路通，剩下的只是插件包装。

---

## 4. Decky 插件（最小骨架）

位置参考：镜像里已有 `decky/armada-control`、`decky/armada-store`（`plugin.json` + Python 后端 +
TS 前端 → `dist/`）。Decky 本体由 `build_files/45-install-decky-plugins.sh` 装：
官方 decky-loader arm64，`plugin_loader.service` **`User=root`**，所以插件的 `flags: ["root"]`
意味着后端进程以 root 跑。

```jsonc
// plugin.json
{ "name": "DuoPad Bottom", "author": "brejce", "flags": ["root"], "api_version": 1 }
```

```python
# main.py —— 只做三件事：查状态 / 起 / 停
import asyncio, json, os, signal, subprocess

UID = 1000
RT = f"/run/user/{UID}"
BIN = "/usr/local/bin/duopad"
SOCK = f"{RT}/gamescope-secondary"
ENV_FILE = f"{RT}/armada-bottom-env"
PIDFILE = "/tmp/duopad-bottom.pid"
LOG = "/tmp/duopad-bottom.log"

def _running():
    try:
        pid = int(open(PIDFILE).read().strip())
        os.kill(pid, 0)
        return pid
    except Exception:
        return 0

def _env():
    env = {
        "XDG_RUNTIME_DIR": RT,
        "WAYLAND_DISPLAY": "gamescope-secondary",
        "HOME": "/var/home/armada",
        "PATH": "/usr/local/bin:/usr/bin",
        "DUOPAD_TOUCH_NAME": "bottom_touchscreen",
    }
    # 下屏 gamescope 自己增删的变量（LIBGL_*、GAMESCOPE_* 等）也照抄
    if os.path.exists(ENV_FILE):
        for line in open(ENV_FILE):
            line = line.strip()
            if line.startswith("export "):
                k, _, v = line[7:].partition("=")
                env[k] = v.strip("'\"")
    return env

class Plugin:
    async def status(self):
        return {"running": bool(_running()), "bottom": os.path.exists(SOCK)}

    async def toggle(self):
        pid = _running()
        if pid:
            os.kill(pid, signal.SIGTERM)          # 退出时 close() 会释放 EVIOCGRAB
            try: os.remove(PIDFILE)
            except FileNotFoundError: pass
            return {"running": False}
        if not os.path.exists(SOCK):
            return {"running": False, "error": "下屏 gamescope 没在跑"}
        log = open(LOG, "ab")
        p = subprocess.Popen([BIN, "--output", "auto"], env=_env(),
                             stdout=log, stderr=log, start_new_session=True)
        open(PIDFILE, "w").write(str(p.pid))
        return {"running": True, "pid": p.pid}
```

前端一个按钮即可，调用方式照 `decky/armada-control/src/backend.ts`
（`call("toggle")` / `call("status")`）。

**取舍**：上面是 root 直跑，零设备配置，验证最快。要更干净就把 `subprocess.Popen` 换成
`systemctl --user --machine=armada@.host start/stop duopad-bottom.service`，前提是先装
`duopad/scripts/install-device.sh` 的 udev 规则和 `input` 组。

**更省的一条路**：Armada 已经在做"键盘固定到下屏"（`ARMADA_VIRTUAL_KEYBOARD_CONNECTOR`），
验证通过后可以直接给上游提 PR 把 duopad 做成官方下屏键盘，插件层就不用自己维护了。

---

## 5. 不确定项（每条都给了验证方法与失败后怎么办）

### 5.1 layer surface 的尺寸会不会被 gamescope 拉伸
gamescope 在 configure 时用 `g_nNestedWidth/Height`，而 duopad 请求的是固定 1280×960。
**验证**：§3.4 观察键盘边缘是否 1:1、触摸点是否落在按下的键上。
**失败**：改 duopad 的 `layer_configure`，按 compositor 给的 w/h 重建 buffer（不是改 gamescope）。

### 5.2 输出名
`wl_output` 名字是 gamescope 起的，不是 `DSI-2`。**验证**：§3.2。

### 5.3 触摸独占与下屏 gamescope/Plasma 的冲突
duopad `EVIOCGRAB` 之后，下屏 gamescope 的 libinput 读不到这块触摸设备。
**验证**：§3.4 期间点下屏其它位置（不该有反应）；SIGTERM 后触摸应立刻恢复（`EVIOCGRAB 0`）。
**失败**：如果 gamescope 因为设备被 grab 报错/重连，就给这块屏做一个 udev 规则把它从 gamescope 的
libinput 里摘掉（`LIBINPUT_IGNORE_DEVICE=1`），而不是让 duopad 去抢。

### 5.4 第三方客户端连 gamescope-secondary 的权限
理论上 root 或同用户都能连（socket 在 `$XDG_RUNTIME_DIR`）。
**验证**：§3.2 若报 `找不到图层 shell` / `connect failed`，先确认连的是 `gamescope-secondary`
而不是 gamescope primary；再检查 `ARMADA_SECONDARY_*` 是否为空（`device-env` 输出）。
**失败**：`--expose-wayland` 是 gamescope 侧的开关，Armada 已开；真不行就走"在下屏 Plasma 里跑
duopad 的 xdg-shell 模式"（需给 duopad 加一个非 layer-shell 的窗口模式，工作量比插件大）。

### 5.5 Decky root 插件的环境
`plugin_loader.service` 是系统级 root 进程，**没有** `XDG_RUNTIME_DIR`/`WAYLAND_DISPLAY` ——
所以上面 `_env()` 里全部显式给。**验证**：插件日志里打印 `os.environ` 与 `_env()` 对比。

---

## 6. 回滚

- duopad 进程：`cat /tmp/duopad-bottom.pid | xargs -r kill`（或插件按钮再点一次）。
- 触摸没恢复：确认 duopad 已退出（`EVIOCGRAB` 在 `close()` 时释放），必要时 `reboot`。
- 插件：删 `~/homebrew/plugins/DuoPadBottom`（或 Decky 设置里卸载），不影响 Armada 本体。
- Armada 本体没被改：本手册所有操作都在用户态（进程/插件），没有 `rpm-ostree` 之外的系统改动；
  原生编译装的包用 `rpm-ostree uninstall ...` 回退。

---

## 附：关键文件索引

Armada（`armada-os/armada`）：
| 路径 | 作用 |
|---|---|
| `system_files/usr/lib/armada/devices/retroid-pocket-duo.conf` | Duo 的屏/触摸/键盘输出定义 |
| `system_files/usr/libexec/armada/bottom-gamescope` | 下屏 gamescope 的完整命令行 |
| `system_files/usr/libexec/armada/bottom-gamescope-ready` | 生成 `gamescope-secondary` 软链与 `armada-bottom-env` |
| `system_files/usr/lib/systemd/user/armada-bottom-gamescope.service` | 下屏 gamescope unit（`PartOf` 上屏 session） |
| `system_files/usr/lib/systemd/user/armada-bottom-screen.service` | 下屏 Plasma unit |
| `system_files/usr/bin/armada-run-bottom` | 往下屏跑程序的官方入口 |
| `system_files/usr/libexec/armada/armada-plasma-session` | 下屏/嵌套 Plasma 会话管理 |
| `packages/kwin/patches/0001-input-panel-allow-configuring-output-by-env.patch` | KWin 键盘面板定向到下屏 |
| `build_files/45-install-decky-plugins.sh` | Decky 本体与插件安装方式 |
| `decky/armada-control/` | 官方插件范式（root flags、下屏开关能力） |
| `tests/run-bottom-test.sh`、`tests/thor-virtual-keyboard-test.sh` | 上游自己的下屏/键盘回归测试 |

本仓库：
| 路径 | 作用 |
|---|---|
| `duopad/src/main.cpp` | `--output/--list-outputs/--probe-touch/--probe-haptics`、`DUOPAD_TOUCH_NAME` |
| `duopad/src/input/touch_evdev.cpp` | evdev 扫描、`EVIOCGRAB` 独占 |
| `duopad/src/wayland.cpp` | layer-shell OVERLAY / `exclusive_zone=-1` / output 发现 |
| `duopad/scripts/install-device.sh` | user 身份跑时的 udev + input 组 |
| `duopad/tools/gen-font.sh` | 重新生成 `src/font_maple.h`（不入库） |
