#!/usr/bin/env python3
"""票 083：真的跑一次完整閘門（--skip-windows），記下每一步與每把鎖的時間。

    python3 ~/.claude/skills/steer/scripts/heavy.py run "FMP 083：完整閘門" --wait 600 -- \\
        python3 -I docs/evidence/083/gate_run.py <原始輸出> <摘要>

在 worktree 根目錄跑。閘門本身不改，這裡只在旁邊：
- 輪到那台之前開好模擬器（這個 worktree 拿那台的鎖）：iPhone 18 Pro 在清單上最前面，開著
  閘門就挑它，不會挑到別的項目的；Android 沒有視窗。只關自己開的。
- 磁碟可用低於 12 GB 或超過 3 小時就停掉整個行程群組與這個 worktree 的 cargo。
- 一步 integration_test 或原生測試超過 15 分鐘就只停那一步，閘門接著跑下一步：macOS 的
  視窗整個被蓋住時測試會一直等。
"""
import datetime
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time

ROOT = os.getcwd()
APP = ROOT + "/app"
FLOOR, TOTAL, STEP = 12 * 1024**3, 3 * 3600, 15 * 60
IPHONE = "iPhone 18 Pro"
raw, summary = sys.argv[1:]
started = time.time()
steps, notes, locks, booted = [], [], {}, {}


def note(text):
    notes.append(f"{datetime.datetime.now():%H:%M:%S} {text}")
    print(notes[-1], flush=True)


def table():
    out = subprocess.run(["ps", "-Axo", "pid=,ppid=,command="], capture_output=True, text=True, errors="replace").stdout
    return [(int(a), int(b), c) for a, b, c in (line.split(None, 2) for line in out.splitlines() if len(line.split(None, 2)) == 3)]


def descendants(pid):
    rows, found, queue = table(), [], [pid]
    while queue:
        parent = queue.pop()
        for p, pp, _ in rows:
            if pp == parent:
                found.append(p)
                queue.append(p)
    return found


def kill(pids, sig=signal.SIGTERM):
    for pid in pids:
        try:
            os.kill(pid, sig)
        except ProcessLookupError:
            pass


def stop_all(why):
    note(f"stopped: {why}")
    os.killpg(gate.pid, signal.SIGTERM)
    kill([p for p, _, c in table() if APP + "/build/fjs" in c and re.search("cargo|rustc|clang", c)])


def locked(device, script, limit):
    return subprocess.run(["dart", "run", "tool/device_lock.dart", f"--{device}", "--", "bash", "-c", script],
                          cwd=APP, capture_output=True, text=True, timeout=limit)


def boot_ios():
    out = subprocess.run(["xcrun", "simctl", "list", "devices"], capture_output=True, text=True).stdout
    udid, state = re.search(rf"^\s+{IPHONE} \(([0-9A-F-]+)\) \((\w+)\)", out, re.M).groups()
    if state == "Booted":
        return note(f"{IPHONE} was already open")
    result = locked("ios", f"xcrun simctl bootstatus {udid} -b >/dev/null", 1800)
    note(f"booted {IPHONE}: exit {result.returncode}")
    booted["ios"] = f"xcrun simctl shutdown {udid}"


def boot_android():
    if re.search(r"^emulator-\d+\s+device", subprocess.run(["adb", "devices"], capture_output=True, text=True).stdout, re.M):
        return note("an Android emulator was already open")
    result = locked("android", """
nohup perl -MPOSIX -e 'setsid; exec @ARGV' emulator -avd Medium_Phone_API_37.0 -no-window -no-boot-anim -no-snapshot-save >build/emulator.log 2>&1 &
for _ in $(seq 240); do
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\\r')" = 1 ] && exit 0
  sleep 1
done
exit 1""", 1800)
    note(f"booted the Android emulator: exit {result.returncode}")
    booted["android"] = "adb emu kill"


gate = subprocess.Popen(["dart", "run", "tool/check.dart", "--skip-windows"], cwd=APP, stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT, text=True, errors="replace", start_new_session=True)
for number in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(number, lambda n, _: stop_all(f"signal {n}"))


def watch():
    stopped_step = None
    while gate.poll() is None:
        time.sleep(10)
        if shutil.disk_usage(ROOT).free < FLOOR:
            return stop_all("less than 12 GB free")
        if time.time() - started > TOTAL:
            return stop_all("over 3 hours")
        if steps and re.match("integration_test|native tests", steps[-1][0]) and steps[-1] is not stopped_step \
                and time.time() - steps[-1][1] > STEP:
            stopped_step = steps[-1]
            note(f"step over 15 min, stopped only it: {steps[-1][0]}")
            mine = set(descendants(gate.pid))
            dart = [p for p, _, c in table() if p in mine and re.search(r"flutter_tools.* test |xcodebuild", c)]
            kill([q for p in dart for q in descendants(p)] + dart)


threading.Thread(target=watch, daemon=True).start()
results = []
with open(raw, "w") as log:
    for line in gate.stdout:
        now = time.time()
        log.write(f"{datetime.datetime.now():%H:%M:%S} {line}")
        log.flush()
        line = line.rstrip("\n")
        if m := re.match(r"==> (.*)", line):
            if steps:
                steps[-1].append(now)
                if m2 := re.match(r"unlock (.*)", steps[-1][0]):
                    for lock in [k for k, v in locks.items() if len(v[-1]) == 1]:
                        locks[lock][-1].append(now)
            steps.append([m[1], now])
            print(f"{datetime.datetime.now():%H:%M:%S} {m[1]}", flush=True)
            if m[1] == "native tests macos":
                threading.Thread(target=boot_ios).start()
            if m[1] == "lock ios":
                threading.Thread(target=boot_android).start()
        elif m := re.search(r"(Waiting for|Holding) the shared-device lock .*/fmp-([a-z]+)\.lock(.*)", line):
            if m[1] == "Holding":
                locks.setdefault(m[2], []).append([now])
            else:
                note(f"waited for {m[2]}{m[3]}")
        elif re.match(r"(ok  |FAIL|SKIP) ", line):
            results.append(line)
code = gate.wait()
if steps and len(steps[-1]) == 2:
    steps[-1].append(time.time())
for device, command in booted.items():
    note(f"closed my {device} simulator: exit {locked(device, command, 1800).returncode}")


def span(seconds):
    return f"{int(seconds) // 60}:{int(seconds) % 60:02d}"


private = [(ROOT, "<repo>"), (os.path.expanduser("~"), "<家目錄>")]
text = [f"exit {code}, {span(time.time() - started)} in total, free disk now {shutil.disk_usage(ROOT).free // 1024**3} GB", ""]
seconds = {s[0]: s[2] - s[1] for s in steps if len(s) == 3}
for result in results:
    name = re.sub(r" \(--skip-windows.*", "", result[5:])
    text.append(f"{result[:60] if result.startswith('SKIP') else result:<78} {span(seconds.get(name, 0))}")
text += ["", "locks (taken, released, held):"]
for device, spans in locks.items():
    for s in spans:
        end = s[1] if len(s) == 2 else time.time()
        text.append(f"  {device:8} {datetime.datetime.fromtimestamp(s[0]):%H:%M:%S} {datetime.datetime.fromtimestamp(end):%H:%M:%S} {span(end - s[0])}")
text += ["", "notes:", *("  " + n for n in notes)]
out = "\n".join(text) + "\n"
for a, b in private:
    out = out.replace(a, b)
open(summary, "w").write(out)
print(out)
sys.exit(code if code >= 0 else 1)
