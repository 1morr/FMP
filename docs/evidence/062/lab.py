"""開 lab.dart 建出來的 App、照指定的那一段拍圖，拍完關掉自己開的那一個。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/062/lab.py <FMP Dev.app> <輸出目錄> <段>
"""
import os, signal, subprocess, sys, time, json, urllib.parse, urllib.request

APP, OUT, PART = sys.argv[1:4]
os.makedirs(OUT, exist_ok=True)
MINE = {'look', 'volume', 'hover-volume', 'player', 'slider'}


def call(path, timeout=20, **q):
    port = 47992 if path in MINE else 47991
    url = f'http://127.0.0.1:{port}/{path}?' + urllib.parse.urlencode(q)
    body = urllib.request.urlopen(url, timeout=timeout).read()
    if body.startswith(b'ERROR') or body.startswith(b'unknown'):
        raise RuntimeError(f'{path} {q}: {body.decode()}')
    return body


def shot(name):
    open(f'{OUT}/{name}.png', 'wb').write(call('shot'))


def drafts():
    call('demo', covers='mixed')
    call('volume', v='0.6')
    for w, h in ((1280, 800), (720, 560)):
        call('size', w=w, h=h)
        for mode in ('dark', 'light'):
            call('theme', m=mode)
            for look in ('inline', 'popover'):
                call('hover', x=2, y=h // 2)
                time.sleep(.5)
                call('look', v=look)
                call('hover-volume')
                time.sleep(.7)
                shot(f'{look}-{w}-{mode}')
    call('hover', x=2, y=200)
    time.sleep(.5)
    shot('rest-720-light')


def boc():
    """B（直）與 C（橫）：四張加播放頁。"""
    call('demo', covers='mixed')
    call('volume', v='0.6')

    def pair(name):
        for look in ('vertical', 'horizontal'):
            call('hover', x=2, y=300)
            time.sleep(.6)
            call('look', v=look)
            call('hover-volume')
            time.sleep(.6)
            print(name, look, call('slider').decode().strip())
            shot(f'{look}-{name}')

    for w, h in ((1280, 800), (720, 560)):
        call('size', w=w, h=h)
        for mode in ('dark', 'light'):
            call('theme', m=mode)
            pair(f'{w}-{mode}')
    call('size', w=1280, h=800)
    call('theme', m='dark')
    call('player')
    pair('player')


running = subprocess.run(['pgrep', '-x', 'FMP Dev'], capture_output=True, text=True).stdout.split()
if running:
    sys.exit(f'another FMP Dev is open: {running}')
# 卡住時照樣走 finally，不留下還開著的 App。
signal.signal(signal.SIGALRM, lambda *_: sys.exit('timed out'))
signal.alarm(int(os.environ.get('LAB_LIMIT', '120')))
subprocess.run(['open', '-g', '-n', APP], check=True)
pid = None
try:
    for _ in range(60):
        try:
            pid = json.loads(call('info', timeout=2))['pid']
            call('volume', v='1')
            break
        except (OSError, RuntimeError):
            time.sleep(.5)
    else:
        raise SystemExit('the lab did not answer')
    globals()[PART]()
    print('done')
finally:
    # 只關從這一份 App 開出來的。
    for line in subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout.splitlines():
        p, comm = line.strip().split(None, 1)
        if comm.startswith(os.path.abspath(APP) + '/'):
            os.kill(int(p), signal.SIGTERM)
