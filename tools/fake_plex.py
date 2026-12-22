"""A stand-in Plex server for tests: the exported library, real covers, and tones for songs.
python3 tools/fake_plex.py lib.json covers-320 covers-800 song.flac"""
import json,os,random,re,sys,time
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from urllib.parse import urlparse,parse_qs
R=json.load(open(sys.argv[1]));S,L,SONG=sys.argv[2:5];ART={f[:-4] for f in os.listdir(S)}
AL={a['id']:a for a in R['albums']};AR={a['artist']:a['sort'] for a in R['albums']}
PL={}
for p in R['pls']:PL.setdefault(p['pid'],(p['title'],[]))[1].append(p['t'])
CO={}
for c in R['cols']:CO.setdefault(c['cid'],(c['title'],[]))[1].append(c['a'])
VW={}
for v in R['views']:VW[(v['artist'],v['album'],v['title'])]=v['at']
BY={}
for a in R['albums']:BY[a['id']]=a
PLAYS=[];HOW={};SEEN={}
def seen(t):
    if t['id'] in SEEN:return SEEN[t['id']]
    a=BY.get(t['a']);return VW.get((a['artist'],a['title'],t['title'])) if a else None
LAST={}
for t in R['tracks']:
    if seen(t):LAST[t['a']]=max(LAST.get(t['a'],0),seen(t))
TR={t['id']:t for t in R['tracks']}
def heard(i,at):t=TR[i];SEEN[i]=at;LAST[t['a']]=max(LAST.get(t['a'],0),at)
def track(t):
    a=BY.get(t['a'],{});return dict(ratingKey=str(t['id']),title=t['title'],parentRatingKey=str(t['a']),grandparentTitle=a.get('artist',''),index=t['i'],parentIndex=1,duration=t['d'] or 0,**({'lastViewedAt':seen(t)} if seen(t) else {}),Media=[dict(audioCodec=a.get('codec','flac'),Part=[dict(key=f"/library/parts/{t['id']}/1/file.flac")])])
def meta(t):
    if t=='8':return [dict(ratingKey='ar'+n,title=n,titleSort=s) for n,s in AR.items()]
    if t=='9':return [dict(ratingKey=str(a['id']),title=a['title'],parentTitle=a['artist'],parentRatingKey='ar'+a['artist'],year=a['year'] or 0,addedAt=a['added'],Genre=[dict(tag=g) for g in a.get('genres',[])],**({'lastViewedAt':LAST[a['id']]} if a['id'] in LAST else {}),**({'thumb':f"/library/metadata/{a['id']}/thumb/1"} if str(a['id']) in ART else {})) for a in R['albums']]
    return [track(t) for t in R['tracks']]
class H(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(s,*a):pass
    def out(s,b,kind,code=200,extra={}):
        s.send_response(code);s.send_header('Content-Type',kind);s.send_header('Content-Length',str(len(b)))
        for k,v in extra.items():s.send_header(k,v)
        s.end_headers()
        if s.command!='HEAD':s.wfile.write(b)
    def do_HEAD(s):s.do_GET()
    def do_GET(s):
        try:s.go()
        except (BrokenPipeError,ConnectionResetError):pass
    def go(s):
        u=urlparse(s.path);q=parse_qs(u.query);j=lambda d:s.out(json.dumps({'MediaContainer':d}).encode(),'application/json')
        loose=u.path.startswith('/library/parts/') or u.path.endswith('/start.mp3')
        if u.path not in ('/identity','/plays','/do') and s.headers.get('X-Plex-Token')!='test' and not (loose and q.get('X-Plex-Token')==['transient-test']):return s.out(b'','text/plain',401)
        # For the checks: what was reported as played, plays from another device, and a server that's too busy.
        if u.path=='/plays':return j({'plays':PLAYS})
        if u.path=='/do':
            if 'busy' in q:HOW['busy']=q['busy'][0]=='1'
            if 'played' in q:heard(int(q['played'][0]),int(q['at'][0]))
            return j({})
        if u.path=='/:/timeline':
            if HOW.get('busy'):return s.out(b'','text/plain',503)
            i=int(q['ratingKey'][0])
            if i not in TR:return s.out(b'','text/plain',404)
            ok=q['key']==[f'/library/metadata/{i}'] and q['offline']==['1'] and q['state']==['stopped'] and q['time']==q['duration']==[str(TR[i]['d'])]
            PLAYS.append({'track':str(i),'at':int(q['updatedAt'][0]),'when':int(time.time()),'ok':ok});heard(i,int(q['updatedAt'][0]));return j({'playbackState':'complete'})
        if u.path=='/identity':return j({'machineIdentifier':'fake'})
        if u.path=='/security/token':return j({} if os.environ.get('NOKEY') else {'token':'transient-test'})
        # Every tenth song is one Sonos can't play as it is.
        if m:=re.match(r'/library/metadata/(\d+)$',u.path):return j({'Metadata':[dict(track(TR[int(m[1])]),Media=[dict(audioCodec='flac',Part=[dict(Stream=[dict(streamType=2,samplingRate=96000 if int(m[1])%10==0 else 44100,channels=2)])])])]})
        if u.path.endswith('/start.mp3'):return s.out(b'x'*4096,'audio/mpeg')
        if u.path=='/library/sections':return j({'Directory':[{'key':'1','type':'movie'},{'key':'3','type':'artist'},{'key':'5','type':'artist'}]})
        if re.match(r'/(playlists|library/collections)/',u.path) and random.random()<float(os.environ.get('FLAKY','0')):return self.send_error(503)
        if u.path=='/playlists':return j({'Metadata':[dict(ratingKey=str(k),title=n,leafCount=len(l)) for k,(n,l) in PL.items()]+[dict(ratingKey='0',title='Empty',leafCount=0)]})
        if m:=re.match(r'/playlists/(\d+)/items',u.path):return j({'Metadata':[track(TR[i]) for i in PL.get(int(m[1]),('',[]))[1] if i in TR]})
        if u.path=='/library/sections/5/collections':return j({'Metadata':[dict(ratingKey=str(k),title=n) for k,(n,l) in CO.items()]})
        if m:=re.match(r'/library/collections/(\d+)/children',u.path):return j({'Metadata':[dict(ratingKey=str(i),title='') for i in CO[int(m[1])][1]]})
        if u.path.endswith('/all') and q.get('X-Plex-Container-Size')==['0']:return j({'totalSize':13 if '/3/' in u.path else len(R['albums'])})
        if u.path=='/library/sections/5/all':return j({'Metadata':meta(q['type'][0])})
        if m:=re.match(r'/library/metadata/(\d+)/nearest$',u.path):
            a=BY[int(m[1])];g=set(a.get('genres',[]))
            near=sorted(R['albums'],key=lambda b:(b is not a,b['artist']!=a['artist'],-len(g&set(b.get('genres',[]))),random.Random(b['id']*7+a['id']).random()))
            return j({'Metadata':[dict(ratingKey=str(b['id']),title=b['title']) for b in near[:int(q['limit'][0])]]})
        if u.path=='/photo/:/transcode':
            i=q['url'][0].split('/')[3];return s.out(open(f"{S if int(q['width'][0])<=320 else L}/{i}.jpg",'rb').read(),'image/jpeg')
        if u.path.startswith('/library/parts/'):
            b=open(SONG,'rb').read();m=re.match(r'bytes=(\d+)-(\d*)',s.headers.get('Range',''))
            if not m:return s.out(b,'audio/flac',extra={'Accept-Ranges':'bytes'})
            a=int(m[1]);z=min(int(m[2] or len(b)-1),len(b)-1);return s.out(b[a:z+1],'audio/flac',206,{'Accept-Ranges':'bytes','Content-Range':f'bytes {a}-{z}/{len(b)}'})
        s.out(b'','text/plain',404)
print('ready',flush=True);ThreadingHTTPServer(('127.0.0.1',int(os.environ.get('PORT','32499'))),H).serve_forever()
