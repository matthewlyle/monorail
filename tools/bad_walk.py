"""Takes an app for a walk with a bad connection, and fails if the music does worse than it should.
python3 tools/bad_walk.py iphone <simulator> <server's port> [walk…], or android <emulator> <server's port> [walk…]

It needs a test build on the device and `tools/fake_plex.py` on that port, with songs of about 100 seconds. What it goes by is the app's own playback log.
"""
import json,os,pathlib,re,subprocess,sys,tempfile,time,urllib.request
HERE=pathlib.Path(__file__).parent;KIND,DEVICE,SERVER=sys.argv[1:4];LINE=int(os.environ.get('LINE','32661'));ALBUM=os.environ.get('ALBUM','51446');OTHER=os.environ.get('OTHER','51447')
# What to start on, what happens when, how long it lasts, and the most seconds: before the first sound, of silence after that. Every walk stays on its first song, but for one.
WALKS={
    'weak':('mobile','rate=60',[(0,'play')],45,6,0),
    'break':('mobile','rate=60',[(0,'play'),(20,'line dead=1'),(23,'line dead=0')],45,6,6),
    'leaving':('wifi','rate=250',[(0,'play'),(12,'line dead=1'),(13,'net none'),(16,'net mobile'),(16,'line dead=0')],45,4,8),
    'tunnel':('mobile','rate=60',[(0,'play'),(12,'line dead=1'),(12,'net none'),(32,'line dead=0'),(32,'net mobile')],50,6,24),
    'stall':('mobile','rate=60',[(0,'play'),(20,'line stall=1'),(28,'line stall=0')],45,6,12),
    'wifi drops':('wifi','rate=250',[(0,'play'),(12,'line dead=1'),(26,'line dead=0')],45,4,13),
    'downloads':('wifi','rate=140',[(0,'play'),(6,'keep')],50,4,0),
    'next song':('mobile','rate=60',[(0,'play'),(3,'away'),(4,'seek 80')],45,8,0),
    'pocket':('mobile','rate=25',[(0,'play'),(1.5,'away'),(12,'line rate=60')],40,20,5),
    'covers':('mobile','rate=60',[(0,'play'),(8,'covers 40')],45,6,0),
}
def run(*a,**k):return subprocess.run(a,capture_output=True,text=True,**k).stdout.strip()
def line(q):urllib.request.urlopen(f'http://127.0.0.1:{LINE+1}/?{q}',timeout=5).read()
class IPhone:
    app='com.matthewlyle.tinytunes'
    def start(s,net):
        s.tmp=pathlib.Path(run('xcrun','simctl','get_app_container',DEVICE,s.app,'data'))/'tmp';s.dir=pathlib.Path(tempfile.mkdtemp())
        s.tmp.mkdir(exist_ok=True);(s.tmp/'do').unlink(missing_ok=True);s.net(net)
        run('xcrun','simctl','launch','--terminate-running-process',DEVICE,s.app,env=dict(os.environ,SIMCTL_CHILD_TINYTUNES_FOLDER=str(s.dir),SIMCTL_CHILD_TINYTUNES_TEST_SERVER=f'http://127.0.0.1:{LINE}',SIMCTL_CHILD_TINYTUNES_SPEAKERS=''))
    def net(s,n):(s.tmp/'net').write_text(n)
    def do(s,w):(s.tmp/'do').write_text(w)
    def log(s):
        f=s.dir/'playback.jsonl';return f.read_text() if f.exists() else ''
    def away(s):run('xcrun','simctl','launch',DEVICE,'com.apple.Preferences')
    def end(s):run('xcrun','simctl','terminate',DEVICE,s.app)
class Android:
    app='com.matthewlyle.tinytunes.debug';adb=os.path.expanduser('~/Library/Android/sdk/platform-tools/adb')
    def sh(s,*a):return run(s.adb,'-s',DEVICE,'shell',*a)
    def prop(s,k,v):s.sh('setprop',f'debug.tinytunes.{k}',v or '""')
    def start(s,net):
        run(s.adb,'-s',DEVICE,'reverse',f'tcp:{LINE}',f'tcp:{LINE}');s.sh('am','force-stop',s.app)
        # Nothing kept or fetched on an earlier walk.
        s.sh(f"run-as {s.app} sh -c 'rm -rf files/*'")
        s.prop('server',f'http://127.0.0.1:{LINE}');s.prop('do','0');s.net(net);s.sh('am','start','-W','-n',s.app+'/com.matthewlyle.tinytunes.MainActivity')
    def net(s,n):s.prop('net',n)
    def do(s,w):s.prop('do',w)
    def log(s):return s.sh(f"run-as {s.app} sh -c 'cat $(find files -name playback.jsonl)'")
    def away(s):s.sh('input','keyevent','KEYCODE_HOME')
    def end(s):
        s.sh('am','force-stop',s.app)
        for k in('server','do','net'):s.prop(k,'')
def walk(d,name):
    net,q,steps,long,first,most=WALKS[name]
    line('rate=0&stall=0&dead=0');d.start(net);time.sleep(float(os.environ.get('SETTLE','7')));line(q);t=time.time();n=0
    for at,what in steps:
        time.sleep(max(0,t+at-time.time()));k,_,v=what.partition(' ');n+=1
        if k=='line':line(v)
        elif k=='net':d.net(v)
        elif k=='away':d.away()
        else:d.do(f"{n}_"+{'play':f'play_{ALBUM}_0','keep':f'keep_{OTHER}'}.get(k,what.replace(' ','_')))
    time.sleep(max(0,t+long-time.time()));l=sorted((json.loads(x) for x in d.log().splitlines() if x.endswith('}')),key=lambda e:e['at']);d.end()
    began=[e['after'] for e in l if e['what']=='began'];heard=[e for e in l if e['what']=='heard' and e['why']!='jump'];gaps=[round(e['after'],1) for e in heard];last=[e['what'] for e in l if e['what'] in('began','quiet','heard')][-1:]
    wrong=[w for ok,w in((began,'never started'),(not began or max(began)<=first,f'started after more than {first} s'),(len(began)==(2 if name=='next song' else 1),'changed songs' if name!='next song' else "didn't change songs"),(sum(gaps)<=most+.3,f'more than {most} s of silence'),(last!=['quiet'],'still silent at the end')) if not ok]
    print(f"{'FAIL' if wrong else 'ok  '}  {name}: started after {', '.join(f'{x:.1f} s' for x in began) or 'never'}, silences {', '.join(f"{e['after']:.1f} s at {e['second']:.0f}" for e in heard) or 'none'}{'. '+', '.join(wrong) if wrong else ''}",flush=True)
    if wrong:print('\n'.join('        '+json.dumps(e) for e in l),flush=True)
    return not wrong
p=subprocess.Popen([sys.executable,str(HERE/'bad_line.py'),str(LINE),SERVER],stdout=subprocess.DEVNULL)
try:
    for _ in range(50):
        try:line('rate=0');break
        except OSError:time.sleep(.1)
    d=IPhone() if KIND=='iphone' else Android();ok=[walk(d,w) for w in sys.argv[4:] or WALKS]
finally:p.terminate()
sys.exit(0 if all(ok) else 1)
