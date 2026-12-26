"""自己畫的假封面：http://127.0.0.1:48052/<名字>.png。只給 repro.py 用。

單色與兩三色的是票列的那幾種；photo* 用很多疊起來的模糊色塊與雜點做出照片那種
顏色雜的樣子，不是真的照片。
"""

import http.server
import io
import random
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

N = 720


def gradient(top, bottom):
    strip = Image.new("RGB", (1, N))
    for y in range(N):
        t = y / (N - 1)
        strip.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return strip.resize((N, N))


def purple():
    im = gradient((124, 58, 237), (76, 29, 149))
    d = ImageDraw.Draw(im)
    d.ellipse((330, 110, 610, 390), fill=(216, 180, 254))
    d.polygon([(0, 720), (260, 380), (520, 720)], fill=(91, 33, 182))
    d.polygon([(300, 720), (560, 460), (720, 640), (720, 720)], fill=(59, 7, 100))
    return im


def indigo():
    im = gradient((67, 56, 202), (30, 27, 75))
    d = ImageDraw.Draw(im)
    for i in range(6):
        d.arc((60 + i * 50, 60 + i * 50, 660 - i * 50, 660 - i * 50), 200, 380, fill=(165, 180, 252), width=14)
    return im


def bluered():
    """深藍底的紅色巴士：和樣稿同一種配色，並排比用。"""
    im = gradient((20, 36, 60), (10, 15, 26))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((50, 230, 670, 520), 50, fill=(200, 58, 48))
    for i in range(4):
        d.rounded_rectangle((85 + i * 142, 265, 205 + i * 142, 380), 12, fill=(255, 224, 160))
    for x in (190, 530):
        d.ellipse((x - 46, 470, x + 46, 562), fill=(10, 14, 22))
    d.line((0, 566, 720, 566), fill=(120, 110, 105), width=3)
    return im


def redblue():
    """一半紅一半藍，中間沒有過渡。"""
    im = Image.new("RGB", (N, N), (214, 40, 40))
    ImageDraw.Draw(im).polygon([(720, 0), (720, 720), (60, 720)], fill=(29, 78, 216))
    return im


def yellow():
    im = Image.new("RGB", (N, N), (255, 221, 0))
    d = ImageDraw.Draw(im)
    d.ellipse((170, 170, 550, 550), fill=(255, 245, 157))
    d.rectangle((0, 600, 720, 720), fill=(250, 176, 5))
    return im


def photo(seed, sky, ground, spots):
    rnd = random.Random(seed)
    im = gradient(*sky)
    low = gradient(*ground)
    mask = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(mask)
    ridge = [(0, N)]
    y = 380
    for x in range(0, N + 1, 24):
        y = max(280, min(480, y + rnd.randint(-34, 34)))
        ridge.append((x, y))
    d.polygon(ridge + [(N, N)], fill=255)
    im = Image.composite(low, im, mask.filter(ImageFilter.GaussianBlur(3)))
    for _ in range(170):
        r = rnd.randint(6, 58)
        x, y = rnd.randint(-20, N), rnd.randint(150, N)
        layer = Image.new("L", (N, N), 0)
        ImageDraw.Draw(layer).ellipse((x - r, y - r, x + r, y + r), fill=rnd.randint(60, 190))
        layer = layer.filter(ImageFilter.GaussianBlur(r / 5))
        base = rnd.choice(spots)
        color = tuple(max(0, min(255, c + rnd.randint(-28, 28))) for c in base)
        im.paste(Image.new("RGB", (N, N), color), (0, 0), layer)
    noise = Image.effect_noise((N, N), 22).convert("RGB")
    return ImageChops.add(im, noise, scale=1, offset=-128)


COVERS = {
    "purple": purple,
    "indigo": indigo,
    "bluered": bluered,
    "redblue": redblue,
    "black": lambda: Image.new("RGB", (N, N), (0, 0, 0)),
    "white": lambda: Image.new("RGB", (N, N), (255, 255, 255)),
    "yellow": yellow,
    # 夜裡的霓虹街：紫、洋紅、藍、紅混在一起，最容易變紫的一種。
    "photo-neon": lambda: photo(3, ((36, 20, 66), (120, 40, 110)), ((18, 18, 40), (10, 8, 20)), [(236, 72, 153), (99, 102, 241), (239, 68, 68), (34, 211, 238), (30, 20, 50)]),
    "photo-dusk": lambda: photo(5, ((74, 96, 140), (246, 170, 110)), ((70, 58, 60), (28, 24, 30)), [(200, 120, 80), (90, 70, 70), (240, 200, 150), (60, 70, 90)]),
    "photo-forest": lambda: photo(8, ((190, 214, 222), (226, 232, 214)), ((62, 98, 58), (28, 46, 30)), [(88, 132, 70), (150, 170, 90), (46, 70, 44), (196, 190, 150)]),
}

cache = {}


def png(name):
    if name not in cache:
        out = io.BytesIO()
        COVERS[name]().save(out, "PNG")
        cache[name] = out.getvalue()
    return cache[name]


class Server(http.server.ThreadingHTTPServer):
    # 一頁同時要十幾張，預設只排 5 個，多的會被拒絕、那張封面就一直空著。
    request_queue_size = 64


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = png(self.path.strip("/").split(".")[0])
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    for name in COVERS:
        png(name)
    if len(sys.argv) > 1:
        sheet = Image.new("RGB", (240 * len(COVERS), 240))
        for i, name in enumerate(COVERS):
            sheet.paste(Image.open(io.BytesIO(png(name))).resize((240, 240)), (240 * i, 0))
        sheet.save(sys.argv[1], quality=88)
    else:
        Server(("127.0.0.1", 48052), Handler).serve_forever()
