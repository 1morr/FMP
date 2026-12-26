#!/usr/bin/env python3
"""把截圖拼成一張：python3 sheet.py 輸出.jpg 每張寬 每列幾張 標題=圖檔 …"""

import sys

from PIL import Image, ImageDraw, ImageFont

out, width, columns = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
font = ImageFont.truetype("/System/Library/Fonts/STHeiti Medium.ttc", 22)
cells = []
for item in sys.argv[4:]:
    title, path = item.split("=", 1)
    im = Image.open(path).convert("RGBA")
    # 手機外形是在大視窗左上角畫的，只留那一塊。
    if "@" in title:
        title, box = title.split("@")
        im = im.crop((0, 0, *map(int, box.split("x"))))
    flat = Image.new("RGB", im.size, "#808080")
    flat.paste(im, mask=im.split()[3])
    cells.append((title, flat.resize((width, round(flat.height * width / flat.width)), Image.LANCZOS)))
rows = [cells[i : i + columns] for i in range(0, len(cells), columns)]
heights = [max(im.height for _, im in row) + 40 for row in rows]
sheet = Image.new("RGB", (columns * (width + 12) - 12, sum(heights)), "#e9e9e9")
y = 0
for row, h in zip(rows, heights):
    for i, (title, im) in enumerate(row):
        ImageDraw.Draw(sheet).text((i * (width + 12) + 6, y + 8), title, fill="#111", font=font)
        sheet.paste(im, (i * (width + 12), y + 36))
    y += h
sheet.save(out, quality=86)
