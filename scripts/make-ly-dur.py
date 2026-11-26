#!/usr/bin/env python3
"""把 .dur 动画（durdraw JSON+gzip）降采样到指定的字符格分辨率。

用途：Retroid Pocket Duo 的 ly 登录动画。控制台网格由字体决定：
  16x32 字体 → 120x33 格（字大，看得清）
  8x16 字体  → 240x67 格（字小，但能 1:1 显示原始 240x67 动画）
所以想在"大字体"下看完整动画，就得把动画降到 120x33。

用法：
  ./make-ly-dur.py 输入.dur 输出.dur [列数 行数]     # 默认 120x33

格式要点（踩过的坑）：
  * DurMovie.frames[i].contents 每行是**字符串**（不是字符数组），写错 ly 会直接退出码 1
  * colorMap 是**列优先**：colorMap[x][y] = [fg, bg]
  * 降采样时取 2x2 块内前景亮度最高的格子，保住吸积盘亮环的细节
"""
import gzip
import json
import sys

BASE16 = [(0, 0, 0), (128, 0, 0), (0, 128, 0), (128, 128, 0), (0, 0, 128),
          (128, 0, 128), (0, 128, 128), (192, 192, 192), (128, 128, 128),
          (255, 0, 0), (0, 255, 0), (255, 255, 0), (0, 0, 255), (255, 0, 255),
          (0, 255, 255), (255, 255, 255)]


def rgb(i):
    """xterm-256 调色板 -> RGB"""
    if i < 16:
        return BASE16[i]
    if i < 232:
        i -= 16
        f = lambda v: 0 if v == 0 else 55 + 40 * v
        return (f(i // 36), f((i % 36) // 6), f(i % 6))
    v = 8 + 10 * (i - 232)
    return (v, v, v)


def brightness(i):
    try:
        r, g, b = rgb(int(i))
    except Exception:
        return 0
    return r * 299 + g * 587 + b * 114


def main():
    src, dst = sys.argv[1], sys.argv[2]
    ow = int(sys.argv[3]) if len(sys.argv) > 3 else 120
    oh = int(sys.argv[4]) if len(sys.argv) > 4 else 33

    mv = json.load(gzip.open(src, "rt"))["DurMovie"]
    W, H = mv["columns"], mv["lines"]
    sx, sy = W / ow, H / oh

    frames = []
    for fr in mv["frames"]:
        cont, cmap = fr["contents"], fr["colorMap"]
        contents, color_map = [], []
        for oy in range(oh):
            row = []
            for ox in range(ow):
                best, score = None, -1
                for dy in range(int(sy) or 1):
                    for dx in range(int(sx) or 1):
                        x, y = int(ox * sx) + dx, int(oy * sy) + dy
                        if x >= W or y >= H:
                            continue
                        s = brightness(cmap[x][y][0])
                        if s > score:
                            score, best = s, (cont[y][x], cmap[x][y])
                row.append(best[0])
            contents.append("".join(row))  # 必须是字符串
        for ox in range(ow):
            col = []
            for oy in range(oh):
                best, score = None, -1
                for dy in range(int(sy) or 1):
                    for dx in range(int(sx) or 1):
                        x, y = int(ox * sx) + dx, int(oy * sy) + dy
                        if x >= W or y >= H:
                            continue
                        s = brightness(cmap[x][y][0])
                        if s > score:
                            score, best = s, cmap[x][y]
                col.append(best)
            color_map.append(col)
        frames.append({"frameNumber": fr["frameNumber"], "delay": fr["delay"],
                       "contents": contents, "colorMap": color_map})

    out = {"DurMovie": {**mv, "columns": ow, "lines": oh, "frames": frames}}
    with gzip.open(dst, "wt", compresslevel=9) as f:
        json.dump(out, f, separators=(",", ":"))
    print(f"{dst}: {ow}x{oh}, {len(frames)} 帧")


if __name__ == "__main__":
    main()
