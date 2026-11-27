# 布局记录（已应用到 src/）

2026-11-27 定稿：`&123` 挪到空格右边，原 `&123` 槽位放 Alt，原 Alt 槽位放 Mod（Super），
空格缩到「右边缘对齐 n 键」，`/` 移出字母层，方向键换成 chevron 图标且都是标准键大小。

## 底行（字母层 / 符号层一致）

| 键 | 宽度 | x 范围 |
|---|---|---|
| Ctrl | 1.4u（= Shift = 左列宽） | 15 – 155 |
| Mod | 1.0u | 166 – 266 |
| Alt | 1.0u | 277 – 377 |
| 空格 | 4.33u（433px） | 388 – 821 |
| &123 / ABC | 1.0u | 832 – 932 |
| ← | 1.0u | 943 – 1043 |
| ↓ | 1.0u | 1054 – 1154 |
| → | 1.0u | 1165 – 1265 |

- 底行 11.73u + 7×GAP(11px) = 1250px，与上面几行严格对齐 **15..1265**。
- 空格右边缘 821 = n 键右边缘（n 在 721..821）；`&123` 对着 m，三个方向键分别对着上一行的 `,` `↑` `.`。
- 行 y = 837..950（keyH=113），unitW=100。

## Shift 行（字母层）

`Shift(1.4u 15–155) z..m(166–932) ,(943–1043) ↑(1054–1154) .(1165–1265)`

- 删掉原来的 `/` 键（符号层第 2 行本来就有 `/`，953–1053，不用再挪）。
- 逗号、句号保持 1.0u 和各自的 `<` / `>` 副标签。
- 方向键 `← ↓ → ↑` 全部 1.0u，和字母键同大。

## 键面图标（方向键 + DEL）

- 用 `assets/icons/chevron-{up,down,left,right}.svg` 和 `assets/icons/arrow-left.svg`（DEL 回退）
  生成 1-bit 掩码，存在 `src/icons.h`
  （`tools/gen-icons.sh` 重新生成，依赖 rsvg-convert + ImageMagick + python3）。
  当前 45×45 = 56 的 80%（脚本里的 `px` 改一下再跑就能换大小）。
- `src/render.cpp` 的 `draw_arrow_icon()` 画在键面中央，并按 ±3px 补偿 SVG 里墨迹偏向
  箭头方向的问题（回退图标本身居中，不补偿）；颜色跟主标签一样（按下/锁定时变亮）。
- 布局里用 `arrow(Icon::Up, EV_UP)` 这种写法：label 为 nullptr、`KeySpec::icon` 带图标，
  action 仍是普通 evdev 键码（长按连发等逻辑不变）。
- 符号层第三行：`Shift / ' / ~ / ? / ! / " / : / ( / )` 9 键，第 10 列放 ↑（1054..1154，
  正好在 ↓ 上方）。Android 原本第 4..10 列是 `¥ … — • ° × ÷` 7 个 Unicode 键，本移植只能发
  ASCII keycode，换成上面这 6 个 ASCII 标点；中文模式下 fcitx 会把它们转成 ？！“”：（）。

## Mod 修饰键（Super）

- 键面写 `Mod`，功能是 Super：`MOD_WIN = 8`（layout.h）、`ModStates::win`（keys.h）、`KMOD_WIN = 8`（uinput_kbd.h），
  三个都是粘滞三态，和 Ctrl/Alt 一样。
- `uinput_kbd.cpp` 的 `hold[]` / `bits[]` 扩到 4 项，`hold[3] = KEY_LEFTMETA`，
  按下顺序 shift→ctrl→alt→win，抬起反序。

## 几何自检（`tools/render_dump.cpp`）

- 键总数 4 + 11 + 10 + 11 + 8 = 44；底行 8 键，空格宽 433、`&123` 和三个方向键都 100。
- 额外断言：空格右边缘 = n 键右边缘；`&123` 左边缘 = m 键左边缘；`←` 左边缘 = `,` 左边缘。
- 宿主渲染/自检：
  `clang++ -std=c++17 -O2 -Isrc tools/render_dump.cpp src/layout.cpp src/render.cpp -o build/rd`
  然后 `./build/rd out.ppm`（字母层 + 几何断言）、`./build/rd out.ppm s`（符号层）、
  `./build/rd out.ppm k`（打印键矩形并跳过断言）。
