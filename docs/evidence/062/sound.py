"""音量的實跑：開 sound_lab.dart 建出來的 App，一邊錄它送出的聲音，一邊換音量、換歌、弄壞播放器，再重開。

在 app/ 裡：dart run tool/device_lock.dart -- python3 -B ../docs/evidence/062/sound.py <FMP Dev.app> <record 執行檔>
"""
import math, os, signal, subprocess, sys, tempfile, time, urllib.request

APP, RECORD = map(os.path.abspath, sys.argv[1:3])


def call(path):
    body = urllib.request.urlopen(f'http://127.0.0.1:47993/{path}', timeout=15).read().decode().strip()
    if body.startswith(('ERROR', 'unknown')):
        raise RuntimeError(f'{path}: {body}')
    return body


def mine():
    ps = subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in ps.splitlines() if l.strip().split(None, 1)[1].startswith(APP + '/')]


def close():
    for pid in mine():
        os.kill(pid, signal.SIGTERM)
    for _ in range(50):
        if not mine():
            return
        time.sleep(.1)


def launch(keep):
    subprocess.run(['open', '-g', '-n', '--env', f'KEEP={int(keep)}', APP], check=True)
    for _ in range(60):
        try:
            pid = int(call('info'))
            call('state')
            return pid
        except (OSError, RuntimeError, ValueError):
            time.sleep(.3)
    log = os.path.expanduser('~/Library/Containers/com.personal.fmp.dev/Data/Library/Caches/'
                             'com.personal.fmp.dev/fmp-062-sound/logs/fmp.log')
    print(f'no answer; running: {bool(mine())}')
    print(''.join(open(log).readlines()[-12:]))
    raise SystemExit('the lab did not answer')


def system_volume():
    return subprocess.run(['osascript', '-e', 'get volume settings'], capture_output=True, text=True).stdout.strip()


def wait(title):
    for _ in range(100):
        s = call('state')
        if s.startswith(f'{title} playing'):
            return
        time.sleep(.1)
    raise RuntimeError(f'{title} never played: {s}')


marks = []


def step(name, expect, act, settle=2.0):
    """做一件事；從做完起的 settle 秒算這一步的音量。expect 是相對原音的 dB，None 是無聲。"""
    begin = time.time()
    act()
    done = time.time()
    time.sleep(settle)
    marks.append((name, expect, begin, done, time.time(), call('state')))


def level(v):
    return 20 * math.log10(v ** 3)


def report(log):
    lines = open(log).read().split('\n')
    t0 = float(lines[0].split()[1])
    db = [(t0 + i * .05, -math.inf if v == '-inf' else float(v)) for i, v in enumerate(l for l in lines[1:] if l)]
    ok = True
    for name, expect, begin, done, end, state in marks:
        # 錄音自己有零點幾秒的延遲：負載高時接近一秒，讓過去。
        tail = sorted(v for t, v in db if done + 1.2 <= t < end)
        got = tail[len(tail) // 2] if tail else math.nan
        # 途中有沒有突然變大聲：從開始做到做完，最大的那一格。
        loudest = max((v for t, v in db if begin <= t < end), default=-math.inf)
        target = -math.inf if expect is None else -63 + expect
        good = got == target if expect is None else abs(got - target) < 1
        ok &= good
        print(f'{"ok  " if good else "FAIL"} {name:<28} {got:7.1f} dB (want {target:.1f}), loudest {loudest:.1f}   {state}')
    return ok


signal.signal(signal.SIGALRM, lambda *_: sys.exit('timed out'))
signal.alarm(150)
for _ in range(20):
    if not subprocess.run(['pgrep', '-x', 'FMP Dev'], capture_output=True).stdout:
        break
    time.sleep(1)
else:
    sys.exit('another FMP Dev is open')
before = system_volume()
ok = True
try:
    for keep in (False, True):
        pid = launch(keep)
        log = tempfile.NamedTemporaryFile('w', suffix='.txt', delete=False)
        rec = subprocess.Popen([RECORD, 'sound', str(pid), '60'], stdout=log)
        time.sleep(1.5)
        marks.clear()
        if not keep:
            step('play, volume 100%', 0, lambda: (call('play'), wait('a')))
            step('drag to 50%', level(.5), lambda: call('level?v=0.5'))
            step('mute', None, lambda: call('mute'))
            step('unmute', level(.5), lambda: call('mute'))
            step('into the preloaded next', level(.5), lambda: (time.sleep(2), call('end'), wait('b')))
            step('next: broken, new player', level(.5), lambda: (call('next'), wait('c')))
            step('next by hand', level(.5), lambda: (call('next'), wait('d')))
        else:
            step('reopened, play', level(.5), lambda: (call('resume'), wait('d')))
            step('mute before closing', None, lambda: call('mute'))
        rec.terminate()
        rec.wait()
        ok &= report(log.name)
        os.unlink(log.name)
        close()
    for i in range(5):
        begin = time.time()
        launch(True)
        state = call('state')
        print(f'reopened while muted, {i + 1}: {state} ({time.time() - begin:.1f} s)')
        ok &= 'muted' in state
        close()
finally:
    close()
after = system_volume()
print('system volume before:', before)
print('system volume after: ', after)
sys.exit(0 if ok and before == after else 1)
