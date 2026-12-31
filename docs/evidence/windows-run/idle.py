"""winpc 的擁有者閒置幾分鐘。印出分鐘數；滿 15 分鐘結束碼 0，還在用或連不上是 1。"""
import re
import subprocess
import sys


def minutes():
    try:
        out = subprocess.run(
            ["ssh", "-o", "ConnectTimeout=15", "winpc", "query user"],
            capture_output=True,
            timeout=40,
        ).stdout
    except (OSError, subprocess.TimeoutExpired):
        return -1
    for line in out.splitlines():
        row = re.search(rb"console\s+\d+\s+\S+\s+(\S+)\s+\d{4}/", line)
        if row:
            idle = re.fullmatch(rb"(?:(\d+)\+)?(?:(\d+):)?(\d+)", row[1])
            if not idle:
                return 0
            days, hours, mins = (int(part or 0) for part in idle.groups())
            return days * 1440 + hours * 60 + mins
    return -1


if __name__ == "__main__":
    idle = minutes()
    print(idle)
    sys.exit(0 if idle >= 15 else 1)
