#!/usr/bin/env python3
"""生成 duopad/src/font_cjk.h：设置页要用的汉字点阵（32x32，一个字占两个 ASCII 格）。

字形源：MapleMono-NF-CN-Regular.ttf（和 gen-font.sh 同一款字体）。
只渲染用到的字——加新字就改 CHARS 再跑一次。
"""
import pathlib
import sys

from PIL import Image, ImageDraw, ImageFont

FONTS = [
    pathlib.Path.home() / ".local/share/fonts/MapleMono-NF-CN-Regular.ttf",
    pathlib.Path("/usr/share/fonts/MapleMono/MapleMono-NF-CN-Regular.ttf"),
]
CHARS = "设置速度加速滚轮双击惯性振动关闭开关暗屏熄秒"
CELL_W, CELL_H = 32, 32
STRIDE = (CELL_W + 7) // 8
OUT = pathlib.Path(__file__).resolve().parent.parent / "src/font_cjk.h"


def main():
    font_path = next((f for f in FONTS if f.exists()), None)
    if font_path is None:
        sys.exit("找不到 MapleMono-NF-CN-Regular.ttf（看 FONTS 列表）")

    # 汉字是方形（宽≈字号）：从大到小试到塞进 32px 格
    size = 30
    font = ImageFont.truetype(str(font_path), size)
    while font.getlength("设") > CELL_W and size > 8:
        size -= 1
        font = ImageFont.truetype(str(font_path), size)
    baseline = round(CELL_H * 0.82)

    glyphs, codes = [], []
    for ch in CHARS:
        img = Image.new("L", (CELL_W, CELL_H), 0)
        ImageDraw.Draw(img).text((0, baseline), ch, fill=255, font=font, anchor="ls")
        px = img.load()
        bm = bytearray(STRIDE * CELL_H)
        for y in range(CELL_H):
            for x in range(CELL_W):
                if px[x, y] >= 128:
                    bm[y * STRIDE + (x >> 3)] |= 0x80 >> (x & 7)
        glyphs.append(bytes(bm))
        codes.append(ord(ch))

    lines = []
    for i, ch in enumerate(CHARS):
        rows = []
        for y in range(CELL_H):
            b = ", ".join("0x%02x" % v for v in glyphs[i][y * STRIDE:(y + 1) * STRIDE])
            rows.append("        " + b)
        lines.append("    {  // %s U+%04X\n%s\n    }," % (ch, codes[i], ",\n".join(rows)))

    header = """// 自动生成：tools/gen-cjk-font.py（MapleMono-NF-CN）。汉字 32x32 掩码，一个字占两个 ASCII 格。
// 加新字改脚本里的 CHARS 再跑一次。别手改。
#pragma once

#include <cstdint>

constexpr int CJK_COUNT = %(n)d;
constexpr uint32_t CJK_CODES[CJK_COUNT] = {%(codes)s};

static const unsigned char FONT_CJK[CJK_COUNT][%(bytes)d] = {
%(body)s
};

// 码位 -> 字形；没有的字返回 nullptr（渲染层跳过或画 '?'）
inline const unsigned char* cjk_glyph(uint32_t cp) {
    for (int i = 0; i < CJK_COUNT; ++i)
        if (CJK_CODES[i] == cp) return &FONT_CJK[i][0];
    return nullptr;
}
""" % {
        "n": len(CHARS),
        "codes": ", ".join("0x%04X" % c for c in codes),
        "bytes": STRIDE * CELL_H,
        "body": "\n".join(lines),
    }
    OUT.write_text(header)
    print("wrote", OUT, len(CHARS), "字形", f"{CELL_W}x{CELL_H}")


if __name__ == "__main__":
    main()
