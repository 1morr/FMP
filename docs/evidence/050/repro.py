#!/usr/bin/env python3
"""用真的外殼跑票 050 的情況，印出數字並截圖。先照 README 建好 App。

  python3 repro.py <App 的路徑或 pid> [情況,情況…] [--out 資料夾] [--at x,y]

給路徑時腳本自己開 App（不搶前景）、跑完關掉；給 pid 時用已經開著的那個。
情況：toast panel title queue restore table long menu laps a11y，不寫就全跑。
--out：截圖放哪裡，預設 build/t050。--at：視窗左上角放哪裡，預設 0,30。
"""

import argparse
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request

here = os.path.dirname(os.path.abspath(__file__))
LAB = "http://127.0.0.1:48051"
COVERS = "http://127.0.0.1:48050"


def run(*args):
    return subprocess.run(args, capture_output=True, text=True, timeout=60).stdout.strip()


def answers(url):
    try:
        urllib.request.urlopen(url, timeout=2).read()
        return True
    except OSError:
        return False


def c(path, **query):
    """對測試入口（lab.dart）下一個指令。"""
    try:
        url = f"{LAB}{path}?{urllib.parse.urlencode(query)}"
        return urllib.request.urlopen(url, timeout=15).read().decode().strip()
    except OSError as e:
        return f"FAIL {e}"


def size(w, h):
    """真的調整視窗。螢幕放不下時照實印出來。"""
    x, y = args.at.split(",")
    run(
        "osascript",
        "-e", f'tell application "System Events" to tell (first process whose unix id is {pid})',
        "-e", f"set position of window 1 to {{{x}, {y}}}",
        "-e", f"set size of window 1 to {{{w}, {h}}}",
        "-e", f"set position of window 1 to {{{x}, {y}}}",
        "-e", "end tell",
    )
    c("/size", real="1")
    time.sleep(0.3)
    got = c("/size").split("(")[1].split(")")[0] if "(" in c("/size") else "?"
    if got != f"{w:.1f}, {h:.1f}":
        print(f"  注意：要 {w}×{h}，視窗實際是 {got}")


def shot(name):
    if "ok" not in c("/frame"):
        print("  注意：App 沒有出幀，視窗可能被完全蓋住")
    time.sleep(0.35)
    run("screencapture", "-x", "-o", "-l", window, f"{args.out}/{name}.png")


def open_page(w, h, path="/home", covers="a,b,c,d,e,f,g,h,i,j"):
    c("/key", k="esc")
    c("/go", p="/library")
    c("/theme", m="light")
    size(w, h)
    c("/demo", covers=covers)
    time.sleep(0.3)
    c("/go", p=path)
    time.sleep(0.7)
    c("/scroll", axis="y", v=0)
    c("/scroll", axis="x", v=0)
    c("/errors")


def at():
    """頁面的（直捲, 橫捲）。"""
    first = lambda axis: (c("/scroll", axis=axis).split("/") or ["-"])[0] or "-"
    return f"直 {first('y')} 橫 {first('x')}"


def tab_until(text, limit=20):
    for _ in range(limit):
        c("/key", k="tab")
        time.sleep(0.12)
        if text in c("/focus"):
            return
    sys.exit(f"Tab 走不到 {text}")


def switch_apps():
    c("/life")
    time.sleep(0.4)


def close_menu():
    # 剛捲完要先畫出來，不然點到的是舊位置。1280 寬時這裡一定是一張封面。
    c("/frame")
    time.sleep(0.1)
    c("/tapat", x=540, y=560, right="1")
    time.sleep(0.6)
    if "加入佇列" not in c("/texts"):
        sys.exit("右鍵選單沒有打開")
    c("/key", k="esc")
    time.sleep(0.6)


def toast():
    open_page(1280, 800)
    c("/push", p="/player")
    time.sleep(1)
    c("/toast")
    time.sleep(0.8)
    print("提示的字：", c("/rect", text="示範提示：這首播不了，因為連不上網路"))
    shot("toast")
    c("/key", k="esc")
    time.sleep(5)


def panel():
    open_page(800, 600)
    c("/tap", tip="顯示詳情面板")
    time.sleep(1)
    print("曲名：", c("/rect", type="NowPlayingTitle"))
    print("播放列：", c("/rect", type="TransportBar"))
    print("例外：", c("/errors"))
    shot("panel")
    c("/key", k="esc")
    time.sleep(0.7)


def title():
    open_page(1280, 560, covers="a")
    c("/scroll", axis="y", v="max")
    time.sleep(0.5)
    print("560 高捲到底：", at())
    size(1280, 630)
    time.sleep(0.8)
    print("拉到 630 高：", at())
    shot("title")


def queue():
    open_page(800, 600)
    tab_until('"佇列"')
    time.sleep(0.3)
    print("佇列鈕：", c("/focus"))
    print("播放列：", c("/rect", type="TransportBar"))
    shot("queue")


def restore():
    for name, leave, scroll in [
        ("app", switch_apps, dict(axis="x", v=200)),
        ("menu", close_menu, dict(axis="x", v=200)),
        ("top", switch_apps, dict(axis="y", v=0)),
    ]:
        open_page(1280, 800)
        tab_until("168x")
        c("/scroll", **scroll)
        before = at()
        leave()
        print(f"焦點在封面，{name}：{before} → {at()}")
        shot(f"restore-{name}")


def table():
    for page, node, w, h, leave in [
        ("/home", "home charts", 1280, 800, switch_apps),
        ("/home", "home charts", 1280, 800, close_menu),
        ("/queue", "queue table", 800, 600, switch_apps),
        ("/search", "search results", 800, 600, switch_apps),
    ]:
        open_page(w, h, path=page)
        tab_until(node)
        c("/scroll", axis="y", v="max")
        before = at()
        leave()
        after = at()
        c("/key", k="down")
        time.sleep(0.3)
        print(f"焦點在 {page} 的列，{leave.__name__}：{before} → {after}；按 ↓ 後 {at()} {c('/focus')}")
        shot(f"table-{page[1:]}-{leave.__name__}")


def long():
    """選取的列被捲遠、清單已經卸掉它：按鍵要把它捲回來。"""
    for count in (35, 500):
        for page, node in [("/queue", "queue table"), ("/search", "search results")]:
            open_page(800, 600, path=page, covers=",".join("abcdefghij"[i % 10] for i in range(count)))
            tab_until(node)

            def far():
                # 清單的總長在捲到之前是估的，多捲幾次才到底。
                for _ in range(3):
                    c("/scroll", axis="y", v="max")
                    time.sleep(0.15)
                return at()

            for key in ("down", "f10", "tab"):
                before = far()
                if key == "tab":
                    c("/key", k="tab")
                    for _ in range(20):
                        c("/key", k="tab", shift="1")
                        time.sleep(0.12)
                        if node in c("/focus"):
                            break
                else:
                    c("/key", k=key, shift="1" if key == "f10" else "0")
                time.sleep(0.6)
                menu = ""
                if key == "f10":
                    menu = f"，選單開了：{'加入佇列' in c('/texts') or '從佇列移除' in c('/texts')}"
                    shot(f"long-{page[1:]}-{count}-menu")
                    c("/key", k="esc")
                    time.sleep(0.5)
                print(f"{page} {count} 首，{key}：{before} → {at()} {c('/focus')}{menu}", flush=True)
            shot(f"long-{page[1:]}-{count}")


def menu():
    """選單鍵：同一幀裡連按、按住、接著換頁或移動選取。選取的列看得到與捲遠各一次。"""
    pages = [("/home", "home charts", 10), ("/queue", "queue table", 35), ("/search", "search results", 35)]
    for page, node, count in pages:
        other = "/queue" if page == "/search" else "/search"
        for far in (False, True):
            for steps in ("menu", "menu,menu", "repeat", "menu,down", f"menu,push:{other}", "menu,push:/player"):
                # 列看得到時選單馬上開，接著的那一步不在這裡量。
                if not far and steps not in ("menu", "menu,menu", "repeat"):
                    continue
                open_page(800, 600, path=page, covers=",".join("abcdefghij"[i % 10] for i in range(count)))
                tab_until(node)
                if far:
                    for _ in range(3):
                        c("/scroll", axis="y", v="max")
                        time.sleep(0.1)
                c("/burst", do=steps)
                time.sleep(0.6)
                opened = c("/menus").split(" ")[0]
                if far and steps != "menu":
                    shot(f"menu-{page[1:]}-{steps.replace(',', '-').replace(':/', '-')}")
                c("/key", k="esc")
                time.sleep(0.4)
                print(f"{page} {'捲遠' if far else '看得到'} {steps}：選單 {opened} 層，Esc 一次後 {c('/menus').split(' ')[0]} 層；例外 {c('/errors')[:80]}", flush=True)


def laps():
    open_page(800, 600)
    stops = []
    for i in range(50):
        c("/key", k="tab")
        time.sleep(0.12)
        stops.append(c("/focus"))
        if i in (24, 25, 26):
            shot(f"laps{i + 1}")
    for i, stop in enumerate(stops):
        print(i + 1, stop)
    names = [s.split('"')[1] if '"' in s else None for s in stops]
    print("兩圈順序相同：", names[:25] == names[25:], "；沒有外框的步數：", names.count(None))


def a11y():
    open_page(1280, 800)
    c("/size", w=1280, h=800)
    c("/semantics")
    c("/key", k="tab")
    time.sleep(0.3)
    print("焦點：", c("/focus"))
    c("/errors")
    c("/sweep", **{"from": 1280, "to": 800, "h": 800})
    time.sleep(1)
    errors = c("/errors")
    print("1280 縮到 800 的例外：", 0 if errors == "none" else errors.count("----") + 1)
    if errors != "none":
        print(errors[:800])


CASES = dict(toast=toast, panel=panel, title=title, queue=queue, restore=restore, table=table, long=long, menu=menu, laps=laps, a11y=a11y)

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("app")
parser.add_argument("cases", nargs="?", default=",".join(CASES))
parser.add_argument("--out", default="build/t050")
parser.add_argument("--at", default="0,30")
args = parser.parse_args()
os.makedirs(args.out, exist_ok=True)

covers = None
if not answers(f"{COVERS}/a.jpg"):
    covers = subprocess.Popen([sys.executable, os.path.join(here, "covers.py")])
opened = not args.app.isdigit()
try:
    if opened:
        app = os.path.realpath(args.app)
        if answers(f"{LAB}/size"):
            sys.exit("已經有一個測試入口開著，先關掉它，或改給它的 pid")
        run("open", "-g", "-n", app)
        for _ in range(30):
            if answers(f"{LAB}/size"):
                break
            time.sleep(1)
        pid = run("pgrep", "-f", f"{app}/Contents/MacOS/").split()[0]
    else:
        pid = args.app
    window = run("swift", os.path.join(here, "window.swift"), pid)
    if not window:
        sys.exit(f"找不到 pid {pid} 的視窗")
    c("/lang", l="zhTw")
    for case in args.cases.split(","):
        print(f"== {case}", flush=True)
        CASES[case]()
finally:
    if opened and "pid" in globals():
        run("kill", pid)
    if covers:
        covers.terminate()
