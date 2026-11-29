#!/bin/sh
# 从 assets/icons/*.svg 生成 src/icons.h（1-bit 掩码，MSB 先行）。
#   chevron-{up,down,left,right}.svg → 四个方向键
#   arrow-left.svg                  → DEL（回退）键
#   settings.svg                    → 左竖列设置键
# 依赖：rsvg-convert、ImageMagick（magick）、python3。由 tools/gen-font.sh 同款思路。
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

px=45  # 56x56 的 80%，键面上图标的尺寸
for spec in up:chevron-up down:chevron-down left:chevron-left right:chevron-right backspace:arrow-left settings:settings; do
    name=${spec%%:*}
    svg=${spec#*:}
    rsvg-convert -w "$px" -h "$px" -b none "$root/assets/icons/$svg.svg" -o "$tmp/$name.png"
    # 1-bit 掩码：alpha 取出来 → 40% 阈值 → 反相，让 PBM 里 1 = 墨迹
    magick "$tmp/$name.png" -alpha extract -threshold 40% -negate -compress none "pbm:$tmp/$name.pbm"
done

python3 - "$tmp" "$root/src/icons.h" "$px" <<'PY'
import pathlib
import sys

tmp, out, px = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), int(sys.argv[3])
names = ["up", "down", "left", "right", "backspace", "settings"]

def load_pbm(path):
    toks = path.read_text().split()
    assert toks[0] == "P1", toks[0]
    w, h = int(toks[1]), int(toks[2])
    bits = [int(v) for v in toks[3:]]
    assert len(bits) == w * h
    return w, h, bits

blocks = []
for name in names:
    w, h, bits = load_pbm(tmp / (name + ".pbm"))
    stride = (w + 7) // 8
    rows = []
    for y in range(h):
        bs = []
        for bx in range(stride):
            v = 0
            for i in range(8):
                gx = bx * 8 + i
                if gx < w and bits[y * w + gx]:
                    v |= 0x80 >> i
            bs.append(v)
        rows.append("        " + ",".join("0x%02x" % b for b in bs))
    blocks.append("    {  // %s\n%s\n    }," % (name, ",\n".join(rows)))

header = """// 键面图标：由 tools/gen-icons.sh 从 assets/icons/*.svg 生成
// （chevron-* = 方向键，arrow-left = DEL 回退键，settings = 左竖列设置键）。
// %(px)d×%(px)d 1-bit 掩码，每行 %(stride)d 字节、MSB 先行；宽度不是 8 的倍数也能用。
// 只存掩码，颜色由渲染层决定。尺寸 = 56x56 的 80%%，想换大小改脚本里的 px 再跑一次。
#pragma once

constexpr int ICON_PX = %(px)d;
constexpr int ICON_STRIDE = (ICON_PX + 7) / 8;

// 顺序与 layout.h 的 Icon 枚举一致：Up, Down, Left, Right, Backspace, Settings
static const unsigned char ICON_BITS[6][ICON_PX * ICON_STRIDE] = {
%(body)s
};
""" % {"px": px, "stride": (px + 7) // 8, "body": "\n".join(blocks)}

out.write_text(header)
print("wrote", out)
PY
