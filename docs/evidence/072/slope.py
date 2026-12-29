"""每格的 GPU 時間與週期數跟不跟著時脈變。python3 -I slope.py <檔…>

只用有效的段落，在同一個 App、同一個開關裡面對 log(MHz) 迴歸。斜率 0 是不跟著變，
1 是時脈高一成、它也高一成。
"""
import json, math, statistics as st, sys
MHZ = [502, 669, 834, 1002, 1090, 1178, 1266, 1354, 1442, 1530, 1620, 1680, 1735]  # P1–P13（M6）
groups = {}
for f in sys.argv[1:]:
    for r in map(json.loads, open(f)):
        if 'void' not in r:
            t = [r['clocks'][f'P{i + 1}'] for i in range(13)]
            mhz = sum(a * b for a, b in zip(t, MHZ)) / sum(t)
            groups.setdefault((r['app'], r['name']), []).append((math.log(mhz), math.log(r['gpu'] / r['fps'])))
x, time = [], []
for g in groups.values():
    mx, my = st.mean(a for a, _ in g), st.mean(b for _, b in g)
    x += [a - mx for a, _ in g]
    time += [b - my for _, b in g]
slope = sum(a * b for a, b in zip(x, time)) / sum(a * a for a in x)
print(f'{len(x)} 段：每格 GPU 時間 {slope:.2f}，每格週期數 {slope + 1:.2f}')
