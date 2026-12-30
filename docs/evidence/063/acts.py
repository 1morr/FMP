"""每個驗收例子從真的 App 走一遍，截圖並印出看到的。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/063/acts.py <home_lab 的 App> <輸出目錄> <old.sqlite> <段>
段：three、merged、play、ring、upgrade、shelf、looks。每段不到一分鐘。
"""
import base64, gzip, json, os, signal, subprocess, sys, time, urllib.parse, urllib.request

APP, OUT, OLD = map(os.path.abspath, sys.argv[1:4])
PART = sys.argv[4]
os.makedirs(OUT, exist_ok=True)
checks = []


def call(path, **q):
    url = f'http://127.0.0.1:47994/{path}?' + urllib.parse.urlencode(q)
    body = urllib.request.urlopen(url, timeout=20).read()
    if body.startswith((b'ERROR', b'unknown')):
        raise RuntimeError(f'{path} {q}: {body.decode()[:900]}')
    return body


def state():
    return json.loads(call('state'))


def rows():
    return json.loads(call('rows'))


def texts():
    return json.loads(call('texts'))


def shot(name):
    open(f'{OUT}/{name}.png', 'wb').write(call('shot'))


def check(name, ok, seen=''):
    checks.append(ok)
    print('ok  ' if ok else 'FAIL', name, seen, flush=True)


def until(test, what, limit=12):
    end = time.time() + limit
    while time.time() < end:
        try:
            if test():
                return True
        except (OSError, RuntimeError, IndexError):
            pass
        time.sleep(.1)
    raise SystemExit(f'FAIL never: {what} {state()}')


def mine():
    ps = subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in ps.splitlines() if l.strip().split(None, 1)[1].startswith(APP + '/')]


def start(**env):
    args = [a for k, v in env.items() for a in ('--env', f'{k}={v}')]
    subprocess.run(['open', '-g', '-n', *args, APP], check=True)
    end = time.time() + 25
    while time.time() < end:
        try:
            call('state')
            return
        except OSError:
            time.sleep(.2)
    raise SystemExit('FAIL the lab did not answer')


def stop():
    for pid in mine():
        os.kill(pid, signal.SIGTERM)
    end = time.time() + 8
    while mine() and time.time() < end:
        time.sleep(.1)


def song(n, last=False):
    """畫面上第 n 首假歌的那一列：清單裡的，不是播放列或面板。"""
    found = [t for t in texts() if t[0].startswith(f'假的歌 {n} ')]
    return found[-1 if last else 0]


def tap(t):
    call('click', x=(t[1] + t[3]) / 2, y=(t[2] + t[4]) / 2)


def play(n, last=False):
    before = len(rows())
    tap(song(n, last))
    until(lambda: state()['status'] == 'playing' and len(rows()) > before, f'song {n} playing')


def bv(n):
    return 'BV1fake' + str(n).zfill(5)


def has(text):
    return any(t[0] == text for t in texts())


def part_play():
    start()
    call('size', w=1280, h=800)
    until(lambda: has('近期熱門') or any('假的歌 20 ' in t[0] for t in texts()), 'the chart')
    time.sleep(.8)
    check('nothing heard yet: no section', not has('最近播放'))
    shot('home-first-time')
    call('queue', n=2)
    until(lambda: state()['status'] == 'playing', 'the queue playing')
    call('pause')
    for n in (25, 26, 27):
        play(n)
    time.sleep(.8)
    s = state()
    check('three songs, the latest first', s['recent'][:3] == [bv(27), bv(26), bv(25)], s['recent'])
    top = min(t[2] for t in texts() if t[0] == '最近播放')
    order = [t[0].split()[1] for t in sorted(
        (t for t in texts() if t[0].startswith('假的歌') and top < t[2] < top + 190 and 264 < t[1] < 960), key=lambda t: (round(t[1] / 50), t[2]))]
    check('and that is what the page shows', order[:3] == ['27', '26', '25'], order)
    shot('home-three-heard')
    play(24, last=False)
    call('end')
    time.sleep(2.5)
    print('     after the end:', {k: state()[k] for k in ('track', 'temporary', 'current')})
    call('pause')
    play(24)
    s = state()
    check('the same song twice: once, in front', s['recent'].count(bv(24)) == 1 and s['recent'][0] == bv(24), s['recent'])
    check('but two plays in the database', rows().count(bv(24)) == 2, rows())
    before = state()
    # 最近播放裡的一首。
    play(26)
    after = state()
    check('playing from the recent ones leaves the queue alone',
          after['temporary'] == bv(26) and (after['queue'], after['current']) == (before['queue'], before['current']),
          [after['temporary'], after['queue'], after['current']])
    heard = after['recent']
    stop()
    start(KEEP=1)
    until(lambda: has('最近播放'), 'the section after a restart')
    check('still there after a restart', state()['recent'] == heard, state()['recent'])
    check('opening the app plays nothing and records nothing', state()['status'] == 'paused')
    shot('home-restarted')
    # 單曲循環每圈一筆：先聽完一首臨時播放的，回到佇列，再讓它自己轉一圈。
    call('repeat'), call('repeat')
    # 先等榜出現；點不在佇列也不在最近播放裡的，找到的一定是榜上那一列。
    call('size', w=1280, h=800)
    until(lambda: song(22), 'the chart after a restart')
    time.sleep(.5)
    play(22)
    call('end')
    until(lambda: state()['temporary'] is None and state()['status'] == 'playing', 'back to the queue')
    n, front = len(rows()), state()['recent']
    call('end')
    until(lambda: len(rows()) > n, 'another round')
    s = state()
    check('repeating one song is a play every round, once on the page',
          rows()[-2:] == [bv(20)] * 2 and s['recent'] == front and s['repeat'] == 'one', rows()[-3:])
    call('pause')


def part_upgrade():
    old = base64.b64encode(gzip.compress(open(OLD, 'rb').read(), 9)).decode()
    start(OLD_DB=old)
    time.sleep(1)
    call('size', w=1280, h=800)
    time.sleep(1)
    s = state()
    check('queue, position, temporary play', len(s['queue']) == 40 and s['current'] == 7 and s['repeat'] == 'all'
          and s['temporary'] == 'BV1fake1101' and s['position'] == 83 and s['status'] == 'paused',
          [len(s['queue']), s['current'], s['repeat'], s['temporary'], s['position'], s['status']])
    check('settings', s['theme'] == 'dark', s['theme'])
    check('search history', s['searches'] == 12, s['searches'])
    check('no notice, no recent songs', s['notice'] is None and not has('最近播放') and s['recent'] == [])
    shot('upgraded')
    stop()
    start(KEEP=1)
    check('and once more after a restart', (len(state()['queue']), state()['searches']) == (40, 12))


def covers():
    return sorted((t for t in texts() if t[0].startswith('假的歌') and 100 < t[2] < 420), key=lambda t: t[1])


def part_shelf():
    start(SHELF=1)
    call('size', w=1280, h=800)
    call('theme', m='dark')
    until(lambda: len(covers()) > 5, 'the shelf')
    time.sleep(1)
    first = covers()[0]
    title = next(t for t in texts() if t[0].startswith('試驗頁'))
    y = (title[2] + title[4]) / 2
    print('     first cover', first[:2], 'side glass', state()['glassSide'])
    shot('shelf-start')
    arrow = 1248 - 14
    call('click', x=arrow, y=y)
    time.sleep(1.2)
    turned = covers()
    check('the arrow turns one row, covers pass under the side bar',
          turned[0][0] == first[0] and turned[0][1] < 248 and state()['glassSide'], turned[0][:2])
    shot('shelf-turned')
    for _ in range(6):
        call('click', x=arrow, y=y)
        time.sleep(.7)
    shot('shelf-end')
    at = covers()
    call('click', x=arrow, y=y)
    time.sleep(.7)
    check('at the end the arrow does nothing', covers() == at, at[-1][:2])
    call('drag', x=700, y=first[2] - 80, dx=260)
    time.sleep(1)
    dragged = covers()
    # 開頭一小段用來分辨是不是在拖，不跟著動。
    check('dragging moves it', 200 < dragged[0][1] - at[0][1] <= 260, dragged[0][1] - at[0][1])
    call('swipe', x=700, y=first[2] - 80, dx=200)
    time.sleep(1)
    check('a trackpad swipe moves it', covers()[0][1] > dragged[0][1] + 100, covers()[0][1] - dragged[0][1])
    call('scroll', to=900)
    time.sleep(.5)
    check('scrolled away: the side bar is solid again', not state()['glassSide'])
    shot('shelf-gone')
    call('scroll', to=0)
    time.sleep(.5)
    check('and glass again when it is back', state()['glassSide'])


def part_ring():
    """只用鍵盤走進最近播放：第一欄與最右欄的外框。接著 play 的資料跑。"""
    start(KEEP=1)
    call('size', w=1280, h=800)
    until(lambda: song(22), 'the chart')
    recent = min(t[2] for t in texts() if t[0] == '最近播放')
    chart = next(t[2] for t in texts() if t[0].startswith('音樂區'))
    ring = lambda: json.loads(call('ring'))
    for _ in range(12):
        call('key', k='tab')
        at = ring()
        if at and recent < at[0][1] < chart:
            break
    first = at[0]
    shot('ring-first')
    for _ in range(8):
        if ring()[0][0] > first[0] + 100:
            break
        call('key', k='down')
    last = ring()[0]
    shot('ring-last')
    check('the ring walks from the first column to the last', recent < last[1] < chart and last[0] > first[0] + 100, [first, last])


def part_merged():
    """併完 main：兩個榜，和多選。"""
    start()
    call('size', w=1600, h=1400)
    net = lambda n: next(t for t in texts() if t[0].startswith(f'網易雲的歌 {n} '))
    until(lambda: song(22) and net(101), 'both charts')
    time.sleep(1)
    check('two charts, nothing heard yet', not has('最近播放'))

    # 假的網易雲榜上的歌都沒有播放網址：沒出聲就失敗，不算聽過。
    tap(net(101))
    until(lambda: state()['status'] == 'failed', 'a chart song without a url failing')
    time.sleep(.5)
    check('a song that fails before it sounds is not heard', state()['recent'] == [] and rows() == [] and not has('最近播放'))

    def heard(start, id_end):
        start()
        until(lambda: state()['status'] == 'playing' and state()['recent'][:1] and state()['recent'][0].endswith(id_end), f'playing {id_end}')

    heard(lambda: call('netease', i=1), '900000001')
    time.sleep(1)
    heard(lambda: tap(song(22)), '00022')
    time.sleep(1)
    heard(lambda: call('netease', i=2), '900000002')
    time.sleep(1)
    call('pause')
    check('songs of both sources, the latest first', [r[-3:] for r in state()['recent']] == ['002', '022', '001'], state()['recent'])

    # 同一首在最近播放與榜上都選，再加兩個榜各一首。
    every = lambda text: [t for t in texts() if t[0].startswith(text)]
    call('meta', down=1)
    rows22 = [t for t in every('假的歌 22 ')]
    for t in (rows22[0], rows22[1], song(24), net(106)):
        tap(t)
        time.sleep(.2)
    call('meta', down=0)
    time.sleep(.8)
    bar = [t[0] for t in texts() if t[0].startswith('已選擇')]
    check('selecting across the sections brings up the bar', bar == ['已選擇 4 首'], bar)
    shot('merged-selected')
    before = state()['queue']
    call('click', x=(song(24)[1] + song(24)[3]) / 2, y=(song(24)[2] + song(24)[4]) / 2, right=1)
    time.sleep(.7)
    shot('merged-menu')
    tap([t for t in texts() if t[0] == '加入佇列'][-1])
    time.sleep(1)
    added = state()['queue'][len(before):]
    check('the menu adds them in the order on screen, the song in both places once',
          [a[-3:] for a in added] == ['022', '024', '106'], added)
    for w, h in ((2560, 1440), (1280, 800), (390, 844)):
        call('size', w=w, h=h)
        for mode in ('dark', 'light'):
            call('theme', m=mode)
            time.sleep(.6)
            shot(f'merged-{w}-{mode}')


def part_three():
    """再併一次 main：三個榜加最近播放。YouTube 的歌播過會進最近播放，重開還在。"""
    start()
    call('size', w=1600, h=1400)
    tube = lambda n: next(t for t in texts() if t[0].startswith(f'YouTube 假的歌 {n} '))
    net = lambda n: next(t for t in texts() if t[0].startswith(f'網易雲的歌 {n} '))
    until(lambda: song(22) and net(101) and tube(41), 'three charts')
    time.sleep(1)
    titles = [t[0] for t in sorted((t for t in texts() if t[0] in ('音樂區排行榜', '熱歌榜', '音樂影片排行榜')), key=lambda t: t[2])]
    check('three charts, nothing heard yet', len(titles) == 3 and not has('最近播放'), titles)

    def heard(start, id_end):
        start()
        until(lambda: state()['status'] == 'playing' and state()['recent'][:1] and state()['recent'][0].endswith(id_end), f'playing {id_end}')
        time.sleep(1)

    call('scroll', to=300)
    heard(lambda: tap(tube(41)), 'fake0000041')
    heard(lambda: call('netease', i=1), '900000001')
    call('scroll', to=0)
    heard(lambda: tap(song(22)), '00022')
    call('pause')
    recent = state()['recent']
    check('one song of each source, the latest first', [r[-3:] for r in recent] == ['022', '001', '041'], recent)
    shot('three-charts')
    stop()
    start(KEEP=1)
    call('size', w=1600, h=1400)
    until(lambda: has('最近播放') and tube(41), 'the section after a restart')
    check('still there after a restart', state()['recent'] == recent, state()['recent'])
    first = min((t for t in texts() if t[0].startswith('YouTube 假的歌 41 ')), key=lambda t: t[2])
    heard(lambda: tap(first), 'fake0000041')
    check('and the YouTube song plays from there', state()['temporary'] == 'fake0000041', state()['recent'])
    call('pause')
    shot('three-restarted')


def part_looks():
    start(KEEP=1)
    until(lambda: has('最近播放'), 'the section')
    call('size', w=2560, h=1440)
    time.sleep(.5)
    for n in range(28, 33):
        play(n, last=True)
    call('pause')
    for w, h in ((2560, 1440), (1280, 800), (720, 560), (390, 844)):
        call('size', w=w, h=h)
        for mode in ('dark', 'light'):
            call('theme', m=mode)
            call('go', p='/home')
            call('hover', x=2, y=2)
            time.sleep(.6)
            shot(f'home-{w}-{mode}')
            call('go', p='/library')
            time.sleep(.6)
            shot(f'library-{w}-{mode}')


signal.signal(signal.SIGALRM, lambda *_: sys.exit('timed out'))
# 外層的上限到了也要關掉自己開的 App。
signal.signal(signal.SIGTERM, lambda *_: sys.exit('stopped'))
signal.alarm(100)
# 別人開著的 FMP Dev 不影響：資料、連接埠與視窗都是自己的，關也只關自己這一份。
if mine():
    sys.exit('this lab is already open')
try:
    globals()['part_' + PART]()
finally:
    stop()
print(f'{PART}: {sum(checks)}/{len(checks)}')
sys.exit(0 if all(checks) else 1)
