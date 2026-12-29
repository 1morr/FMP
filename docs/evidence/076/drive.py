"""開 menu_lab 拍圖、量對比與幀時間。用法見 README.md。

python3 drive.py <FMP Dev.app> <輸出目錄> [mid,pages,real,boards,tiers,bench,cover]

照這個順序：boards、tiers 之後回不到首頁，要另外開一次再量 bench、cover。
"""
import json, os, subprocess, sys, time, urllib.parse, urllib.request

APP, OUT = sys.argv[1], sys.argv[2]
PARTS = (sys.argv[3] if len(sys.argv) > 3 else 'mid,pages,boards,tiers').split(',')
os.makedirs(OUT, exist_ok=True)


def call(path, timeout=60, **q):
    url = f'http://127.0.0.1:47991/{path}?' + urllib.parse.urlencode(q)
    body = urllib.request.urlopen(url, timeout=timeout).read()
    if body.startswith(b'ERROR'):
        raise RuntimeError(f'{path} {q}: {body.decode()}')
    return body


def shot(name, texts=False):
    open(f'{OUT}/{name}.png', 'wb').write(call('shot'))
    if texts:
        open(f'{OUT}/{name}.json', 'wb').write(call('texts'))


def point(text, first=False):
    """畫面上看得到的、內容有 [text] 的字的中心。"""
    seen = [t['rect'] for t in json.loads(call('texts'))
            if text in t['text'] and t['rect'][0] >= 0 and t['rect'][3] < SIZE[1] - 90 and t['rect'][2] <= SIZE[0]]
    if not seen:
        raise RuntimeError(f'not on screen: {text}')
    l, t, r, b = seen[0 if first else -1]
    return {'x': (l + r) / 2, 'y': (t + b) / 2}


SIZE = [0, 0]


def size(w, h):
    SIZE[:] = [w, h]
    call('size', w=w, h=h)


def close():
    """點浮層外面關掉選單、確認框。"""
    call('click', x=SIZE[0] - 6, y=6)
    time.sleep(.5)


def pages():
    """四種寬度、深淺色，從真的入口打開選單，亮起一項。"""
    for name, w, h in (('1280', 1280, 800), ('phone', 390, 844), ('720', 720, 560), ('2560', 2560, 1440)):
        size(w, h)
        for m in ('dark', 'light'):
            call('theme', m=m)
            if name in ('1280', 'phone'):
                call('go', p='/settings')
                row, lit = ('倒退 10 秒', '倒退 3 秒') if name == '1280' else ('玻璃效果', '輕量')
                call('click', **point(row, True))
                time.sleep(.6)
                call('hover', text=lit)
                time.sleep(.3)
                shot(f'{name}-settings-{m}')
                close()
                call('hover', x=2, y=2)
            if name != 'phone':
                call('go', p='/home')
                call('click', **point('示範歌曲 3', True), right=1)
                time.sleep(.6)
                call('hover', text='下一首播放')
                time.sleep(.3)
                shot(f'{name}-row-{m}')
                close()
                call('hover', x=2, y=2)


def real():
    """佇列 ⋯ → 清空佇列 → 確認框；減少動態效果；連點、提示、改視窗大小。"""
    size(1280, 800)
    call('go', p='/home')
    for m in ('dark', 'light'):
        call('theme', m=m)
        call('click', x=1255, y=point('接下來')['y'])
        time.sleep(.6)
        shot(f'real-clear-{m}')
        call('click', text='清空佇列')
        time.sleep(.6)
        shot(f'real-confirm-{m}')
        call('click', text='取消')
        time.sleep(.5)
    row = point('示範歌曲 3', True)
    call('reduced', v=1)
    call('slow', v=20)
    call('click', **row, right=1)
    shot('reduced-open')
    call('click', x=1274, y=6)
    shot('reduced-closed')
    call('slow', v=1)
    call('reduced', v=0)
    for i in range(12):
        call('click', x=row['x'] + i * 8, y=row['y'], right=1)
        if i % 4 == 0:
            call('toast', action='重試')
        call('click', x=1274, y=6)
    time.sleep(1)
    shot('stress-after')
    call('click', **row, right=1)
    time.sleep(.6)
    size(1200, 760)
    shot('resize-after')


def boards():
    size(600, 420)
    for m in ('dark', 'light'):
        call('theme', m=m)
        for c in ('white', 'black', 'color'):
            call('board', c=c)
            call('menu', kind='row')
            time.sleep(.6)
            shot(f'board-menu-{m}-{c}', True)
            for lit, tag in (('下一首播放', 'lit'), ('從佇列移除', 'litred')):
                call('hover', text=lit)
                time.sleep(.3)
                shot(f'board-menu-{tag}-{m}-{c}', True)
            close()
            call('hover', x=2, y=2)
            call('menu', kind='clear')
            time.sleep(.6)
            shot(f'board-clear-{m}-{c}', True)
            close()
            call('confirm')
            time.sleep(.6)
            shot(f'board-confirm-{m}-{c}', True)
            close()
            call('toast', action='重試')
            time.sleep(.6)
            shot(f'board-toast-{m}-{c}', True)
            call('click', text='重試')
            time.sleep(.5)


def mid():
    """放慢 10 倍，途中連拍。"""
    size(1280, 800)
    call('theme', m='dark')
    call('go', p='/home')
    call('slow', v=10)
    call('click', **point('示範歌曲 3'), right=1)
    for i in range(6):
        time.sleep(.35)
        shot(f'mid-open-{i}')
    call('slow', v=1)
    time.sleep(.6)
    call('slow', v=10)
    call('click', x=SIZE[0] - 6, y=6)
    for i in range(4):
        time.sleep(.3)
        shot(f'mid-close-{i}')
    call('slow', v=1)
    time.sleep(.6)
    time.sleep(.3)
    call('slow', v=10)
    call('toast', action='重試')
    for i in range(3):
        time.sleep(.3)
        shot(f'mid-toast-{i}')
    call('slow', v=1)
    time.sleep(.5)


def tiers():
    size(600, 420)
    for t in ('refract', 'standard', 'minimal'):
        call('tier', t=t)
        for m in ('dark', 'light'):
            call('theme', m=m)
            call('board', c='color')
            call('menu', kind='row')
            time.sleep(.6)
            shot(f'tier-menu-{t}-{m}')
            close()
            call('confirm')
            time.sleep(.6)
            shot(f'tier-confirm-{t}-{m}')
            close()
            call('toast', action='重試')
            time.sleep(.6)
            shot(f'tier-toast-{t}-{m}')
            call('click', text='重試')
            time.sleep(.5)
    call('tier', t='refract')


def cover():
    size(1280, 800)
    call('theme', m='dark')
    call('go', p='/home')
    call('demo', covers='broken')
    time.sleep(1)
    shot('cover-panel')
    call('push', p='/player')
    time.sleep(1.5)
    shot('cover-player')


def bench():
    size(1280, 800)
    call('theme', m='dark')
    call('go', p='/home')
    with open(f'{OUT}/bench.txt', 'a') as f:
        load = subprocess.run(['sysctl', '-n', 'vm.loadavg'], capture_output=True, text=True).stdout.split()[1]
        f.write(f'load {load} ' + call('bench', n=12, timeout=90).decode())


subprocess.run(['open', '-g', '-n', APP], check=True)
for _ in range(60):
    try:
        info = json.loads(call('info', timeout=3))
        break
    except Exception:
        time.sleep(.5)
else:
    sys.exit('the lab did not start')
try:
    print(info, flush=True)
    call('demo', covers='mixed')
    for part in PARTS:
        start = time.time()
        try:
            globals()[part]()
        except Exception as e:
            print('FAILED', part, e, flush=True)
        print(part, round(time.time() - start, 1), 's', flush=True)
finally:
    subprocess.run(['kill', str(info['pid'])])
