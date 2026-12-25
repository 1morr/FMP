# 假封面：/NAME.jpg，顏色由名字決定，white/black/red 是單色。
import http.server,struct,zlib,colorsys,hashlib
def png(name):
    n=320; solid={'white':(255,255,255),'black':(0,0,0)}
    h=int(hashlib.md5(name.encode()).hexdigest(),16)
    rows=b''
    for y in range(n):
        row=bytearray(b'\0')
        for x in range(n):
            if name in solid: c=solid[name]
            else:
                t=(x+y)/(2*n); q=colorsys.hls_to_rgb(((h%360)/360+t*.18)%1,.3+.35*t if (x//40+y//40)%2 else .42,.6); c=tuple(int(v*255) for v in q)
            row+=bytes(c)
        rows+=bytes(row)
    ch=lambda t,d: struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d))
    return b'\x89PNG\r\n\x1a\n'+ch(b'IHDR',struct.pack('>IIBBBBB',n,n,8,2,0,0,0))+ch(b'IDAT',zlib.compress(rows))+ch(b'IEND',b'')
cache={}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(s):
        k=s.path.strip('/').split('.')[0]; b=cache.get(k) or cache.setdefault(k,png(k))
        s.send_response(200); s.send_header('Content-Type','image/png'); s.send_header('Content-Length',str(len(b))); s.end_headers(); s.wfile.write(b)
    def log_message(s,*a): pass
http.server.ThreadingHTTPServer(('127.0.0.1',48050),H).serve_forever()
