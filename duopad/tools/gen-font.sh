#!/usr/bin/env bash
# 重新生成 src/font_maple.h（需要 rpduo-linux/scripts/make-tty-font.py + MapleMono TTF）
set -e
F="${1:-$HOME/.local/share/fonts/MapleMono-NF-CN-Regular.ttf}"
G="$(dirname "$0")/../.."
python3 "$G/scripts/make-tty-font.py" --font "$F" --out /tmp/f8.psf  --cell 8x16  >/dev/null
python3 "$G/scripts/make-tty-font.py" --font "$F" --out /tmp/f16.psf --cell 16x32 >/dev/null
python3 "$(dirname "$0")/psf2header.py" /tmp/f8.psf FONT8X16 /tmp/f16.psf FONT16X32 > "$(dirname "$0")/../src/font_maple.h"
