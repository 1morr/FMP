"""性能量測。python3 -I perf.py <App 執行檔> <標籤> <次數> <輸出.jsonl> [PERF_ONLY]
外面開本機伺服器給封面與音訊；用 proc_pid_rusage 取 CPU 時間與 phys_footprint。"""
import re, ctypes, json, os, subprocess, sys, threading, time, http.server, pathlib
exe, label, n, outp = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
D = pathlib.Path(__file__).parent.parent / 'data' / 'perf-assets'
audio = (D/'audio.m4s').read_bytes(); seg = json.loads((D/'seg.json').read_text()); covers = [p.read_bytes() for p in sorted(D.glob('c*.jpg'))]
class H(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*a): pass
    def do_GET(self):
        body, ct = (covers[int(self.path.split('/')[-1].split('.')[0]) % len(covers)],'image/jpeg') if self.path.startswith('/cover') else (audio,'video/mp4')
        s,e,code=0,len(body)-1,200; r=self.headers.get('Range')
        if r:
            a,b=r.split('=')[1].split('-'); code=206
            if a: s=int(a); e=min(int(b),e) if b else e
            else: s=len(body)-int(b)
        self.send_response(code); self.send_header('Content-Type',ct); self.send_header('Accept-Ranges','bytes'); self.send_header('Content-Length',str(e-s+1)); self.send_header('Cache-Control','max-age=86400')
        if r: self.send_header('Content-Range',f'bytes {s}-{e}/{len(body)}')
        self.end_headers()
        try: self.wfile.write(body[s:e+1])
        except OSError: pass
class S(http.server.ThreadingHTTPServer): daemon_threads=True
srv=S(('127.0.0.1',0),H); threading.Thread(target=srv.serve_forever,daemon=True).start()
lib=ctypes.CDLL('/usr/lib/libSystem.dylib')
class RU(ctypes.Structure): _fields_=[('uuid',ctypes.c_uint8*16)]+[(k,ctypes.c_uint64) for k in 'user sys pkg intr pageins wired resident footprint start exit cu cs cpk ci cp ce dr dw'.split()]+[('pad',ctypes.c_uint64*40)]
class TB(ctypes.Structure): _fields_=[('n',ctypes.c_uint32),('d',ctypes.c_uint32)]
tb=TB(); lib.mach_timebase_info(ctypes.byref(tb))
def ru(pid):
    r=RU(); lib.proc_pid_rusage(pid,2,ctypes.byref(r)); return (r.user+r.sys)*tb.n/tb.d/1e9, r.footprint/1e6
def gpu(pid):
    # 這個行程累計用掉的 GPU 秒數（IOKit 的 AppUsage，免 root）
    o=subprocess.run(['ioreg','-r','-c','AGXDeviceUserClient','-l','-w0'],capture_output=True,text=True).stdout; tot=0; mine=False
    for line in o.splitlines():
        if '+-o ' in line: mine=False; use=None
        if '"AppUsage"' in line: use=sum(int(x) for x in re.findall(r'"accumulatedGPUTime"=(\d+)',line)); tot+=use if mine else 0; pend=None if mine else use
        if '"IOUserClientCreator"' in line:
            mine=f'pid {pid},' in line
            if mine and use: tot+=use
    return tot/1e9
with open(outp,'a') as f:
  for i in range(n):
    env={**os.environ,'PERF_PORT':str(srv.server_port),'PERF_SEG':json.dumps(seg),'PERF_ONLY':sys.argv[5] if len(sys.argv)>5 else ''}
    t0=time.time(); p=subprocess.Popen([exe],env=env,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True); base=None
    killer=threading.Timer(120,p.kill); killer.start()
    for line in p.stdout:
        k=line.find('PERF {'); 
        if k<0: continue
        d=json.loads(line[k+5:]); d['run']=i; d['label']=label
        if d['k'].startswith('first_frame'): d['since_launch_ms']=round(d['t']/1000-t0*1000)
        if d['k']=='begin': g0=gpu(p.pid); base=(ru(p.pid)[0],time.time()); continue
        if d['k']=='end':
            c,m=ru(p.pid); g1=gpu(p.pid); d['gpu_pct']=round((g1-g0)/(time.time()-base[1])*100,1); d['cpu_pct']=round((c-base[0])/(time.time()-base[1])*100,1); d['footprint_mb']=round(m)
        d['load1']=round(os.getloadavg()[0],1); f.write(json.dumps(d,ensure_ascii=False)+'\n'); f.flush()
    p.wait(); killer.cancel()
