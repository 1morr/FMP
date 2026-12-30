#!/usr/bin/env python3
"""開一份 scale_*_app.dart 建的 App，收它交出來的檔。最多等 LIMIT 秒，到時間就關掉它。

    scale_run.py <FMP Dev.app> <輸出目錄> [NAME=value ...]

外面要先拿共用裝置鎖（`dart run tool/device_lock.dart -- ...`）。
"""
import http.server
import os
import pathlib
import subprocess
import sys
import threading

LIMIT = 170

# 這個 pid 在畫面上的視窗（同 tool/real_run.dart）。
FIND_WINDOW = """
ObjC.import('CoreGraphics');
function run(argv) {
  const list = ObjC.castRefToObject($.CGWindowListCopyWindowInfo(
      $.kCGWindowListOptionOnScreenOnly, 0));
  for (let i = 0; i < list.count; i++) {
    const w = list.objectAtIndex(i);
    if (ObjC.unwrap(w.objectForKey('kCGWindowOwnerPID')) === parseInt(argv[0]) &&
        ObjC.unwrap(w.objectForKey('kCGWindowLayer')) === 0)
      return String(ObjC.unwrap(w.objectForKey('kCGWindowNumber')));
  }
  return '';
}"""


def main() -> int:
    app, out, *env = sys.argv[1:]
    app = os.path.abspath(app)
    out = pathlib.Path(out)
    out.mkdir(parents=True, exist_ok=True)
    done = threading.Event()

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            name = os.path.basename(self.path)
            if self.path.startswith("/shot/"):
                self.shot(name)
                return
            body = self.rfile.read(int(self.headers["Content-Length"]))
            (out / name).write_bytes(body)
            self.send_response(200)
            self.end_headers()
            if name == "done":
                done.set()

        def shot(self, name):
            pid = self.rfile.read(int(self.headers["Content-Length"])).decode()
            window = subprocess.run(
                ["osascript", "-l", "JavaScript", "-e", FIND_WINDOW, pid],
                capture_output=True, text=True, timeout=20,
            ).stdout.strip()
            ok = window and not subprocess.run(
                ["screencapture", "-x", "-o", "-l", window, str(out / name)],
                timeout=20,
            ).returncode
            self.send_response(200 if ok else 500)
            self.end_headers()

        def do_GET(self):
            self.send_error(404)

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    pairs = [f"FMP_PORT={server.server_port}", *env]
    subprocess.run(
        ["open", "-g", "-n", *(a for p in pairs for a in ("--env", p)), app],
        check=True,
    )
    finished = done.wait(LIMIT)
    server.shutdown()
    if not finished:
        subprocess.run(["pkill", "-f", app + "/Contents/MacOS/"])
        print("TIMEOUT", len(list(out.iterdir())), "files")
        return 1
    how = (out / "done").read_text()
    (out / "done").unlink()
    print(how, "-", len(list(out.iterdir())), "files")
    checks = out / "checks.jsonl"
    if checks.exists():
        print(checks.read_text())
    return 0 if how == "ok" else 1


sys.exit(main())
