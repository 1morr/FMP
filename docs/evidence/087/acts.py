"""從真的 App 走一遍這張票的每個例子，截圖並印出看到的。資料全是假的，不聯網、不出聲。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/087/acts.py <App> <輸出目錄> <段>
段：walk（操作）、looks（四種大小、深淺色）、states（載入中、沒網路、空的）、motion（轉場途中）、
signed_out（沒登入的首頁）、keyboard（Tab 與 Esc）。別段都假裝登入了網易雲，推薦才有它的歌單可以開。
每段不到兩分鐘；到時間就把自己開的 App 停掉。
"""
import json, os, signal, subprocess, sys, time, urllib.parse, urllib.request

APP, OUT = map(os.path.abspath, sys.argv[1:3])
PART = sys.argv[3]
os.makedirs(OUT, exist_ok=True)
checks = []


def call(path, **q):
    url = f'http://127.0.0.1:47994/{path}?' + urllib.parse.urlencode(q)
    body = urllib.request.urlopen(url, timeout=20).read()
    if body.startswith((b'ERROR', b'unknown')):
        raise RuntimeError(f'{path} {q}: {body.decode()[:900]}')
    return body


state = lambda: json.loads(call('state'))
texts = lambda: json.loads(call('texts'))


def shot(name):
    open(f'{OUT}/{name}.png', 'wb').write(call('shot'))


def check(name, ok, seen=''):
    checks.append(bool(ok))
    print('ok  ' if ok else 'FAIL', name, seen, flush=True)


def until(test, what, limit=15):
    end = time.time() + limit
    while time.time() < end:
        try:
            if test():
                return
        except (OSError, RuntimeError, IndexError):
            pass
        time.sleep(.1)
    raise SystemExit(f'FAIL never: {what} {state()}')


def mine():
    ps = subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in ps.splitlines()
            if len(l.split(None, 1)) == 2 and l.split(None, 1)[1].startswith(APP + '/')]


def start(signed_in=True, **env):
    if signed_in:
        env['SIGNED_IN'] = 'netease'
    args = [a for k, v in env.items() for a in ('--env', f'{k}={v}')]
    subprocess.run(['open', '-g', '-n', *args, APP], check=True)
    until(lambda: call('state'), 'the lab answering', 30)


def stop():
    for pid in mine():
        os.kill(pid, signal.SIGTERM)
    end = time.time() + 8
    while mine() and time.time() < end:
        time.sleep(.1)
    for pid in mine():
        os.kill(pid, signal.SIGKILL)


def find(text, last=False):
    found = [t for t in texts() if t[0] == text]
    if not found:
        shot('missing')
        raise SystemExit(f'FAIL {text} is not there: {[t[0] for t in texts()][:20]}')
    return found[-1 if last else 0]


def has(text):
    return any(t[0] == text for t in texts())


def tap(t, **q):
    call('click', x=(t[1] + t[3]) / 2, y=(t[2] + t[4]) / 2, **q)


LONG = '下班回家路上聽的歌，名字故意取得很長，用來看三行放不放得下'


def home(w=1280, h=800, cards=18):
    call('size', w=w, h=h)
    until(lambda: state()['recommended'] == cards, 'the recommendations')
    time.sleep(1)


def walk():
    start()
    home()
    order = [t[0] for t in texts() if '首' in t[0] or t[0].startswith('頻道')][:4]
    check('one from each source in turn', len(order) == 4, order)
    shot('home')
    tap(find(LONG))
    until(lambda: has('305 首'), 'the count')
    time.sleep(1)
    shot('playlist')
    tap(find('播放全部'))
    until(lambda: state()['queued'] == 260 and state()['status'] == 'playing', 'every page queued')
    s = state()
    check('play all: 305 stated, 260 can be heard now, all queued', s['queued'] == 260, s['next'][:3])
    time.sleep(.5)
    check('the page says so', has('305 首，45 首現在聽不到'))
    check('play all became pause', has('暫停'))
    first = s['track']
    tap(find('網易雲的歌 1 一首標題有點長、用來看排版的歌'))
    until(lambda: state()['temporary'] is not None, 'a temporary song')
    s = state()
    check('one click plays only that song', s['queued'] == 260 and s['temporary'], s['temporary'])
    call('clear')
    tap(find('隨機播放'))
    until(lambda: state()['queued'] == 260, 'shuffled')
    s = state()
    check('shuffle: all of it, mixed', s['shuffled'] and any('1' in n for n in s['next']), s['next'])
    shot('playing')
    call('scroll', to=2000)
    time.sleep(.6)
    shot('scrolled')
    call('key', k='esc')
    until(lambda: not state()['page'], 'back home')
    check('Esc goes back', True)
    shot('home-playing')
    # 讀到一半離開、清空。
    call('delay', ms=700)
    call('clear')
    tap(find('推薦歌單'))
    time.sleep(1)
    shot('all')
    tap(find('兩千首的大歌單', last=True))
    time.sleep(2)
    tap(find('播放全部'))
    until(lambda: 0 < state()['queued'] < 1900, 'the first page of 2,000')
    part = state()['queued']
    call('key', k='esc')
    until(lambda: state()['queued'] > part, 'it reads on after leaving')
    check('leaving the page keeps reading', True, [part, state()['queued']])
    call('clear')
    time.sleep(2.5)
    s = state()
    check('cleared half way: nothing comes back', s['queued'] == 0 and s['status'] is None, s['status'])
    call('delay', ms=0)
    stop()
    start(KEEP=1, DOWN=1)
    home()
    check('offline after a restart: the row is still there', has('推薦歌單'))
    tap(find(LONG))
    until(lambda: has('305 首，45 首現在聽不到'), 'the saved playlist')
    check('offline: a saved playlist opens whole', True)


def keyboard():
    start()
    home()
    for _ in range(20):
        call('key', k='tab')
        if state()['card']:
            break
    check('Tab reaches a card', state()['card'])
    shot('ring')
    call('go', p='/playlist/netease/7000')
    until(lambda: has('305 首'), 'the playlist')
    time.sleep(1)
    seen = []
    for _ in range(16):
        call('key', k='tab')
        seen.append(state()['focus'])
        if seen[-1] == '返回':
            break
    check('Tab goes past the find button to the back button',
          seen[-1] == '返回' and seen.count('在歌單裡找') == 1, seen)
    call('go', p='/home')
    time.sleep(.5)
    call('go', p='/playlist/netease/7000')
    time.sleep(1)
    while state()['focus'] != '在歌單裡找':
        call('key', k='tab')
    call('key', k='enter')
    time.sleep(.5)
    shot('find-open')
    call('key', k='esc')
    check('Escape in the field stays on the page', state()['page'] and state()['focus'] == '在歌單裡找', state()['focus'])
    call('key', k='esc')
    until(lambda: not state()['page'], 'back home')
    check('Escape again goes back', True)


def signed_out():
    start()
    home()
    stop()
    # 存著網易雲的推薦，沒登入再開。
    start(signed_in=False, KEEP=1)
    home(cards=6)
    names = lambda: [t[0] for t in texts()]
    check('signed out: only YouTube, though more is saved',
          not has(LONG) and any(n.startswith('YouTube 假的歌單') for n in names()))
    shot('signed-out')
    call('size', w=390, h=844)
    time.sleep(1)
    shot('signed-out-phone')
    call('go', p='/recommended')
    time.sleep(.6)
    check('see all: the same', not has(LONG) and any(n.startswith('YouTube 假的歌單') for n in names()))
    call('go', p='/playlist/netease/7000')
    until(lambda: has('305 首'), 'a NetEase playlist')
    check('a NetEase playlist still opens', True)


def looks():
    start()
    for theme in ('dark', 'light'):
        call('theme', m=theme)
        for w, h in ((2560, 1440), (1280, 800), (720, 560), (390, 844)):
            name = f'{theme}-{w}'
            call('go', p='/home')
            home(w, h)
            if theme == 'dark':
                scale = state()['scale']
                # 螢幕放不下 1440 高時，視窗比較矮，放大得比較少。
                check(f'{w}x{h}: the interface is at {scale:.0%}', scale > 1 if w == 2560 else scale == 1)
            shot(f'home-{name}')
            call('go', p='/recommended')
            shot(f'all-{name}')
            call('go', p='/playlist/netease/7000')
            until(lambda: any(t[0].startswith('網易雲的歌 1 ') for t in texts()), 'songs')
            time.sleep(1)
            shot(f'playlist-{name}')
            call('scroll', to=620)
            time.sleep(.5)
            shot(f'scrolled-{name}')

        # 固定 120%：左邊的標頭、分欄與首頁那一排都照放大後的寬度排。
        call('size', w=2560, h=1440)
        call('interface', size='percent120')
        check(f'fixed at 120%, {theme}', abs(state()['scale'] - 1.2) < .001, state()['scale'])
        call('go', p='/home')
        time.sleep(1)
        shot(f'home-{theme}-120')
        call('go', p='/playlist/netease/7000')
        time.sleep(1.5)
        call('scroll', to=620)
        time.sleep(.5)
        shot(f'playlist-{theme}-120')
        call('size', w=1600, h=940)
        time.sleep(.5)
        shot(f'playlist-{theme}-120-small')
        call('interface', size='auto')


def states():
    start()
    home()
    call('delay', ms=4000)
    call('go', p='/playlist/netease/7008')
    time.sleep(1)
    shot('loading')
    call('delay', ms=0)
    call('go', p='/playlist/netease/7002')
    time.sleep(1.5)
    shot('empty')
    call('go', p='/playlist/netease/7004')
    until(lambda: has('40 首，全部要會員或購買才聽得到'), 'all for members')
    time.sleep(.6)
    shot('members-all')
    tap(find('播放全部'))
    time.sleep(.6)
    check('all for members: the play button is off', state()['queued'] == 0 and state()['status'] is None)
    call('go', p='/playlist/netease/7007')
    until(lambda: has('59 首，現在都聽不到，多半要會員'), 'none can be played')
    time.sleep(.6)
    shot('unavailable-all')
    tap(find('播放全部'))
    time.sleep(.6)
    check('none can be played: the play button is off', state()['queued'] == 0 and state()['status'] is None)
    call('down', v=1)
    call('go', p='/playlist/netease/7005')
    until(lambda: has('沒有網路'), 'offline without a saved one')
    time.sleep(.6)
    shot('offline')
    tap(find('重試'))
    time.sleep(1)
    check('retry while still offline says so again', has('沒有網路'))
    call('down', v=0)
    tap(find('重試'))
    until(lambda: any(t[0].startswith('98 首') for t in texts()), 'back online')
    check('retry when back online reads it', True)
    call('size', w=390, h=844)
    call('go', p='/playlist/netease/7000')
    until(lambda: any(t[0].startswith('網易雲的歌 1 ') for t in texts()), 'songs on a phone')
    call('scroll', to=1000)
    until(lambda: has('需會員'), 'members on a phone')
    time.sleep(.5)
    shot('members-phone')
    call('down', v=1)
    call('go', p='/playlist/netease/7006')
    until(lambda: has('沒有網路'), 'offline on a phone')
    time.sleep(.6)
    shot('offline-phone')


def motion():
    start()
    home()
    before = find(LONG)
    call('slow', v=8)
    tap(before, now=1)
    time.sleep(1.3)
    shot('opening')
    time.sleep(4)
    call('slow', v=1)
    time.sleep(.5)
    call('slow', v=8)
    back = [t for t in texts()]
    call('click', x=297, y=33, now=1)
    time.sleep(1.3)
    shot('closing')
    time.sleep(4)
    call('slow', v=1)
    time.sleep(.5)
    after = find(LONG)
    check('home is where it was', before[1:] == after[1:], [before[1:3], after[1:3]])


signal.signal(signal.SIGALRM, lambda *_: (_ for _ in ()).throw(SystemExit('FAIL out of time')))
signal.alarm(170)
stop()
try:
    {'walk': walk, 'looks': looks, 'states': states, 'motion': motion,
     'signed_out': signed_out, 'keyboard': keyboard}[PART]()
finally:
    stop()
sys.exit(0 if all(checks) else 1)
