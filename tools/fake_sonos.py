"""Two pretend Sonos rooms on this Mac, silent. They fetch each song like a real one, and keep time.
python3 tools/fake_sonos.py [first port]. GET /log says what happened, /do?… plays a person using the Sonos app."""
import json,re,sys,threading,time,urllib.request
from html import unescape,escape
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from urllib.parse import urlparse,parse_qsl
P=int(sys.argv[1]) if len(sys.argv)>1 else 32501
class Room:
    def __init__(s,name,port):s.name,s.port,s.id=name,port,f'RINCON_{port}';s.reset()
    def reset(s):s.state='STOPPED';s.uri='';s.next='';s.at=0;s.since=0;s.vol=20;s.mute=0;s.len=0;s.log=[];s.heard=[];s.down=False;s.slow=.25;s.ready=0;s.noseek=False;s.nohand=False;s.nl=0;s.lead=None;s.q=[];s.i=0;s.mode='NORMAL';s.bad=0;s.nofetch=False
    # What it's on: a place in its own queue, or a single address.
    def cur(s):return (s.q[s.i-1] if 0<s.i<=len(s.q) else '') if s.uri.startswith('x-rincon-queue:') else s.uri
    def more(s):return s.uri.startswith('x-rincon-queue:') and s.i<len(s.q)
    def go(s,i):s.i=i;s.at=0;s.since=time.time();s.len=s.length(s.cur())
    def length(s,u):
        return float(s.fix) if getattr(s,'fix',None) else 200
    def pos(s):
        if s.state=='TRANSITIONING' and time.time()>=s.ready:s.state='PLAYING';s.since=s.ready;s.note()
        if s.state!='PLAYING':return s.at
        p=s.at+time.time()-s.since
        while p>=s.len:
            if not s.more():s.state='STOPPED';s.go(1);return 0
            p-=s.len;s.go(s.i+1);s.since-=p;s.log.append('went on')
        return p
    def note(s):
        if not s.mute:s.heard.append(round(s.at))
    def hold(s):s.at=s.pos()
R=[Room('Era',P),Room('Living Room 2',P+1)]
def alone(r,how=''):
    if r.lead:r.lead=None;r.uri='';r.state='STOPPED';r.at=0;return
    rest=[y for y in R if y.lead is r]
    if not rest:return
    # The others carry on without it, and the first of them takes over.
    n=rest[0];at=r.pos();u,q,i,st,ln,t=r.uri,r.q[:],r.i,r.state,r.len,time.time()
    if u.startswith('x-rincon-queue:'):u=f'x-rincon-queue:{n.id}#0'
    # A real one can't pick up a stream the server converts. It goes on to the next song.
    if '/transcode/' in r.cur() and r.more():i,at,ln=i+1,0,r.length(q[i])
    def over():
        n.lead=None;n.uri,n.q,n.i,n.state,n.at,n.since,n.len=u,q,i,st,at,t,ln
        for y in rest[1:]:y.lead=n
    threading.Timer(.4,over).start() if how=='late' else over()
    # A real one stops but keeps the address. `clean` is one that doesn't.
    r.state='STOPPED';r.at=0
    if how=='clean':r.uri='';r.q=[]
def fetch(u):
    try:return urllib.request.urlopen(urllib.request.Request(u,headers={'Range':'bytes=0-99'}),timeout=4).status in(200,206)
    except Exception:return False
class H(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(s,*a):pass
    def out(s,b,code=200):
        b=b.encode();s.send_response(code);s.send_header('Content-Type','text/xml');s.send_header('Content-Length',str(len(b)));s.end_headers();s.wfile.write(b)
    def room(s):return next(r for r in R if r.port==s.server.server_port)
    def do_GET(s):
        r=s.room();u=urlparse(s.path)
        if u.path=='/log':r.pos();l=r.lead or r;return s.out(json.dumps(dict(state=('PLAYING' if l.pos()>=0 and l.state=='PLAYING' else l.state),at=l.pos(),lead=bool(r.lead),vol=r.vol,mute=r.mute,uri=re.sub(r'X-Plex-Token=[^&]+','KEY',r.cur()),next=r.more(),mode=r.mode,place=r.i,queue=[(re.search(r'mark=tt\w+\.\d+\.(\d+)\.',x) or [0,'own'])[1] for x in r.q],log=r.log,heard=r.heard)))
        if u.path=='/do':
            for k,v in parse_qsl(u.query,keep_blank_values=True):
                if k=='reset':r.reset();r.fix=None
                elif k=='len':r.fix=r.len=float(v)
                elif k in('vol','mute'):setattr(r,k,int(v))
                elif k=='takeout':alone(r,v)
                elif k=='joinother':r.lead=next(x for x in R if x is not r);r.uri='x-rincon:'+r.lead.id
                elif k=='down':r.down=v=='1'
                elif k=='noseek':r.noseek=v=='1'
                elif k=='nohand':r.nohand=v=='1'
                elif k=='slow':r.slow=float(v)
                elif k=='nofetch':r.nofetch=v=='1'
                elif k=='own':r.q=['x-file-cifs://nas/own%d.flac'%n for n in range(int(v))];r.mode='SHUFFLE'
                elif k=='goto':r.go(int(v))
                elif k=='pause':r.hold();r.state='PAUSED_PLAYBACK'
                elif k=='stop':r.pos();r.state='STOPPED';r.at=0
                elif k=='jump':r.at=float(v);r.since=time.time()
                elif k=='other':r.uri='x-sonosapi-stream:radio';r.state='PLAYING';r.at=0;r.since=time.time();r.len=1e9
            return s.out('ok')
        s.out('',404)
    def do_POST(s):
        r=s.room();b=s.rfile.read(int(s.headers['Content-Length'])).decode();a=s.headers['SOAPACTION'].strip('"').split('#')[1]
        if r.down:s.close_connection=True;return s.connection.close()
        g=lambda t:unescape((re.search(f'<{t}>(.*?)</{t}>',b,re.S) or[0,''])[1])
        ok=lambda d={}:s.out(f'<s:Envelope><s:Body><u:{a}Response>'+''.join(f'<{k}>{escape(str(v))}</{k}>' for k,v in d.items())+f'</u:{a}Response></s:Body></s:Envelope>')
        no=lambda c:s.out(f'<errorCode>{c}</errorCode>',500)
        if not a.startswith('Get') and a!='Browse':r.log.append(a)
        if a=='GetZoneGroupState':
            one=lambda x:f'<ZoneGroupMember UUID="{x.id}" Location="http://127.0.0.1:{x.port}/xml/device_description.xml" ZoneName="{x.name}"/>'
            z=''.join(f'<ZoneGroup Coordinator="{x.id}" ID="{x.id}:1">'+one(x)+''.join(one(y) for y in R if y.lead is x)+'</ZoneGroup>' for x in R if not x.lead)
            return ok({'ZoneGroupState':f'<ZoneGroupState><ZoneGroups>{z}</ZoneGroups></ZoneGroupState>'})
        if a=='GetVolume':return ok({'CurrentVolume':r.vol})
        if a=='SetVolume':r.vol=int(g('DesiredVolume'));return ok()
        if a=='GetMute':return ok({'CurrentMute':r.mute})
        if a=='SetMute':
            r.pos();r.mute=int(g('DesiredMute'))
            if r.state=='PLAYING':r.at=r.pos();r.since=time.time();r.note()
            return ok()
        if a=='BecomeCoordinatorOfStandaloneGroup':alone(r);return ok()
        if a=='DelegateGroupCoordinationTo':
            n=next((y for y in R if y.lead is r and y.id==g('NewCoordinator')),None)
            if r.nohand or not n:return no(800)
            # The old one keeps its queue and address, which is what's harder for the app.
            alone(r);return ok()
        if a=='SetAVTransportURI' and g('CurrentURI').startswith('x-rincon:'):
            if any(y.lead is r for y in R):return no(1023)
            r.lead=next(x for x in R if x.id==g('CurrentURI')[9:]);r.uri=g('CurrentURI');return ok()
        # A room that plays along doesn't take orders about what plays.
        if r.lead and not a.startswith('Get'):
            if a in('AddURIToQueue','AddMultipleURIsToQueue','RemoveTrackRangeFromQueue'):return no(800)
            if a!='SetAVTransportURI':return no(800)
            r.lead=None
        if r.lead and a=='GetTransportInfo':r.lead.pos();return ok({'CurrentTransportState':r.lead.state})
        if r.lead and a=='GetPositionInfo':return ok({'TrackURI':r.uri,'RelTime':'0:00:00'})
        if a=='GetTransportInfo':r.pos();return ok({'CurrentTransportState':r.state,'CurrentTransportStatus':'OK'})
        if a=='GetPositionInfo':p=r.pos();return ok({'Track':r.i if r.uri.startswith('x-rincon-queue:') else 1,'TrackURI':r.cur(),'RelTime':f'0:{int(p)//60:02}:{int(p)%60:02}'})
        if a=='SetAVTransportURI':
            u=g('CurrentURI')
            if u.startswith('x-rincon-queue:'):
                if u!=f'x-rincon-queue:{r.id}#0':return no(714)
                r.uri=u;r.state='STOPPED';r.go(1);return ok()
            if u and not fetch(u):return no(714)
            r.uri=u;r.state='STOPPED';r.at=0;r.len=r.length(u);return ok()
        if a=='GetMediaInfo':return ok({'NrTracks':len(r.q),'CurrentURI':r.uri})
        if a=='GetTransportSettings':return ok({'PlayMode':r.mode})
        if a=='SetPlayMode':
            if not r.uri.startswith('x-rincon-queue:'):return no(712)
            r.mode=g('NewPlayMode');return ok()
        if a in('AddURIToQueue','AddMultipleURIsToQueue'):
            r.pos();l=g('EnqueuedURIs').split(' ') if a[3]=='M' else [g('EnqueuedURI')];d=int(g('DesiredFirstTrackNumberEnqueued'))
            if a[3]=='M' and (len(l)>16 or len(l)!=int(g('NumberOfURIs')) or g('EnqueuedURIsMetaData').count('<DIDL-Lite')!=len(l)):return no(402)
            if not 0<d<=len(r.q):d=len(r.q)+1
            r.q[d-1:d-1]=l
            if d<=r.i:r.i+=len(l)
            return ok({'FirstTrackNumberEnqueued':d,'NumTracksAdded':len(l),'NewQueueLength':len(r.q)})
        if a=='RemoveTrackRangeFromQueue':
            r.pos();f=int(g('StartingIndex'));n=int(g('NumberOfTracks'))
            if f<1 or f+n-1>len(r.q):return no(402)
            del r.q[f-1:f-1+n]
            if f+n<=r.i:r.i-=n
            elif f<=r.i and r.uri.startswith('x-rincon-queue:'):r.state='STOPPED';r.go(min(f,len(r.q)))
            return ok({'NewUpdateID':1})
        if a=='Browse':
            if g('ObjectID')!='Q:0' or 'InstanceID' in b:return no(402)
            f=int(g('StartingIndex'));l=r.q[f:f+min(100,int(g('RequestedCount')))]
            d='<DIDL-Lite>'+''.join(f'<item id="Q:0/{f+n+1}" parentID="Q:0" restricted="true"><res protocolInfo="http-get:*:audio/flac:*">{escape(x)}</res><dc:title>x</dc:title></item>' for n,x in enumerate(l))+'</DIDL-Lite>'
            return ok({'Result':d,'NumberReturned':len(l),'TotalMatches':len(r.q),'UpdateID':1})
        if a=='Play':
            if not r.cur():return no(701)
            # One it can't load is passed over.
            while r.state!='PLAYING' and r.cur().startswith('http') and (r.nofetch or not fetch(r.cur())):
                r.bad+=1
                if not r.more():r.state='STOPPED';r.go(1);return ok()
                r.go(r.i+1)
            if r.state!='PLAYING':r.state='TRANSITIONING';r.ready=time.time()+r.slow
            return ok()
        if a=='Pause':
            if r.state not in('PLAYING','TRANSITIONING'):return no(701)
            r.hold();r.state='PAUSED_PLAYBACK';return ok()
        if a=='Stop':r.pos();r.state='STOPPED';r.at=0;return ok()
        if a=='Seek':
            if g('Unit')=='TRACK_NR':
                n=int(g('Target'))
                if not r.uri.startswith('x-rincon-queue:') or not 0<n<=len(r.q):return no(711)
                r.pos();r.go(n)
                if r.state=='PLAYING':r.state='TRANSITIONING';r.ready=time.time()+r.slow
                return ok()
            if r.noseek and r.state!='PLAYING':return no(701)
            h=[int(x) for x in g('Target').split(':')];r.pos();r.at=h[0]*3600+h[1]*60+h[2];r.since=time.time()
            if r.state=='PLAYING':r.note()
            return ok()
        no(401)
L=[ThreadingHTTPServer(('127.0.0.1',r.port),H) for r in R]
for x in L[1:]:threading.Thread(target=x.serve_forever,daemon=True).start()
print('ready',flush=True);L[0].serve_forever()
