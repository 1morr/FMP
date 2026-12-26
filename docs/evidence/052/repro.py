#!/usr/bin/env python3
"""用真的外殼跑票 052 的情況，截圖並印出數字。先用 build.sh 建好 App。

  python3 repro.py <App 的路徑或 pid> [情況,情況…] [--out 資料夾] [--at x,y]
  dart run tool/device_lock.dart -- python3 repro.py ios:<模擬器 udid> mobile

給路徑時自己開 App（不搶前景）、跑完關掉；給 pid 時用已經開著的那個。
每種情況一分鐘以內，情況的名字見最下面的 CASES。
"""

import argparse
import re
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request

from PIL import Image

here = os.path.dirname(os.path.abspath(__file__))
LAB = "http://127.0.0.1:48053"
COVERS = "http://127.0.0.1:48052"
ALL = "purple,indigo,bluered,redblue,black,white,yellow,photo-neon,photo-dusk,photo-forest".split(",")


def run(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=60).stdout.strip()


def answers(url):
    try:
        urllib.request.urlopen(url, timeout=2).read()
        return True
    except OSError:
        return False


def c(path, **query):
    try:
        url = f"{LAB}{path}?{urllib.parse.urlencode(query)}"
        return urllib.request.urlopen(url, timeout=15).read().decode().strip()
    except OSError as e:
        return f"FAIL {e}"


def size(w, h):
    """真的調整視窗。螢幕放不下時照實印出來。"""
    c("/size", real="1")
    x, y = args.at.split(",")
    run(
        "osascript",
        "-e", f'tell application "System Events" to tell (first process whose unix id is {pid})',
        "-e", f"set position of window 1 to {{{x}, {y}}}",
        "-e", f"set size of window 1 to {{{w}, {h}}}",
        "-e", "end tell",
    )
    time.sleep(0.3)
    got = c("/size").split("(")[1].split(")")[0]
    if got != f"{w:.1f}, {h:.1f}":
        print(f"  注意：要 {w}×{h}，視窗實際是 {got}")


def shot(name, wait=0.35):
    if "ok" not in c("/frame"):
        print("  注意：App 沒有出幀，視窗可能被完全蓋住")
    time.sleep(wait)
    path = f"{args.out}/{name}.png"
    if sim:
        run("xcrun", "simctl", "io", sim, "screenshot", path)
    else:
        run("screencapture", "-x", "-o", "-l", window, path)
    return path


def demo(first, **more):
    """佇列第一首用 [first] 這張封面，後面接其他的。"""
    rest = [n for n in ALL if n != first]
    c("/demo", covers=",".join([first] + rest), **more)


def open_player():
    if not is_open():
        c("/push", p="/player")
        time.sleep(0.8)


def is_open():
    return "佇列 · 第" in c("/texts")


def close_player():
    if is_open():
        c("/key", k="esc")
        time.sleep(0.6)


def contrast(path, **query):
    """截圖上那段字（或圖示）的框裡，最亮與最暗的像素之間的對比。"""
    x, y, w, h = map(int, re.findall(r"-?\d+", c("/rect", **query))[:4])
    im = Image.open(path).convert("RGB")
    k = im.width / 1280
    line = lambda v: v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    box = im.crop((int(x * k), int(y * k), int((x + w) * k), int((y + h) * k)))
    lum = [0.2126 * line(r / 255) + 0.7152 * line(g / 255) + 0.0722 * line(b / 255) for r, g, b in box.getdata()]
    return (max(lum) + 0.05) / (min(lum) + 0.05)


READ = {
    "曲名": dict(text="末班車"),
    "作者": dict(text="灰階合唱團"),
    "時間": dict(text="1:36"),
    "音源": dict(text="Bilibili"),
    "來源": dict(text="佇列 · 第 1 / 10 首"),
    "隨機": dict(key="player-shuffle"),
    "下一首": dict(key="player-next"),
    "收起": dict(key="player-collapse"),
}


def covers():
    """每種封面顏色，深淺各一張；量截圖上字與圖示的對比。"""
    size(1280, 690)
    for theme in ("dark", "light"):
        c("/theme", m=theme)
        for name in ALL:
            demo(name)
            open_player()
            time.sleep(0.9)
            path = shot(f"cover-{name}-{theme}", 0.1)
            print(f"  {theme} {name}：", " ".join(f"{k} {contrast(path, **q):.1f}" for k, q in READ.items()))


def motion():
    """放慢 8 倍，截打開、收起、換歌途中；再看減少動態效果。"""
    size(1280, 690)
    c("/theme", m="dark")
    demo("bluered")
    close_player()
    c("/slow", x=8)
    c("/tap", key="transport-open")
    for i in range(4):
        shot(f"open-{i}", 0.15 if i else 0)
    c("/slow", x=1)
    time.sleep(0.8)
    c("/slow", x=8)
    c("/key", k="esc")
    for i in range(4):
        shot(f"close-{i}", 0.1 if i else 0)
    c("/slow", x=1)
    time.sleep(0.6)
    open_player()
    c("/play", i=6)
    time.sleep(1)
    c("/play", i=0)
    time.sleep(1)
    c("/slow", x=8)
    c("/play", i=6)
    for i in range(3):
        shot(f"song-{i}", 0.3)
    c("/slow", x=1)
    time.sleep(1)
    for reduced in (0, 1):
        c("/reduced", on=reduced)
        time.sleep(0.5)
        a = Image.open(shot(f"drift-{reduced}-a")).convert("RGB")
        time.sleep(6)
        b = Image.open(shot(f"drift-{reduced}-b")).convert("RGB")
        # 右欄底下沒有字的地方。
        spots = [(x, 1330) for x in range(1300, 2400, 20)]
        moved = sum(a.getpixel(p) != b.getpixel(p) for p in spots)
        print(f"  減少動態效果 {'開' if reduced else '關'}：6 秒後 {len(spots)} 個取樣點有 {moved} 個變了")
    c("/reduced", on=0)


def tab():
    """播放頁按 Tab 走一圈，每一步的外框與名字。"""
    size(1280, 690)
    demo("bluered")
    close_player()
    open_player()
    stops = []
    for _ in range(40):
        c("/key", k="tab")
        time.sleep(0.12)
        now = c("/focus")
        stops.append(now[now.index("ring=") :] if "ring=" in now else "ring=[]")
        if len(stops) > 1 and stops[-1] == stops[0]:
            break
    for i, stop in enumerate(stops):
        print(f"  {i + 1:2} {stop}")
    print("  一圈", len(stops) - 1, "步，沒有外框的：", sum(s == "ring=[]" for s in stops))
    shot("tab")


def menu():
    """桌面的 ⋮ 選單與提示；開著播放頁切深淺色。"""
    size(1280, 690)
    demo("yellow")
    for theme in ("dark", "light"):
        open_player()
        c("/theme", m=theme)
        time.sleep(0.8)
        c("/toast")
        c("/tap", key="player-more")
        time.sleep(0.9)
        shot(f"menu-{theme}")
        c("/key", k="esc")
        time.sleep(0.5)


def wide():
    """桌面，和樣稿並排用。"""
    size(1280, 690)
    for theme in ("dark", "light"):
        c("/theme", m=theme)
        demo("bluered")
        open_player()
        time.sleep(0.8)
        shot(f"wide-{theme}")
    print("例外：", c("/errors"))


def mobile():
    """iPhone 模擬器：封面、⋮、佇列。"""
    for theme in ("dark", "light"):
        c("/theme", m=theme)
        demo("bluered")
        open_player()
        time.sleep(1.2)
        shot(f"phone-cover-{theme}")
        c("/tap", key="player-more", touch=1)
        time.sleep(0.9)
        shot(f"phone-more-{theme}")
        c("/tapat", x=200, y=150, touch=1)
        time.sleep(0.8)
        c("/tap", key="player-dot-queue", touch=1)
        time.sleep(0.9)
        shot(f"phone-queue-{theme}")
        c("/tap", key="player-dot-cover", touch=1)
        time.sleep(0.7)
    print("例外：", c("/errors"))


def short():
    """矮視窗：曲名一行與兩行。"""
    for theme, w, h in (("dark", 1280, 690), ("dark", 1280, 560), ("light", 720, 560)):
        c("/theme", m=theme)
        size(w, h)
        for lines, title in ((1, "末班車"), (2, "【現場】深夜最後一首歌，全場一起唱到天亮，雨停了以後再唱一次的完整版收藏")):
            demo("bluered", title=title)
            open_player()
            time.sleep(0.6)
            shot(f"short-{w}x{h}-{lines}")
            print(f"  {w}×{h} 曲名 {lines} 行：封面", c("/rect", type="PlayerCover"), "控制", c("/rect", type="PlayerControls"))
    print("例外：", c("/errors"))


def before():
    """改前那一版也跑得動的幾張：紫色、藍底紅、矮視窗。"""
    size(1280, 690)
    for theme in ("dark", "light"):
        c("/theme", m=theme)
        for name in ("purple", "bluered"):
            demo(name)
            open_player()
            time.sleep(1.2)
            shot(f"{name}-{theme}")
    size(1280, 560)
    time.sleep(0.5)
    shot("short")
    print("例外：", c("/errors"))


CASES = dict(before=before, covers=covers, wide=wide, short=short, motion=motion, tab=tab, menu=menu, mobile=mobile)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("app")
    parser.add_argument("cases", nargs="?", default=",".join(k for k in CASES if k not in ("mobile", "before")))
    parser.add_argument("--out", default="build/t052/shots")
    parser.add_argument("--at", default="0,30")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    server = None
    if not answers(f"{COVERS}/black.png"):
        server = subprocess.Popen([sys.executable, os.path.join(here, "covers.py")])
        while not answers(f"{COVERS}/black.png"):
            time.sleep(0.5)
    sim = args.app[4:] if args.app.startswith("ios:") else None
    opened = not sim and not args.app.isdigit()
    try:
        if sim:
            run("xcrun", "simctl", "install", sim, "build/ios/iphonesimulator/Runner.app")
            run("xcrun", "simctl", "launch", sim, "com.personal.fmp.t052")
            for _ in range(60):
                if answers(f"{LAB}/size"):
                    break
                time.sleep(0.5)
        elif opened:
            app = os.path.realpath(args.app)
            if answers(f"{LAB}/size"):
                sys.exit("已經有一個測試入口開著，先關掉它，或改給它的 pid")
            run("open", "-g", "-n", app)
            for _ in range(40):
                if answers(f"{LAB}/size"):
                    break
                time.sleep(0.5)
            pid = run("pgrep", "-f", f"{app}/Contents/MacOS/").split()[0]
        else:
            pid = args.app
        window = None if sim else run("swift", os.path.join(here, "window.swift"), pid)
        if not window and not sim:
            sys.exit(f"找不到 pid {pid} 的視窗")
        c("/lang", l="zhTw")
        for case in args.cases.split(","):
            print(f"== {case}", flush=True)
            CASES[case]()
    finally:
        if opened and "pid" in globals():
            run("kill", pid)
        if sim:
            run("xcrun", "simctl", "uninstall", sim, "com.personal.fmp.t052")
        if server:
            server.terminate()
