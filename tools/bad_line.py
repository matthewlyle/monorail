"""A bad connection for tests: it passes everything on to the stand-in server, as badly as it's told to.
python3 tools/bad_line.py <port> <server's port>, then curl '127.0.0.1:<port + 1>/?rate=60' (KB a second for everything together, 0 for no limit),
stall=1 (nothing arrives, and nothing breaks), dead=1 (what's open breaks, and nothing new connects) or cut=1 (what's open breaks once)."""
import socket,struct,sys,threading,time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.parse import parse_qs,urlparse
PORT,TO=int(sys.argv[1]),int(sys.argv[2]);NOW=dict(rate=0.0,stall=0,dead=0);OPEN=set();LOCK=threading.Lock();due=0.0;sent=0
def wait(n):
    global due,sent
    with LOCK:
        sent+=n;r=NOW['rate']*1000
        if not r:return
        due=max(due,time.time())+n/r;d=due-time.time()
    time.sleep(max(0,d))
def drop(s):
    # A reset, as when the phone changes network, and not a tidy end.
    try:s.setsockopt(socket.SOL_SOCKET,socket.SO_LINGER,struct.pack('ii',1,0));s.shutdown(socket.SHUT_RD)
    except OSError:pass
    try:s.close()
    except OSError:pass
def pump(a,b,down):
    try:
        while d:=a.recv(4096 if down else 65536):
            if down:wait(len(d))
            while NOW['stall']:time.sleep(.05)
            b.sendall(d)
        b.shutdown(socket.SHUT_WR)
    except OSError:pass
def serve(c):
    if NOW['dead']:return drop(c)
    try:s=socket.create_connection(('127.0.0.1',TO))
    except OSError:return drop(c)
    c.setsockopt(socket.SOL_SOCKET,socket.SO_SNDBUF,16384);s.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,16384)
    with LOCK:OPEN.add((c,s))
    l=[threading.Thread(target=pump,args=a,daemon=True) for a in((c,s,False),(s,c,True))]
    for t in l:t.start()
    for t in l:t.join()
    with LOCK:OPEN.discard((c,s))
    for x in(c,s):
        try:x.close()
        except OSError:pass
class Do(BaseHTTPRequestHandler):
    def log_message(s,*a):pass
    def do_GET(s):
        q=parse_qs(urlparse(s.path).query)
        for k in NOW:
            if k in q:NOW[k]=float(q[k][0])
        if NOW['dead'] or 'cut' in q:
            with LOCK:l=list(OPEN)
            for p in l:
                for x in p:drop(x)
        b=f'{NOW} open={len(OPEN)} sent={sent}\n'.encode();s.send_response(200);s.send_header('Content-Length',str(len(b)));s.end_headers();s.wfile.write(b)
threading.Thread(target=ThreadingHTTPServer(('127.0.0.1',PORT+1),Do).serve_forever,daemon=True).start()
L=socket.socket();L.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);L.bind(('127.0.0.1',PORT));L.listen(64);print('ready',flush=True)
while True:threading.Thread(target=serve,args=(L.accept()[0],),daemon=True).start()
