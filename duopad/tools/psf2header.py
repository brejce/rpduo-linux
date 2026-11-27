#!/usr/bin/env python3
"""把 make-tty-font.py 产出的 PSF2 转成 C 头文件（ASCII 0x20-0x7E）。

用法: psf2header.py <a.psf> <名字A> [<b.psf> <名字B> ...]
"""
import struct
import sys


def load(path):
    d = open(path, 'rb').read()
    magic, _ver, hs, _flags, _n, csz, h, w = struct.unpack('<IIIIIIII', d[:32])
    if magic != 0x864AB572:
        raise SystemExit(f'{path}: 不是 PSF2')
    bpr = (w + 7) // 8
    return w, h, bpr, [d[hs + code * csz: hs + (code + 1) * csz] for code in range(0x20, 0x7F)]


def main():
    args = sys.argv[1:]
    if not args or len(args) % 2:
        raise SystemExit(__doc__)
    out = ['// 自动生成：make-tty-font.py 产出，MapleMono 点阵，ASCII 0x20-0x7E',
           '// 别手改；重新生成见 tools/gen-font.sh', '#pragma once', '']
    for i in range(0, len(args), 2):
        path, name = args[i], args[i + 1]
        w, h, bpr, glyphs = load(path)
        out.append(f'// {w}x{h}, 每字形 {bpr * h} 字节')
        out.append(f'static const unsigned char {name}[95][{bpr * h}] = {{')
        for code, gm in zip(range(0x20, 0x7F), glyphs):
            body = ','.join(f'0x{b:02x}' for b in gm)
            # 反斜杠不能直接印：行尾的 '\' 会续行，把下一行字形整行注掉
            ch = 'backslash' if code == 0x5C else chr(code)
            out.append(f'    {{{body}}},  // {code:#04x} {ch}')
        out.append('};')
        out.append('')
    print('\n'.join(out))


if __name__ == '__main__':
    main()
