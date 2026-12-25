# repro.py <名字>：對開著的測試入口跑票 050 的 7 個情況，數字印出來，截圖存 .scratch/shots/<名字>-*.png
import subprocess,sys,time,urllib.request,urllib.parse
name=sys.argv[1]; only=sys.argv[2].split(',') if len(sys.argv)>2 else None
pid=subprocess.run(['pgrep','-f',f'.scratch/apps/{name}.app'],capture_output=True,text=True).stdout.split()[0]
win=subprocess.run(['.scratch/winid',pid],capture_output=True,text=True).stdout.split()[0]
def c(path,**q):
    try: return urllib.request.urlopen('http://127.0.0.1:48051'+path+'?'+urllib.parse.urlencode(q),timeout=15).read().decode().strip()
    except Exception as e: return f'FAIL {e}'
def real(w,h):
    # 真的調整我開的視窗；底邊露出 Orca 下緣，macOS 才會繼續更新畫面
    subprocess.run(['osascript','-e',f'tell application "System Events" to tell (first process whose unix id is {pid})','-e',f'set position of window 1 to {{1120, 390}}','-e',f'set size of window 1 to {{{w}, {h}}}','-e',f'set position of window 1 to {{1120, 390}}','-e','end tell'],timeout=15,capture_output=True)
    c('/size',real='1'); time.sleep(.3)
    return c('/size')
def shot(n): 
    c('/frame'); time.sleep(.35); subprocess.run(['screencapture','-x','-o','-l',win,f'.scratch/shots/{name}-{n}.png'],timeout=15)
def fresh(w,h,playing='0',theme='light'):
    c('/key',k='esc'); c('/go',p='/search'); c('/theme',m=theme); real(w,h)
    c('/demo',covers='a,b,c,d,e,f,g,h,i,j',playing=playing); time.sleep(.3); c('/go',p='/home'); time.sleep(.7); c('/scroll',axis='y',v=0); c('/scroll',axis='x',v=0); c('/errors')
c('/lang',l='zhTw')
def want(k): return only is None or k in only
def home(): return c('/scroll',axis='y').split('\n')[0].split()[0]+' / 橫 '+(c('/scroll',axis='x').split('\n')[0].split()[0] if c('/scroll',axis='x') else '-')
if want('toast'):
    fresh(1280,800); c('/push',p='/player'); time.sleep(1); c('/toast'); time.sleep(.8); print('1 提示',c('/rect',text='示範提示：這首播不了，因為連不上網路')); shot('toast')
    c('/key',k='esc'); time.sleep(5)
if want('panel'):
    fresh(800,600); c('/tap',tip='顯示詳情面板'); time.sleep(1); print('2 面板',c('/tap',tip='x')[:30],'| 曲名框',c('/rect',type='NowPlayingTitle'),'| 播放列',c('/rect',type='TransportBar'),'| 錯誤',c('/errors')); shot('panel'); c('/key',k='esc'); time.sleep(.7)
if want('title'):
    fresh(1280,560); c('/demo',covers='a'); time.sleep(.6); c('/scroll',axis='y',v='max'); time.sleep(.5); print('3 標題 捲到',home()); real(1280,630); print('  視窗',c('/size')); time.sleep(.8); print('  拉高後',home()); shot('title')
if want('queue'):
    fresh(800,600)
    for i in range(12):
        c('/key',k='tab'); time.sleep(.12); f=c('/focus')
        if '"佇列"' in f: break
    time.sleep(.3); print('4 佇列鈕',c('/focus'),'| 播放列',c('/rect',type='TransportBar')); shot('queue')
if want('restore'):
    for what in ('app','menu','top'):
        fresh(1280,800)
        for i in range(15):
            c('/key',k='tab'); time.sleep(.1); f=c('/focus')
            if '168x' in f: break
        if what=='top': c('/scroll',axis='y',v=0)
        else: c('/scroll',axis='x',v=200)
        a=home()
        if what=='menu':
            c('/tapat',x=640,y=560,right='1'); time.sleep(.6); m='複製連結' in c('/texts') or '曲目資訊' in c('/texts'); print('  選單開了',m); c('/key',k='esc'); time.sleep(.6)
        else: c('/life'); time.sleep(.3)
        print('5',what,'前',a,'後',home()); shot('restore-'+what)
if want('laps'):
    fresh(800,600); seq=[]
    for i in range(50):
        c('/key',k='tab'); time.sleep(.12); seq.append(c('/focus'))
        if i in (24,25,26): shot(f'laps{i+1}')
    for i,s in enumerate(seq): print('6',i+1,s)
if want("a11y"):
    fresh(1280,800); real(1300,800); c('/size',w=1280,h=800); c('/semantics'); c('/key',k='tab'); time.sleep(.3)
    print('7 焦點',c('/focus')); c('/errors'); c('/sweep',**{'from':1280,'to':800,'h':800}); time.sleep(1); e=c('/errors'); real(800,800); time.sleep(.4); print('7 例外',e.count('----')+1 if e!='none' else 0,'\n'+e[:1500]); shot('a11y')
