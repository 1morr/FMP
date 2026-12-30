#!/usr/bin/env python3
"""逐像素比兩個目錄裡同名的圖（scale_pages_app.dart 拍的）。有一張不同就以 1 結束。

    scale_compare.py <改前> <改後>
"""
import pathlib
import sys

from PIL import Image, ImageChops


def main() -> int:
    before, after = map(pathlib.Path, sys.argv[1:3])
    names = sorted({p.name for d in (before, after) for p in d.glob("*.png")})
    bad = 0
    for name in names:
        if not ((before / name).exists() and (after / name).exists()):
            print("MISSING", name)
            bad += 1
            continue
        a, b = (Image.open(d / name).convert("RGB") for d in (before, after))
        if a.size != b.size:
            print("SIZE", name, a.size, b.size)
            bad += 1
            continue
        diff = ImageChops.difference(a, b)
        box = diff.getbbox()
        if box:
            most = max(high for _, high in diff.getextrema())
            count = sum(diff.convert("L").histogram()[1:])
            print(f"DIFF {name}: {count} px, up to {most}, in {box}")
            bad += 1
    print(f"{len(names) - bad} of {len(names)} identical")
    return 1 if bad or not names else 0


sys.exit(main())
