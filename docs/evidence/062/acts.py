"""每個驗收例子從真的 App 走一遍，截圖並印出看到的字。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/062/acts.py <sound_lab 的 App> <輸出目錄>
"""
import base64, os, signal, subprocess, sys, time, urllib.parse, urllib.request

APP, OUT = map(os.path.abspath, sys.argv[1:3])
os.makedirs(OUT, exist_ok=True)


def call(path, **q):
    url = f'http://127.0.0.1:47993/{path}?' + urllib.parse.urlencode(q)
    body = urllib.request.urlopen(url, timeout=20).read().decode().strip()
    if body.startswith(('ERROR', 'unknown')):
        raise RuntimeError(f'{path} {q}: {body[:600]}')
    return body


def shot(name):
    open(f'{OUT}/{name}.png', 'wb').write(base64.b64decode(call('shot')))


def mine():
    ps = subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in ps.splitlines() if l.strip().split(None, 1)[1].startswith(APP + '/')]


def key(k, wait=.35):
    call('key', k=k)
    time.sleep(wait)


def queue(n=6):
    """右側面板「接下來」底下的曲名。"""
    t = call('texts').split('|')
    t = t[len(t) - 1 - t[::-1].index('接下來') + 1:]
    return [x for x in t if x in NAMES or x.startswith('m')][:n]


NAMES = {'a', 'b', 'badx', 'c', 'd'}
checks = []


def check(name, ok, seen=''):
    checks.append(ok)
    print('ok  ' if ok else 'FAIL', name, seen, flush=True)


def main():
    call('size', w=800, h=600)
    call('level', v=.6)
    # 佇列沒有下一首時加歌。
    call('add', ids='a')
    call('resume')
    time.sleep(1)
    call('click', key='queue-button')
    time.sleep(.8)
    check('800x600: the queue button floats the panel', '沒有接下來的歌' in call('texts'))
    shot('queue-floating-empty')
    call('slow', v=6)
    call('add', ids='b,c,d')
    time.sleep(.5)
    shot('queue-arrival-midway')
    call('slow', v=1)
    time.sleep(1)
    check('adding a song replaces the line', '沒有接下來的歌' not in call('texts'), queue())
    shot('queue-floating')
    key('escape', .8)
    check('Esc closes it', '接下來' not in call('texts'))
    call('click', key='queue-button')
    time.sleep(.8)
    call('click', x=300, y=300)
    time.sleep(.8)
    check('a click outside closes it', '接下來' not in call('texts'))

    # 只用鍵盤。
    call('size', w=1280, h=800)
    time.sleep(1)
    walked = []
    for _ in range(30):
        key('tab', .08)
        walked.append(call('ring'))
        if walked[-1] == 'queue row':
            break
    check('Tab walks into the queue', call('ring') == 'queue row', queue())
    shot('keys-1-tab')
    key('down')
    shot('keys-2-down')
    key('alt+up')
    check('alt+up moves c above b', queue(3) == ['c', 'b', 'd'], queue())
    shot('keys-3-alt-up')
    key('delete', .7)
    check('Delete removes c, the next row is selected', queue(2) == ['b', 'd'], queue())
    shot('keys-4-delete')
    key('enter', 1.2)
    check('Enter plays b', call('state').startswith('b playing'), call('state'))
    shot('keys-5-enter')

    # 長清單，點「接下來」回開頭。
    call('many')
    time.sleep(.5)
    call('wheel', x=1150, y=700, dy=9000)
    time.sleep(.5)
    far = queue()
    call('click', key='up-next-title')
    time.sleep(1)
    check('the title scrolls back to the start', 'd' in queue(2) and 'd' not in far, f'{far[:2]} -> {queue(2)}')

    # 首頁多選。
    # 先前 Tab 選到的那首不算：走回首頁的清單按 Esc 清掉。
    for _ in range(30):
        key('tab', .08)
        if call('ring') == 'row':
            break
    key('escape')
    call('hold', k='meta', down=1)
    call('click', text='示範歌曲 4', first=1)
    call('click', text='示範歌曲 7', first=1)
    call('hold', k='meta', down=0)
    time.sleep(.8)
    check('selecting two shows the action bar', '已選擇 2 首' in call('texts'))
    shot('home-multi-dark')
    call('click', text='示範歌曲 4', right=1)
    time.sleep(.7)
    shot('home-multi-menu')
    call('click', text='加入佇列', last=1)
    time.sleep(.7)
    n = call('count')
    check('the menu adds both', n.endswith('示範歌曲 4,示範歌曲 7'), n)
    key('escape')
    key('escape')

    # 按住播放列與圓鈕，放慢看。
    call('hover', x=700, y=30)
    time.sleep(.3)
    shot('flex-0-rest')
    call('down', x=745, y=752)
    call('move', x=790, y=735)
    time.sleep(.4)
    shot('flex-1-held')
    print('     bar at rest / held:', call('bar'))
    call('up')
    time.sleep(.8)
    print('     bar after release: ', call('bar'))
    # 拖進度經過按鈕：只有時間。
    call('down', x=745, y=752)
    call('move', key='volume-button')
    time.sleep(1)
    check('dragging the position over the speaker shows only the time', call('open') == '0')
    shot('seek-over-buttons')
    call('up')
    # 手機寬：沒有喇叭鈕。
    call('size', w=390, h=844)
    time.sleep(1)
    check('no speaker button at phone width', call('has', key='volume-button') == '0')
    shot('phone-390-dark')


signal.signal(signal.SIGALRM, lambda *_: sys.exit('timed out'))
signal.alarm(110)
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
    main()
finally:
    for pid in mine():
        os.kill(pid, signal.SIGTERM)
print(f'{sum(checks)}/{len(checks)}')
sys.exit(0 if all(checks) else 1)
