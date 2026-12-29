"""在期限內跑 lab.dart；時間到或被停時，停掉整個行程群組與它開的試驗 App。

python3 -I run.py <秒> <lab.dart 的參數…>
"""
import os, pathlib, signal, subprocess, sys
repo = pathlib.Path(__file__).resolve().parents[3]
p = subprocess.Popen(['dart', 'run', '--packages=.dart_tool/package_config.json', str(repo / 'docs/evidence/072/lab.dart'), *sys.argv[2:]],
                     cwd=repo / 'app', start_new_session=True)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
code = 124
try:
    code = p.wait(int(sys.argv[1]))
except subprocess.TimeoutExpired:
    print('time is up', file=sys.stderr)
finally:
    if p.poll() is None:
        os.killpg(p.pid, signal.SIGTERM)
        try:
            p.wait(5)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
    # App 由 launchd 開，不在群組裡；只停 build/072/apps/ 底下的。
    for line in subprocess.run(['ps', '-Axo', 'pid=,comm='], capture_output=True, text=True).stdout.splitlines():
        pid, _, exe = line.strip().partition(' ')
        if exe.startswith(str(repo / 'build/072/apps') + '/'):
            os.kill(int(pid), signal.SIGTERM)
sys.exit(code)
