#!/usr/bin/env python3
"""票 083：整理 timing.jsonl。python3 -I docs/evidence/083/summary.py docs/evidence/083/timing.jsonl

重疊：那一次的期間有百分之幾，另一個平台也有測試在跑（從拿到鎖、flutter 開始印東西
算起）。
"""
import datetime
import json
import sys

runs = [json.loads(line) for line in open(sys.argv[1])]
for r in runs:
    end = datetime.datetime.fromisoformat(r["ended"])
    r["span"] = (end - datetime.timedelta(seconds=r["seconds"]), end)


def overlap(run):
    begin, end = run["span"]
    total = sum(max(0, (min(end, o["span"][1]) - max(begin, o["span"][0])).total_seconds())
                for o in runs if o["platform"] != run["platform"])
    return round(100 * total / max(1, run["seconds"]))


for r in runs:
    print(f"{r['span'][0]:%H:%M:%S} {r['platform']:8}{r['mode']:9}{r['file']:26}{r['seconds']:4} s  "
          f"{'ok  ' if r['ok'] else 'FAIL'} overlap {overlap(r):3}%  load {'/'.join(str(round(x)) if x is not None else '?' for x in r['load']):9}"
          f" free memory {r['lowest_free_memory']}%")
print()
for key in sorted({(r["platform"], r["mode"], r["file"]) for r in runs}):
    group = [r for r in runs if (r["platform"], r["mode"], r["file"]) == key]
    seconds = [r["seconds"] for r in group if r["ok"]]
    print(f"{' '.join(key):52} {sum(r['ok'] for r in group)}/{len(group)} ok  {min(seconds, default='-')}-{max(seconds, default='-')} s")
