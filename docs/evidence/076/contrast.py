"""從 drive.py 拍的圖量字的對比：python3 contrast.py <輸出目錄> > contrast.txt

每段字取它的框：底色是框外緣一圈像素的中位數，字色是框內離底色最遠的 1% 像素的
平均（字邊的反鋸齒會讓量到的比真的低一點）。
"""
import glob, json, os, sys
from statistics import median
from PIL import Image

DPR = float(os.environ.get('DPR', 2))


def lum(c):
    f = lambda v: v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4
    r, g, b = (f(x / 255) for x in c)
    return .2126 * r + .7152 * g + .0722 * b


def contrast(a, b):
    a, b = lum(a), lum(b)
    return (max(a, b) + .05) / (min(a, b) + .05)


worst = {}
for path in sorted(glob.glob(f'{sys.argv[1]}/board-*.json')):
    name = os.path.basename(path)[:-5]
    im = Image.open(path[:-4] + 'png').convert('RGB')
    lines = []
    # 浮層的字畫在最後面：從這一段的第一個字開始才是它的，前面是被蓋住的頁面。
    first = {'menu': '示範歌曲 2', 'clear': '清空佇列', 'confirm': '清空佇列？',
             'toast': '這首歌播不了'}[name.split('-')[1]]
    found = json.load(open(path))
    start = max(i for i, t in enumerate(found) if first in t['text'])
    for t in found[start:]:
        text = t['text'].strip()
        # ↩ 在試驗台裡被畫成表情符號，不是 App 的字。
        if not text or text == '↩' or all(0xE000 <= ord(c) <= 0xF8FF for c in text):
            continue
        l, top, r, b = (round(v * DPR) for v in t['rect'])
        if l < 0 or top < 0 or r > im.width or b > im.height or r - l < 6:
            continue
        box = im.crop((l, top, r, b))
        w, h = box.size
        px = list(box.getdata())
        edge = [px[y * w + x] for y in (0, 1, h - 2, h - 1) for x in range(w)]
        bg = tuple(median(c[i] for c in edge) for i in range(3))
        px.sort(key=lambda c: sum((c[i] - bg[i]) ** 2 for i in range(3)))
        far = px[-max(4, len(px) // 100):]
        ink = tuple(sum(c[i] for c in far) / len(far) for i in range(3))
        c = contrast(ink, bg)
        lines.append(f'{text[:14]} {c:.1f}')
        key = name.replace('board-', '')
        if key not in worst or c < worst[key][0]:
            worst[key] = (c, text[:14], bg)
    print(name, '|', '  '.join(lines))
print('\n每張圖最低的：')
for k, (c, text, bg) in worst.items():
    print(f'{"OK  " if c >= 4.5 else "LOW "}{c:5.2f}  {k}  {text}  底 {tuple(round(x) for x in bg)}')
