"""五次取中位數：python3 -I medians.py a.jsonl b.jsonl …"""
import json,sys,statistics as st,collections
for p in sys.argv[1:]:
    g=collections.defaultdict(lambda:collections.defaultdict(list))
    for l in open(p):
        d=json.loads(l); n=d.get('name',d['k'])
        for k in ('since_launch_ms','ms','fps','build_p90','raster_p90','raster_max','over16','over8','cpu_pct','footprint_mb'):
            if k in d and not(k=='ms' and d['k']=='end'): g[n][k].append(d[k])
        g[n]['frames'].append(d.get('frames',0))
    print('==',p.split('/')[-1])
    for n,v in g.items():
        if n in('env','done','first_frame_built','note'): continue
        print(f"{n:22}",' '.join(f"{k}={st.median(x):g}[{min(x):g}-{max(x):g}]" for k,x in v.items() if x and k!='frames'),f"n={len(v['frames'])}")
