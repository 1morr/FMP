"""把 lab.dart 的 JSON 行整理成表。python3 -I summary.py <檔…>

作廢的不算，但列出作廢幾次。每列是中位數（最低–最高）：
  gpu    這個 App 用掉的 GPU 時間佔比；比較各開關看這一欄
  work   gpu × 平均時脈 ÷ 1735 MHz
  frame  每一格的 GPU 時脈週期，單位百萬
  work 與 frame 跟著時脈變（slope.py：時脈高一成，每格週期數也高約一成，每格 GPU 時間
  幾乎不變），不是工作量，不能拿來說哪一項佔多少
  mW     整台機器的 GPU 耗電（含別的程式與 WindowServer）；讀到 0 的是系統還沒更新，不算
"""
import json, statistics as st, sys
MHZ = [502, 669, 834, 1002, 1090, 1178, 1266, 1354, 1442, 1530, 1620, 1680, 1735]  # P1–P13（M6）
rows = [json.loads(l) for f in sys.argv[1:] for l in open(f)]
groups = {}
for r in rows:
    groups.setdefault((r['app'], r['name']), []).append(r)


def derived(r):
    t = [r['clocks'][f'P{i + 1}'] for i in range(13)]
    mhz = sum(a * b for a, b in zip(t, MHZ)) / sum(t)
    s = r['gpu_seconds']
    return {'gpu': r['gpu'], 'work': r['gpu'] * mhz / 1735, 'fps': r['fps'], 'mhz': mhz,
            'frame': r['gpu'] / 100 * mhz / max(r['fps'], .1), 'mW': r['clocks']['energy_nJ'] / s / 1e6 or None,
            'cpu': r['cpu'], 'slow': r['slow'], 'load': r['load'], 'others': r['others'], 'ws': r['window_server']}


def cell(v, d=1):
    v = [x for x in v if x is not None]
    return f'{st.median(v):.{d}f} ({min(v):.{d}f}–{max(v):.{d}f})'


print('| app | 段落 | 次數（作廢） | gpu % | work % | fps | frame Mcycles | MHz | GPU mW | 慢格 | 負載 |')
print('| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |')
for (app, name), rs in groups.items():
    ok = [derived(r) for r in rs if 'void' not in r]
    bad = len(rs) - len(ok)
    if not ok:
        print(f'| {app} | {name} | 0（{bad}） |' + ' — |' * 8)
        continue
    c = lambda k, d=1: cell([o[k] for o in ok], d)
    print(f"| {app} | {name} | {len(ok)}（{bad}） | {c('gpu')} | {c('work')} | {c('fps', 0)} | {c('frame', 2)} | {c('mhz', 0)} | {c('mW', 0)} | {sum(o['slow'] for o in ok)} | {c('load')} |")

# 同一輪裡和 base 相減（配對），時脈與背景的飄移比較小
print('\n和同一輪 base 的差（配對，gpu、work 是百分點，frame 是百萬週期；看 gpu，另外兩欄跟著時脈變）\n')
print('| app | 段落 | 輪數 | gpu 差 | work 差 | frame 差 |\n| --- | --- | --- | --- | --- | --- |')
for (app, name), rs in groups.items():
    if name == 'base':
        continue
    pairs = []
    for r in rs:
        if 'void' in r:
            continue
        base = [derived(b) for b in groups.get((app, 'base'), []) if b['round'] == r['round'] and 'void' not in b]
        if base:
            d = derived(r)
            pairs.append({k: d[k] - st.mean(b[k] for b in base) for k in ('gpu', 'work', 'frame')})
    if pairs:
        print(f"| {app} | {name} | {len(pairs)} | " + ' | '.join(cell([p[k] for p in pairs], 2 if k == 'frame' else 1) for k in ('gpu', 'work', 'frame')) + ' |')
