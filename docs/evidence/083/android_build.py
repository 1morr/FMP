#!/usr/bin/env python3
"""票 083：不帶 Rust 除錯資訊建 Android debug 版，量大小、時間與磁碟。

    python3 -I docs/evidence/083/android_build.py <結果.json> [flutter build apk 的其他參數...]

在 worktree 的根目錄跑。環境變數只給這一個命令。每 10 秒看一次磁碟，可用低於
8 GB 就停掉建置並刪掉這次的 app/build/fjs、app/build/app。cargo 是 Gradle daemon
開的，不在這個命令的行程群組裡，所以另外停掉命令列含這個 worktree 路徑的 cargo、
rustc；daemon 可能是別人的，不碰。
"""
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time

APP = "/Users/" + os.environ["USER"] + "/orca/workspaces/FMP/t083-split-device-lock/app"
FLOOR = 8 * 1024**3
LIMIT = 40 * 60
SETTINGS = {"CARGO_PROFILE_DEV_DEBUG": "0", "CARGO_INCREMENTAL": "0"}


def free():
    return shutil.disk_usage(APP).free


def rust_processes():
    out = subprocess.run(["ps", "-Axo", "pid=,command="], capture_output=True, text=True).stdout
    return [int(line.split()[0]) for line in out.splitlines()
            if APP + "/build/fjs" in line and re.search(r"cargo|rustc|clang", line)]


def stop(child):
    os.killpg(child.pid, signal.SIGTERM)
    for pid in rust_processes():
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    child.wait(timeout=60)
    for path in (APP + "/build/fjs", APP + "/build/app"):
        shutil.rmtree(path, ignore_errors=True)


def size(path):
    out = subprocess.run(["du", "-sk", path], capture_output=True, text=True).stdout
    return round(int(out.split()[0]) / 1024) if out else 0


assert os.path.realpath("app") == os.path.realpath(APP), "run in the ticket's worktree"
began, before = time.time(), free()
lowest, seen, stopped = before, set(), None
with open(APP + "/build/android-build.log", "w") as log:
    child = subprocess.Popen(["flutter", "build", "apk", "--debug", *sys.argv[2:]], cwd=APP, stdout=log,
                             stderr=subprocess.STDOUT, env={**os.environ, **SETTINGS}, start_new_session=True)
    tick = 0
    while child.poll() is None:
        time.sleep(1)
        tick += 1
        # cargo 真的收到的環境變數：從它的行程讀。
        for pid in rust_processes():
            env = subprocess.run(["ps", "eww", "-p", str(pid)], capture_output=True, text=True).stdout
            seen.update(re.findall(r"CARGO_(?:PROFILE_DEV_DEBUG|INCREMENTAL)=\S+", env))
        if tick % 10:
            continue
        now = free()
        lowest = min(lowest, now)
        if now < FLOOR or time.time() - began > LIMIT:
            stopped = "disk below 8 GB" if now < FLOOR else "over 40 minutes"
            stop(child)
            break
build = APP + "/build"
result = {"exit": child.returncode, "stopped": stopped, "seconds": round(time.time() - began),
          "environment_seen_by_cargo": sorted(seen),
          "free_gb": {k: round(v / 1024**3, 1) for k, v in
                      {"before": before, "lowest": lowest, "after": free()}.items()},
          "build_mb": {d: size(f"{build}/{d}") for d in sorted(os.listdir(build)) if os.path.isdir(f"{build}/{d}")},
          "total_mb": size(build)}
with open(sys.argv[1], "w") as f:
    json.dump(result, f, ensure_ascii=False, indent=1)
print(json.dumps(result, indent=1))
