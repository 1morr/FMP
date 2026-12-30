"""審查打回的兩項，從真的 App 走一遍：分開多選後連按 Delete；720×560 的動作列和音量浮層。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/062/review.py <sound_lab 的 App> <輸出目錄>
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


checks = []


def check(name, ok, seen=''):
    checks.append(ok)
    print('ok  ' if ok else 'FAIL', name, seen, flush=True)


def pick(*titles, last=1):
    """同名的歌首頁與佇列都有時，last=1 是佇列那邊的。"""
    call('hold', k='meta', down=1)
    for t in titles:
        call('click', text=t, last=last)
        time.sleep(.2)
    call('hold', k='meta', down=0)


def main():
    call('level', v=.6)
    call('size', w=1280, h=800)
    call('add', ids='a,b,c,d,b2,c2,d2,a2')
    call('resume')
    time.sleep(1.5)
    pick('d', 'b')
    shot('delete-0-picked')
    # 剩下 c,b2,c2,d2,a2，焦點本來在 b。
    for i, want in enumerate(['c*', 'b2*', 'c2*', 'd2*', 'a2*', '']):
        call('key', k='delete')
        time.sleep(.6)
        check(f'Delete {i + 1} leaves one selected row with the focus', call('rows') == want, repr(call('rows')))
        if i == 0:
            shot('delete-1')
    check('the queue is empty', '沒有接下來的歌' in call('texts'))

    call('size', w=720, h=560)
    time.sleep(.8)
    pick('示範歌曲 1', '示範歌曲 4')
    for lang in ('zh-TW', 'zh-CN', 'en'):
        call('hover', x=400, y=200)
        call('lang', v=lang)
        time.sleep(.6)
        before = call('frames')
        call('hover', key='volume-button')
        time.sleep(.6)
        both = call('frames')
        shot(f'both-720-{lang}')
        f = {l.split()[0]: list(map(float, l.split()[1:])) for l in both.split(';')}
        bar, slider = f['bar'], f['slider']
        panel_left = slider[0] - 16
        check(f'{lang}: 8 or more between them', bar[0] + bar[2] + 8 <= panel_left + .5,
              f'bar {bar[0]:.0f}-{bar[0] + bar[2]:.0f}, panel {panel_left:.0f}-{slider[0] + slider[2] + 16:.0f}')
        check(f'{lang}: the bar does not move', both.startswith(before))
    call('click', x=bar[0] + bar[2] - 22, y=bar[1] + 22)
    time.sleep(.6)
    check('the × clears the selection, the volume stays', 'bar' not in call('frames') and 'Volume(0.6)' in call('state'), call('state'))


def reselect():
    """第二輪：清掉多選後按住 ⌘ 選下一批，第 1 首不能自己被選取。"""
    call('hover', x=700, y=600)
    call('lang', v='zh-TW')
    call('size', w=1280, h=800)
    call('add', ids='a')
    time.sleep(1)

    def bar():
        f = [l.split() for l in call('frames').split(';') if l.startswith('bar')]
        return list(map(float, f[0][1:])) if f else None

    for name in ('add to the queue', 'the ×', 'Esc'):
        pick('Demo Song 3', '示範歌曲 4', last=0)
        time.sleep(.6)
        if name == 'the ×':
            b = bar()
            call('click', x=b[0] + b[2] - 22, y=b[1] + 22)
        elif name == 'Esc':
            call('key', k='escape')
        else:
            call('click', text='加入佇列', last=1)
        time.sleep(.6)
        check(f'{name}: cleared', call('picked') == '', repr(call('picked')))
        call('hold', k='meta', down=1)
        time.sleep(.3)
        check(f'{name}: holding ⌘ picks nothing', call('picked') == '', repr(call('picked')))
        call('hold', k='meta', down=0)
        pick('Demo Song 6', '示範歌曲 7', last=0)
        time.sleep(.6)
        check(f'{name}: only the two clicked', call('picked') == 'Demo Song 6,示範歌曲 7', call('picked'))
        if name == 'add to the queue':
            shot('second-batch')
        before = int(call('count').split()[0])
        call('click', text='加入佇列', last=1)
        time.sleep(.8)
        after = call('count')
        check(f'{name}: two more in the queue', int(after.split()[0]) == before + 2, after)


signal.signal(signal.SIGALRM, lambda *_: sys.exit('timed out'))
signal.alarm(80)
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
    reselect()
finally:
    for pid in mine():
        os.kill(pid, signal.SIGTERM)
print(f'{sum(checks)}/{len(checks)}')
sys.exit(0 if all(checks) else 1)
