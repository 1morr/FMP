"""玻璃有沒有單格的明暗跳動：首頁捲到播放列壓在彩色封面上，滑鼠在播放列上移動 20 秒，把 Flutter
畫的每一格都取下來，播放列切成 16×2 格，比前後兩格畫面的平均亮度。超過一半的格子同時變超過 LIMIT 就是
一次突變。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/062/flicker.py <sound_lab 的 App> <輸出目錄> <dark|light>
"""
import base64, os, signal, subprocess, sys, time, urllib.parse, urllib.request

APP, OUT, THEME = sys.argv[1:4]
APP = os.path.abspath(APP)
LIMIT = 4  # 0–255 的亮度


def call(path, **q):
    url = f'http://127.0.0.1:47993/{path}?' + urllib.parse.urlencode(q)
    body = urllib.request.urlopen(url, timeout=60).read().decode().strip()
    if body.startswith(('ERROR', 'unknown')):
        raise RuntimeError(f'{path}: {body[:400]}')
    return body


def mine():
    ps = subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in ps.splitlines() if l.strip().split(None, 1)[1].startswith(APP + '/')]


def rows(text):
    return [list(map(float, l.split())) for l in text.split('\n') if len(l.split()) == 33]


def jumps(frames):
    found = []
    for a, b in zip(frames, frames[1:]):
        changed = sum(abs(x - y) > LIMIT for x, y in zip(a[1:], b[1:]))
        if changed > 16:
            found.append((b[0] / 1000, changed))
    return found


signal.signal(signal.SIGALRM, lambda *_: sys.exit('timed out'))
signal.alarm(100)
for _ in range(20):
    if not subprocess.run(['pgrep', '-x', 'FMP Dev'], capture_output=True).stdout:
        break
    time.sleep(1)
else:
    sys.exit('another FMP Dev is open')
subprocess.run(['open', '-g', '-n', APP], check=True)
try:
    for _ in range(60):
        try:
            call('state')
            break
        except (OSError, RuntimeError):
            time.sleep(.3)
    time.sleep(1.5)
    call('size', w=720, h=560)
    call('theme', m=THEME)
    call('add', ids='a')
    call('resume')
    time.sleep(1)
    # 展開到第 20 名，捲到第 7 首的封面在播放列底下。
    call('wheel', x=400, y=300, dy=60)
    time.sleep(.5)
    call('click', text='顯示第 6–20 名')
    time.sleep(1)
    call('wheel', x=400, y=300, dy=-10)
    time.sleep(.8)
    os.makedirs(OUT, exist_ok=True)
    open(f'{OUT}/flicker-{THEME}.png', 'wb').write(base64.b64decode(call('shot')))
    if '示範歌曲 7' not in call('texts'):
        sys.exit('the chart did not expand')
    frames = rows(call('sweep', s=20))
    found = jumps(frames)
    spread = max(max(f[1:]) - min(f[1:]) for f in frames)
    mean = sum(sum(f[1:]) for f in frames) / 32 / len(frames)
    print(f'{THEME}: {len(frames)} frames in {(frames[-1][0] - frames[0][0]) / 1000:.1f} s, mean luma {mean:.1f}, '
          f'spread across the bar {spread:.0f}, jumps {len(found)} {found[:8]}')
    control = jumps(rows(call('flip', m='light' if THEME == 'dark' else 'dark')))
    print(f'control, an instant theme change: jumps {len(control)}')
finally:
    for pid in mine():
        os.kill(pid, signal.SIGTERM)
sys.exit(0 if len(frames) > 600 and not found and control else 1)
