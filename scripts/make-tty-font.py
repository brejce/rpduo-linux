#!/usr/bin/env python3
"""把 TTF 转成内核 tty 用的 PSF2 点阵字体。

内核 VT 每个屏幕单元 16 位 = 字形 9 位 + 属性 7 位，上限 512 个字形。
ASCII 放在 0x20..0x7E（索引与码位 1:1，兼容内核的 legacy 回退路径），
剩余槽位按 RANGES 的优先级塞符号 —— 放不下就按顺序截断。

用法: make-tty-font.py --font X.ttf --out maple.psf
"""
import argparse
import struct
from PIL import Image, ImageDraw, ImageFont

# 符号优先级：越靠前越先占槽位
RANGES = [
    (0x00A0, 0x00FF),   # Latin-1 补充
    (0x2190, 0x21FF),   # 箭头
    (0x2500, 0x257F),   # 制表符
    (0x2580, 0x259F),   # 方块元素
    (0x2200, 0x22FF),   # 数学运算符
    (0x0370, 0x03FF),   # 希腊字母
    (0x25A0, 0x25FF),   # 几何图形
    (0x2300, 0x23FF),   # 杂项技术符号
    (0x2600, 0x26FF),   # 杂项符号
]

MAX_GLYPHS = 512


def to_bitmap(img, stride):
    w, h = img.size
    px = img.load()
    out = bytearray()
    for y in range(h):
        row = bytearray(stride)
        for x in range(w):
            if px[x, y] >= 128:
                row[x >> 3] |= 0x80 >> (x & 7)
        out += row
    return bytes(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--font", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--size", type=int, default=0, help="渲染像素字号，默认按单元高度推算")
    ap.add_argument("--cell", default="8x16", help="单元格 WxH，如 8x16 / 16x32")
    args = ap.parse_args()

    cw, chh = (int(x) for x in args.cell.lower().split("x"))
    stride = (cw + 7) // 8
    # 基线取单元高度 3/4 左右：上面留 ascent，下面留 descent，两侧都不切字
    baseline = round(chh * 0.78)
    if not args.size:
        args.size = round(chh * 0.9)

    font = ImageFont.truetype(args.font, args.size)
    while font.getlength("M") > cw and args.size > 6:
        args.size -= 1
        font = ImageFont.truetype(args.font, args.size)

    blank = bytes(stride * chh)
    # 0x00..0x1F 留空，让 ASCII 落在 1:1 的索引上
    glyphs = [blank] * 0x20          # 每个元素 (bitmap, [codepoints])
    uni = [[] for _ in range(0x20)]

    for code in range(0x20, 0x7F):
        img = Image.new("L", (cw, chh), 0)
        ImageDraw.Draw(img).text((0, baseline), chr(code), fill=255, font=font, anchor="ls")
        glyphs.append(to_bitmap(img, stride))
        uni.append([code])

    for lo, hi in RANGES:
        for code in range(lo, hi + 1):
            if len(glyphs) >= MAX_GLYPHS:
                break
            img = Image.new("L", (cw, chh), 0)
            ImageDraw.Draw(img).text((0, baseline), chr(code), fill=255, font=font, anchor="ls")
            bm = to_bitmap(img, stride)
            if bm == blank:      # 字体里没有这个字形，跳过
                continue
            glyphs.append(bm)
            uni.append([code])
        if len(glyphs) >= MAX_GLYPHS:
            break

    # PSF2 magic 在文件里是字节序 72 b5 4a 86，按小端就是一个 u32 0x864AB572
    hdr = struct.pack("<IIIIIIII", 0x864AB572, 0, 32, 1,
                      len(glyphs), stride * chh, chh, cw)
    table = bytearray()
    for cps in uni:
        for cp in cps:
            table += chr(cp).encode("utf-8")
        table += b"\xff"   # PSF2 用单字节 0xFF 分隔每个字形的码位表

    with open(args.out, "wb") as fp:
        fp.write(hdr)
        for bm in glyphs:
            fp.write(bm)
        fp.write(table)
    print(f"{args.out}: {len(glyphs)} 字形 {cw}x{chh}, unicode 表 {len(table)} 字节")


if __name__ == "__main__":
    main()
