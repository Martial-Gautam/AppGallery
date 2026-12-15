#!/usr/bin/env python3
"""sheet.py <out dir> <states,> <pages,> <file.png> — one picture of many pages."""
import sys
from PIL import Image, ImageDraw
out, modes, pages, dest = sys.argv[1], sys.argv[2].split(','), sys.argv[3].split(','), sys.argv[4]
w, h = 206, 458
img = Image.new('RGB', (w * len(pages), (h + 18) * len(modes)), 'white'); d = ImageDraw.Draw(img)
for y, m in enumerate(modes):
    for x, p in enumerate(pages):
        d.text((x * w + 4, y * (h + 18) + 3), f'{m} {p}', fill='black')
        try: img.paste(Image.open(f'{out}/{m}/{p}.png').convert('RGB').resize((w, h)), (x * w, y * (h + 18) + 18))
        except FileNotFoundError: pass
img.save(dest)
