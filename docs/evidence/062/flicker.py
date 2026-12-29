"""玻璃有沒有單格的明暗跳動：首頁捲到播放列壓在彩色封面上，滑鼠在播放列上移動 20 秒，同時用
ScreenCaptureKit 每秒 60 格錄視窗，把播放列切成 16×2 格，比前後兩格畫面的平均亮度。超過一半的格子同時變
超過 LIMIT 就是一次突變。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/062/flicker.py <sound_lab 的 App> <record> <dark|light>
"""
import math, os, signal, subprocess, sys, tempfile, time, urllib.parse, urllib.request

APP, RECORD, THEME = sys.argv[1:4]
APP, RECORD = map(os.path.abspath, (APP, RECORD))

LIMIT = 4  # 0–255 的亮度
SECONDS = 20


def call(path, **q):
    url = f'http://127.0.0.1:47993/{path}?' + urllib.parse.urlencode(q)
    body = urllib.request.urlopen(url, timeout=20).read().decode().strip()
    if body.startswith(('ERROR', 'unknown')):
        raise RuntimeError(f'{path}: {body[:400]}')
    return body


def mine():
    ps = subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in ps.splitlines() if l.strip().split(None, 1)[1].startswith(APP + '/')]


def record(rect, act):
    log = tempfile.NamedTemporaryFile('w', suffix='.txt', delete=False)
    rec = subprocess.Popen([RECORD, 'grid', call('info'), '60', *map(str, rect), '16', '2'], stdout=log)
    time.sleep(1.5)
    act()
    time.sleep(.3)
    rec.terminate()
    rec.wait()
    rows = [list(map(float, l.split())) for l in open(log.name).read().split('\n')[1:] if len(l.split()) == 33]
    os.unlink(log.name)
    return rows


def jumps(rows):
    found = []
    for a, b in zip(rows, rows[1:]):
        changed = sum(abs(x - y) > LIMIT for x, y in zip(a[1:], b[1:]))
        if changed > 16:
            found.append((round(b[0] - rows[0][0], 2), changed))
    return found


signal.signal(signal.SIGALRM, lambda *_: sys.exit('timed out'))
signal.alarm(75)
if subprocess.run(['pgrep', '-x', 'FMP Dev'], capture_output=True).stdout:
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
    # 展開到第 20 名，捲到封面在播放列底下。
    call('wheel', x=400, y=300, dy=120)
    time.sleep(.5)
    left, top, size = call('bar').split()
    w, h = size.split('x')
    rect = [round(float(v)) for v in (left, top, w, h)]
    print('bar', rect)

    def sweep():
        end = time.time() + SECONDS
        i = 0
        while time.time() < end:
            x = rect[0] + rect[2] / 2 + math.sin(i / 14) * rect[2] * .47
            y = rect[1] + rect[3] / 2 + math.sin(i / 5) * rect[3] * .4
            call('hover', x=x, y=y)
            i += 1

    rows = record(rect, sweep)
    found = jumps(rows)
    mean = sum(map(sum, (r[1:] for r in rows))) / (32 * max(1, len(rows)))
    print(f'{THEME}: {len(rows)} frames in {rows[-1][0] - rows[0][0]:.1f} s, mean luma {mean:.1f}, jumps {len(found)} {found[:8]}')

    # 量法自己抓不抓得到：換一次深淺色，整條同時變。
    other = 'light' if THEME == 'dark' else 'dark'
    control = jumps(record(rect, lambda: (call('slow', v=.001), call('theme', m=other), call('slow', v=1), time.sleep(.5))))
    print('control, one instant theme change: jumps', len(control))
finally:
    for pid in mine():
        os.kill(pid, signal.SIGTERM)
sys.exit(0 if len(rows) > 300 and not found and control else 1)
