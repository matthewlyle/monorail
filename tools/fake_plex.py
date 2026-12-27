"""A stand-in Plex server for tests: the exported library, real covers, and tones for songs.
python3 tools/fake_plex.py lib.json covers-320 covers-800 song.flac"""
import json,os,random,re,sys,time
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from urllib.parse import urlparse,parse_qs
R=json.load(open(sys.argv[1]));S,L,SONG=sys.argv[2:5];ART={f[:-4] for f in os.listdir(S)}
PIC={}
# A second server, whose albums have the same numbers as other albums on the first. WHOLE=1 keeps all of them, so it arrives in several pieces.
if os.environ.get('AS') and not os.environ.get('WHOLE'):
    ids=[a['id'] for a in R['albums'][:212]];tids=iter([t['id'] for t in R['tracks']]);PIC={i:a['id'] for i,a in zip(ids,R['albums'][300:512])};new={v:k for k,v in PIC.items()}
    R=dict(R,albums=[dict(a,id=new[a['id']]) for a in R['albums'][300:512]],tracks=[dict(t,id=next(tids),a=new[t['a']]) for t in R['tracks'] if t['a'] in new],pls=[],cols=[],views=[])
AL={a['id']:a for a in R['albums']};AR={a['artist']:a['sort'] for a in R['albums']}
PL={}
for p in R['pls']:PL.setdefault(p['pid'],[p['title'],[]])[1].append([len(PL)*100000+p['t'],p['t']])
# NOPLS=1 is someone who hasn't made one. Changes are listed at /edits.
if os.environ.get('NOPLS'):PL={}
EDITS=[];ROWS=[10**9];SMART={k for k,(n,l) in PL.items() if n=='Recently Played'}
def listed(k):n,l=PL[k];return dict(ratingKey=str(k),title=n,smart=k in SMART,leafCount=len(l),addedAt=1600000000+int(k)*7919%90000000)
CO={}
for c in R['cols']:CO.setdefault(c['cid'],(c['title'],[]))[1].append(c['a'])
VW={};VN={(v['artist'],v['album'],v['title']):v['n'] for v in R['views']}
for v in R['views']:VW[(v['artist'],v['album'],v['title'])]=v['at']
BY={}
for a in R['albums']:BY[a['id']]=a
PLAYS=[];SHOWS=[];ON={};PARTS=[];HOW={};SEEN={}
def seen(t):
    if t['id'] in SEEN:return SEEN[t['id']]
    a=BY.get(t['a']);return VW.get((a['artist'],a['title'],t['title'])) if a else None
LAST={}
for t in R['tracks']:
    if seen(t):LAST[t['a']]=max(LAST.get(t['a'],0),seen(t))
TR={t['id']:t for t in R['tracks']}
def heard(i,at):t=TR[i];SEEN[i]=at;LAST[t['a']]=max(LAST.get(t['a'],0),at)
# Stars, and when they were given. A few songs have five already, from days ago.
STARS={};RATES=[]
for n,i in enumerate(range(40,min(4000,len(R['tracks'])),330) if os.environ.get('STARS')!='0' else []):STARS[R['tracks'][i]['id']]=(10.0,int(time.time())-n*n*86400*2)
def track(t):
    a=BY.get(t['a'],{});return dict(**({'userRating':STARS[t['id']][0],'lastRatedAt':STARS[t['id']][1]} if t['id'] in STARS else {}),ratingKey=str(t['id']),ratingCount=t.get('fans',0),title=t['title'],parentRatingKey=str(t['a']),grandparentTitle=a.get('artist',''),index=t['i'],parentIndex=1,duration=t['d'] or 0,**({'lastViewedAt':seen(t),'viewCount':VN.get((a.get('artist'),a.get('title'),t['title']),1)} if seen(t) else {}),Media=[dict(audioCodec=a.get('codec','flac'),bitrate=1000,Part=[dict(key=f"/library/parts/{t['id']}/1/file.flac",size=os.path.getsize(SONG))])])
def meta(t):
    if t=='8':return [person(i) for i in ANAME]
    if t=='9':return [dict(ratingKey=str(a['id']),title=a['title'],parentTitle=a['artist'],parentRatingKey=AID[a['artist']],year=a['year'] or 0,addedAt=a['added'],**({'originallyAvailableAt':a['date']} if a.get('date') else {}),Genre=[dict(tag=g) for g in a.get('genres',[])],**({'lastViewedAt':LAST[a['id']]} if a['id'] in LAST else {}),**({'thumb':f"/library/metadata/{a['id']}/thumb/1"} if str(a['id']) in ART else {})) for a in R['albums']]
    return [track(t) for t in R['tracks']]
# Real bios, photos and logos, when the artist page's mockup is here. It isn't in git.
M=os.path.join(os.path.dirname(os.path.abspath(__file__)),'../mockups/artist');AID={n:str(900000+i) for i,n in enumerate(AR)};ANAME={v:k for k,v in AID.items()}
try:PEOPLE=json.loads(open(M+'/data.js').read()[9:])['a']
except OSError:PEOPLE={}
def picture(n,k):
    p=PEOPLE.get(n);f=p and f"{M}/img/{p['id']}-{k}";return f if f and os.path.exists(f) else None
def person(i):
    n=ANAME[i];p=PEOPLE.get(n,{});g=lambda l:[dict(tag=x) for x in l];art=p.get('plexart') and picture(n,'b0.jpg')
    return dict(ratingKey=i,title=n,titleSort=AR[n],summary=p.get('bio',''),Genre=g(p.get('genres',[])),Style=g(p.get('styles',[])),Similar=g(p.get('sim',[])),Guid=[dict(id=f'mbid://00000000-0000-0000-0000-000000{i}')],
        **({'thumb':f'/library/metadata/{i}/thumb/1'} if picture(n,'p.jpg') else {}),**({'art':f'/library/metadata/{i}/art/1'} if art else {}))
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
    def do_POST(s):s.rfile.read(int(s.headers.get('Content-Length',0)));s.do_GET()
    def do_PUT(s):s.do_GET()
    def do_DELETE(s):s.do_GET()
    def go(s):
        u=urlparse(s.path);q=parse_qs(u.query)
        if u.path.startswith(('/photo','/library/metadata','/audiodb')):time.sleep(float(os.environ.get('LAG','0')))
        if q.get('type')==['10'] and u.path.endswith('/all'):time.sleep(float(os.environ.get('SLOWALL','0'))*(1+int(q.get('X-Plex-Container-Start',['0'])[0])/4000))
        def j(d):
            for f in('addedAt','lastViewedAt','lastRatedAt','updatedAt'):
                if q.get('sort')==[f+':desc']:d=dict(d,Metadata=sorted(d['Metadata'],key=lambda m:-m.get(f,0)))
            if 'Metadata' in d and 'X-Plex-Container-Start' in q:
                b,n=int(q['X-Plex-Container-Start'][0]),int(q['X-Plex-Container-Size'][0]);d=dict(d,totalSize=len(d['Metadata']),Metadata=d['Metadata'][b:b+n])
            s.out(json.dumps({'MediaContainer':d}).encode(),'application/json')
        loose=u.path.startswith('/library/parts/') or u.path.endswith('/start.mp3')
        # A stand-in for TheAudioDB. It must never be sent the token.
        if u.path.startswith('/audiodb/'):
            if s.headers.get('X-Plex-Token') or 'X-Plex' in u.query or HOW.get('nodb'):return s.out(b'','text/plain',503)
            i=q['i'][0][-6:] if 'i' in q else u.path.split('/')[2];n=ANAME[i];p=PEOPLE.get(n,{});at=f"http://{s.headers['Host']}/audiodb/{i}/"
            if 'i' not in q:return s.out(open(picture(n,u.path.split('/')[3]),'rb').read(),'image/png')
            return s.out(json.dumps({'artists':[dict(strGenre=p.get('kind'),strCountry=p.get('frm'),strArtistLogo=picture(n,'l.png') and at+'l.png',strArtistFanart=picture(n,'b0.jpg') and at+'b0.jpg')] if p else None}).encode(),'application/json')
        # Signing in works at the third asking, or once /do?allow=1 says so.
        if u.path.startswith('/plextv/api/v2/pins'):
            if u.path.endswith('/pins'):HOW['asked']=0;return s.out(json.dumps({'id':7,'code':'test'}).encode(),'application/json',201)
            HOW['asked']=HOW.get('asked',0)+1;return s.out(json.dumps({'id':7,'code':'test','authToken':'test' if HOW.get('allow',HOW['asked']>2) else None}).encode(),'application/json')
        # Somewhere else a song's address can send the app, with moved=1. It should never hear the key.
        if u.path=='/else':HOW['told']=HOW.get('told',0)+(s.headers.get('X-Plex-Token') is not None);return s.out(open(SONG,'rb').read(),'audio/flac')
        if u.path=='/outs':return s.out(json.dumps({'outs':HOW.get('outs',0),'told':HOW.get('told',0)}).encode(),'application/json')
        if u.path not in ('/identity','/rates','/plays','/shows','/parts','/edits','/do') and s.headers.get('X-Plex-Token')!='test' and not (loose and q.get('X-Plex-Token')==['transient-test']):return s.out(b'','text/plain',401)
        if u.path=='/plextv/api/v2/users/signout' and s.command=='DELETE':HOW['outs']=HOW.get('outs',0)+1;return s.out(b'','text/plain',204)
        # A stand-in for plex.tv, with this server and the second one.
        # nopass=1 takes the Plex Pass away, and nosync=1 is a server that doesn't allow downloads.
        if u.path=='/plextv/api/v2/home/users':return s.out(json.dumps({'subscription':not HOW.get('nopass'),'users':[]}).encode(),'application/json')
        if u.path=='/':return j({'allowSync':not HOW.get('nosync')})
        if u.path=='/plextv/api/v2/user':return s.out(json.dumps({'email':'sam@example.com'}).encode(),'application/json')
        # For the first time someone signs in: alone is one library, empty is none, mine is a server of their own that's off, and theirs is someone else's.
        if u.path=='/plextv/api/v2/resources':
            if HOW.get('plexoff'):return s.out(b'','text/plain',503)
            r=lambda i,n,own,url:dict(name=n,clientIdentifier=i,provides='server',owned=own,accessToken='test',connections=[dict(uri=url,local=True,relay=False)])
            if HOW.get('mine') or HOW.get('theirs'):return s.out(json.dumps([r('gone','Home server' if HOW.get('mine') else 'Cabin',bool(HOW.get('mine')),'http://127.0.0.1:1')]).encode(),'application/json')
            return s.out(json.dumps([r('fake','Home server',True,'http://'+s.headers['Host'])]+([] if HOW.get('alone') or HOW.get('empty') else [r('cabin','Cabin',False,'http://127.0.0.1:1' if HOW.get('dark') else os.environ['OTHER'])] if 'OTHER' in os.environ else [])).encode(),'application/json')
        # For the checks: what's on the dashboard, everything that was on it, what was reported as played, plays from another device, and a server that's too busy.
        if u.path=='/rates':return j({'rates':RATES})
        if u.path=='/plays':return j({'plays':PLAYS})
        if u.path=='/shows':return j({'shows':SHOWS,'on':list(ON.values())})
        if u.path=='/do':
            for k in('allow','empty','alone','mine','theirs','plexoff','late','broken','busy','nodb','dark','slow','noparts','nosmall','nopass','nosync','end','moved','nolists'):
                if k in q:HOW[k]=q[k][0]=='1'
            if 'played' in q:heard(int(q['played'][0]),int(q['at'][0]))
            return j({})
        if u.path=='/:/rate':
            if HOW.get('busy'):return s.out(b'','text/plain',503)
            i,r=int(q['key'][0]),float(q['rating'][0])
            if s.command!='PUT' or q['identifier']!=['com.plexapp.plugins.library'] or not(r==-1 or 0<=r<=10):return s.out(b'','text/plain',400)
            if i not in TR:return s.out(b'','text/plain',404)
            RATES.append({'track':str(i),'rating':r})
            if r<0:STARS.pop(i,None)
            else:STARS[i]=(r,int(time.time()))
            return s.out(b'','text/plain')
        if u.path=='/:/timeline':
            if HOW.get('busy'):return s.out(b'','text/plain',503)
            i=int(q['ratingKey'][0])
            if i not in TR:return s.out(b'','text/plain',404)
            if 'offline' not in q:
                # A song on the dashboard. Past nine tenths, the server counts it by itself, once.
                c=s.headers.get('X-Plex-Client-Identifier');at,d,st=int(q['time'][0]),int(q['duration'][0]),q['state'][0]
                if st not in('playing','paused','stopped') or d and at>d:return s.out(b'','text/plain',400)
                was=ON.get(c);was=was if was and was['play']==s.headers.get('X-Plex-Playback-Id') else None;now=dict(track=str(i),play=s.headers.get('X-Plex-Playback-Id'),state=st,at=at,device=s.headers.get('X-Plex-Device'),counted=bool(was and was['counted']))
                if d and at>=d*.9 and not now['counted']:now['counted']=True;t=int(time.time());PLAYS.append({'track':str(i),'at':t,'when':t,'ok':d==TR[i]['d'] and q['key']==[f'/library/metadata/{i}']});heard(i,t)
                SHOWS.append(now)
                if st=='stopped' or HOW.get('end'):ON.pop(c,None)
                else:ON[c]=now
                return j({'terminationCode':2006,'terminationText':'Stopped'} if HOW.get('end') and st!='stopped' else {})
            ok=q['key']==[f'/library/metadata/{i}'] and q['offline']==['1'] and q['state']==['stopped'] and q['time']==q['duration']==[str(TR[i]['d'])]
            PLAYS.append({'track':str(i),'at':int(q['updatedAt'][0]),'when':int(time.time()),'ok':ok});heard(i,int(q['updatedAt'][0]));return j({'playbackState':'complete'})
        if u.path=='/identity':return j({'machineIdentifier':os.environ.get('AS','fake')})
        if u.path=='/security/token':return j({} if os.environ.get('NOKEY') else {'token':'transient-test'})
        if m:=re.match(r'/library/metadata/(9\d{5})$',u.path):return j({'Metadata':[person(m[1])]}) if m[1] in ANAME else s.out(b'','text/plain',404)
        # Every tenth song is one Sonos can't play as it is.
        if m:=re.match(r'/library/metadata/(\d+)$',u.path):return j({'Metadata':[dict(track(TR[int(m[1])]),Media=[dict(audioCodec='flac',Part=[dict(Stream=[dict(streamType=2,samplingRate=96000 if int(m[1])%10==0 else 44100,channels=2)])])])]})
        if u.path.endswith('/start.mp3'):
            # Sent as it's made, so its length isn't known. It needs a song.mp3 beside the song.
            PARTS.append(['small',q['path'][0].split('/')[-1],float(q.get('offset',['0'])[0])])
            f=os.path.join(os.path.dirname(SONG),'song.mp3')
            if HOW.get('nosmall') or not os.path.exists(f):return s.out(b'','text/plain',500)
            b=open(f,'rb').read()[int(float(q.get('offset',['0'])[0])*40000):]
            s.send_response(200);s.send_header('Content-Type','audio/mpeg');s.send_header('Transfer-Encoding','chunked');s.end_headers()
            for i in range(0,len(b),65536):c=b[i:i+65536];s.wfile.write(f'{len(c):x}\r\n'.encode()+c+b'\r\n')
            return s.wfile.write(b'0\r\n\r\n')
        if u.path=='/parts':return s.out(json.dumps(PARTS).encode(),'application/json')
        if u.path=='/library/sections' and HOW.get('empty'):return j({'Directory':[{'key':'1','type':'movie'}]})
        if u.path=='/library/sections':return j({'Directory':[{'key':'1','type':'movie'}]+([] if 'AS' in os.environ or HOW.get('alone') else [{'key':'3','type':'artist','title':'Live recordings'}])+[{'key':'5','type':'artist','title':'Music'}]+[{'key':str(20+i),'type':'artist','title':f'More {i+1}'} for i in range(int(os.environ.get('MORE','0')))]})
        if re.match(r'/(playlists|library/collections)/',u.path) and random.random()<float(os.environ.get('FLAKY','0')):return self.send_error(503)
        if u.path=='/edits':return j({'edits':EDITS,'lists':{n:[i for _,i in l] for n,l in PL.values()}})
        if u.path.startswith('/playlists') and s.command!='GET':
            if HOW.get('busy'):return s.out(b'','text/plain',503)
            if HOW.get('nolists'):return s.out(b'','text/plain',403)
            w=u.path.split('/')[2:];k=int(w[0]) if w else max(PL,default=700000)+1;EDITS.append([s.command,u.path,q.get('title',[None])[0]])
            if 'uri' in q:
                m=re.match(r'server://([^/]+)/com\.plexapp\.plugins\.library/library/metadata/([\d,]+)$',q['uri'][0])
                if not m or m[1]!=os.environ.get('AS','fake'):return s.out(b'','text/plain',400)
                new=[int(i) for i in m[2].split(',')]
            if not w and s.command=='POST' and q['type']==['audio'] and q['smart']==['0']:PL[k]=[q['title'][0],[]]
            if k not in PL:return s.out(b'','text/plain',404)
            if k in SMART:return s.out(b'','text/plain',400)
            l=PL[k][1];at=lambda n:next(i for i,x in enumerate(l) if x[0]==int(n))
            if 'uri' in q:
                for i in new:ROWS[0]+=1;l.append([ROWS[0],i])
            elif w[-1]=='move':x=l.pop(at(w[2]));l.insert(at(q['after'][0])+1 if 'after' in q else 0,x)
            elif s.command=='DELETE' and len(w)==3:l.pop(at(w[2]))
            elif s.command=='DELETE' and len(w)==1:PL.pop(k);return s.out(b'','text/plain',204)
            elif 'title' in q:PL[k][0]=q['title'][0]
            return j({'Metadata':[listed(k)]})
        if u.path=='/playlists':return j({'Metadata':[listed(k) for k in PL]+[dict(ratingKey='0',title='Empty',leafCount=0)]})
        if m:=re.match(r'/playlists/(\d+)$',u.path):return j({'Metadata':[listed(int(m[1]))]}) if int(m[1]) in PL else s.out(b'','text/plain',404)
        if m:=re.match(r'/playlists/(\d+)/items',u.path):return j({'Metadata':[dict(track(TR[i]),playlistItemID=n) for n,i in PL.get(int(m[1]),('',[]))[1] if i in TR]})
        if u.path=='/library/sections/5/collections':return j({'Metadata':[dict(ratingKey=str(k),title=n,addedAt=1600000000+int(k)*7919%90000000) for k,(n,l) in CO.items()]})
        if m:=re.match(r'/library/collections/(\d+)/children',u.path):return j({'Metadata':[dict(ratingKey=str(i),title='') for i in CO[int(m[1])][1]]})
        if u.path.endswith('/all') and q.get('X-Plex-Container-Size')==['0']:return j({'totalSize':13 if '/3/' in u.path else len(R['albums'])})
        if u.path=='/library/sections/3/collections':return j({'Metadata':[]})
        if u.path=='/library/sections/3/all':
            few={str(a['id']) for a in R['albums'][:13]};k={'9':'ratingKey','10':'parentRatingKey'}.get(q['type'][0]);return j({'Metadata':[m for m in meta(q['type'][0]) if not k or m[k] in few]})
        # A library that takes a while, or can't be had. The few albums for its pile still can.
        if u.path=='/library/sections/5/all' and q.get('X-Plex-Container-Size',[''])[0] not in ('0','9','60'):
            if HOW.get('broken'):return s.out(b'','text/plain',500)
            if HOW.get('late'):time.sleep(4)
        if u.path=='/library/sections/5/all':return j({'Metadata':[dict(m,updatedAt=1700000000) for m in meta(q['type'][0])]})
        if m:=re.match(r'/library/metadata/(\d+)/nearest$',u.path):
            if HOW.get('busy'):return s.out(b'','text/plain',503)
            if int(m[1]) in TR:
                t=TR[int(m[1])];g=set(BY[t['a']].get('genres',[]));r=random.Random(t['id'])
                near=sorted((x for x in R['tracks'] if x is not t),key=lambda x:(-len(g&set(BY.get(x['a'],{}).get('genres',[]))),r.random()))
                return j({'Metadata':[track(x) for x in near[:int(q['limit'][0])]]})
            a=BY[int(m[1])];g=set(a.get('genres',[]))
            near=sorted(R['albums'],key=lambda b:(b is not a,b['artist']!=a['artist'],-len(g&set(b.get('genres',[]))),random.Random(b['id']*7+a['id']).random()))
            return j({'Metadata':[dict(ratingKey=str(b['id']),title=b['title']) for b in near[:int(q['limit'][0])]]})
        if u.path=='/photo/:/transcode':
            i,k=q['url'][0].split('/')[3:5]
            if i in ANAME:return s.out(open(os.environ.get('ART') if k=='art' and os.environ.get('ART') else picture(ANAME[i],'b0.jpg' if k=='art' else 'p.jpg'),'rb').read(),'image/jpeg')
            return s.out(open(f"{S if int(q['width'][0])<=320 else L}/{PIC.get(int(i),i)}.jpg",'rb').read(),'image/jpeg')
        if u.path.startswith('/library/parts/'):
            b=open(SONG,'rb').read();m=re.match(r'bytes=(\d+)-(\d*)',s.headers.get('Range',''))
            PARTS.append(['part',u.path.split('/')[3],s.headers.get('Range')])
            if HOW.get('moved'):return s.out(b'','text/plain',302,{'Location':f"http://localhost:{s.headers['Host'].split(':')[1]}/else"})
            if HOW.get('noparts'):return s.out(b'','text/plain',404)
            # Slow enough to watch a download.
            if HOW.get('slow') and not m:
                s.send_response(200);s.send_header('Content-Type','audio/flac');s.send_header('Content-Length',str(len(b)));s.end_headers()
                for i in range(0,len(b),len(b)//20+1):s.wfile.write(b[i:i+len(b)//20+1]);s.wfile.flush();time.sleep(.12)
                return
            if not m:return s.out(b,'audio/flac',extra={'Accept-Ranges':'bytes'})
            a=int(m[1]);z=min(int(m[2] or len(b)-1),len(b)-1);return s.out(b[a:z+1],'audio/flac',206,{'Accept-Ranges':'bytes','Content-Range':f'bytes {a}-{z}/{len(b)}'})
        s.out(b'','text/plain',404)
print('ready',flush=True);ThreadingHTTPServer.request_queue_size=128;ThreadingHTTPServer(('127.0.0.1',int(os.environ.get('PORT','32499'))),H).serve_forever()
