#!/usr/bin/env python3
"""票 083：怕搶 CPU 的 integration_test，單獨跑與別台同時跑，各跑幾次。

    python3 -I docs/evidence/083/timing.py <macos|android> <solo|together> <次數> <結果.jsonl> [測試檔名...]

在要測的 worktree 的根目錄跑。每個檔各拿一次鎖、跑完就放，中間別的票插得進來。
solo 三把都拿（Mac 上沒有別的測試在跑），together 只拿這一台的。每次記一行：
開始與結束時間、結果、秒數、開始與結束的系統負載、期間記憶體可用比例的最低值。
一次超過 15 分鐘（不含等鎖），或磁碟可用低於 8 GB，就停掉整個行程群組。Android
帶和 android_build.py 一樣的環境變數，不然 cargo 會重編一份帶除錯資訊的。
"""
import datetime
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

LIMIT = 15 * 60
FLOOR = 8 * 1024**3
WAIT_LIMIT = 4 * 3600
FILES = ["preload_test", "stream_duration_test", "playback_acceptance_test"]


def free_memory():
    out = subprocess.run(["memory_pressure", "-Q"], capture_output=True, text=True).stdout
    return int(re.search(r"(\d+)%", out)[1])


def low_disk():
    return shutil.disk_usage(".").free < FLOOR


def now():
    return datetime.datetime.now().isoformat(timespec="seconds")


def run(platform, mode, name, app):
    test = ["flutter", "test", "--no-pub", f"integration_test/{name}.dart", "-d",
            "macos" if platform == "macos" else android(),
            *([] if platform == "macos" else ["--no-uninstall"]),
            "--dart-define=FMP_SCRATCH_DATA=fmp-integration-test"]
    lock = ["dart", "run", "tool/device_lock.dart", *([f"--{platform}"] if mode == "together" else []), "--"]
    with tempfile.TemporaryFile("w+") as log:
        child = subprocess.Popen([*lock, *test], cwd=app, stdout=log, stderr=subprocess.STDOUT,
                                 start_new_session=True, env={**os.environ, **(
                                     {} if platform == "macos" else
                                     {"CARGO_PROFILE_DEV_DEBUG": "0", "CARGO_INCREMENTAL": "0"})})
        asked = time.time()
        began = None
        lowest = 100
        killed = False
        while child.poll() is None:
            time.sleep(1)
            log.seek(0)
            text = log.read()
            # 拿到鎖之後 flutter 才開始印東西。
            if began is None and re.search(r"^\d\d:\d\d \+0|Building|Resolving", text, re.M):
                began = (time.time(), now(), os.getloadavg()[0])
            lowest = min(lowest, free_memory())
            limit = LIMIT if began else WAIT_LIMIT
            if time.time() - (began[0] if began else asked) > limit or (began and low_disk()):
                os.killpg(child.pid, signal.SIGTERM)
                time.sleep(5)
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                killed = "disk" if low_disk() else "time"
                break
        child.wait()
        log.seek(0)
        text = log.read()
    began = began or (asked, "?", None)
    failed = re.findall(r"^\d\d:\d\d .*-\d+: (.*) \[E\]", text, re.M)
    return {"platform": platform, "mode": mode, "file": name, "began": began[1], "ended": now(),
            "seconds": round(time.time() - began[0]), "ok": child.returncode == 0 and not killed,
            "killed": killed, "failed": failed, "load": [began[2], os.getloadavg()[0]],
            "lowest_free_memory": lowest}, text


def android():
    out = subprocess.run(["adb", "devices"], capture_output=True, text=True).stdout
    return re.search(r"^(emulator-\d+)\s+device", out, re.M)[1]


def main():
    platform, mode, times, out, *files = sys.argv[1:]
    app = os.path.join(os.getcwd(), "app")
    for _ in range(int(times)):
        for name in files or FILES:
            while free_memory() < 25 or low_disk():
                time.sleep(10)
            result, text = run(platform, mode, name, app)
            with open(out, "a") as f:
                f.write(json.dumps(result, ensure_ascii=False) + "\n")
            print(json.dumps(result, ensure_ascii=False), flush=True)
            if not result["ok"]:
                print(text[-3000:], flush=True)


main()
