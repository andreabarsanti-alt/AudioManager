import json,subprocess,sys,time,urllib.request,urllib.error,os,shutil,hashlib,array
arch,port,A=sys.argv[1:4]; W=f"{A}/work-{arch}"; shutil.rmtree(W,ignore_errors=True); shutil.copytree(A+"/Concerts",W+"/Concerts")
APP=os.path.join(os.path.dirname(os.path.abspath(__file__)),"..",os.environ.get("OUT","build"),"AudioManager.app/Contents/MacOS/AudioManager")
B=f"http://127.0.0.1:{port}"; F=W+"/Concerts"
p=subprocess.Popen(["arch","-"+arch,APP,"--headless","--mute","--port",port,"--folder",F,"--store",W+"/store","--window-key","win","--phone-key","pho"],stdout=subprocess.PIPE,text=True)
bad=0
def ok(n,c,x=""):
    global bad; bad+=not c; print(arch,"PASS" if c else "FAIL",n,"" if c else str(x)[:600])
def call(path,body=None,key="win"):
    r=urllib.request.Request(B+path,data=None if body is None else json.dumps(body).encode(),headers={"X-Key":key})
    try:
        with urllib.request.urlopen(r,timeout=20) as f: return f.status,json.load(f)
    except urllib.error.HTTPError as e: return e.code,json.load(e)
def pcm(f,*a): return subprocess.run(["ffmpeg","-v","error","-nostdin","-i",f,*a,"-f","s32le","-"],capture_output=True).stdout
def md(f): return hashlib.md5(open(f,"rb").read()).hexdigest()
def lib():
    e=time.time()+20
    while time.time()<e:
        s=call("/api/state")[1]
        if s["libraryRev"]>0 and not s["scanning"]: break
        time.sleep(.1)
    return call("/api/library")[1]
try:
    p.stdout.readline(); R=lib(); L={t["file"]:t["id"] for t in R}; ok("nothing to split by itself",call("/api/split/list",{})[1]==[] and call("/api/split/open",{"id":L["loud.mp3"]})[0]==400)
    r=call("/api/split/add",{"paths":[F]})[1]; ok("added by hand",{q["id"]:q["track"]["file"] for q in r}=={v:k for k,v in L.items()},r); truth=json.load(open(A+"/truth.json")); before={f:md(F+"/"+f) for f in L}
    for f,key in [("loud.mp3","loud"),("quiet-talk.m4a","talk"),("talk24.wav","talk"),("mono.aiff","loud"),("solid.flac",None)]:
        i=L[f]; t0=time.time(); call("/api/split/open",{"id":i})
        while (s:=call("/api/split/status",{"id":i})[1])["step"]!="ready" and time.time()-t0<60 and not s.get("error"): time.sleep(.1)
        d=call("/api/split/data",{"id":i})[1]; print(arch,f,"measured",round(d["duration"]),"s of audio in",round(time.time()-t0,1),"s")
        got={x:call("/api/split/detect",{"id":i,"sensitivity":x,"minSong":60})[1] for x in (.2,.5,.8)}
        for x,g in got.items():
            r=[[round(q["start"],1),round(q["end"],1)] for q in g]
            if key:
                T=truth[key]; good=len(g)==4 and all(abs(a["start"]-b[0])<2.5 and abs(a["end"]-b[1])<4 for a,b in zip(g,T))
                ok(f"{f} songs at {x}",good,f"got {r} want {[[round(v,1) for v in b] for b in T]}")
            else: ok(f"{f} no forced cuts at {x}",len(g)==1,r)
        songs=[{"start":10.013,"end":31.777,"title":"Più / forte: è","include":True},{"start":40,"end":45,"title":"","include":False},{"start":50.5,"end":72.25,"title":"Two","include":True}]
        for fmt in ("same","m4a"):
            c,s=call("/api/split/export",{"id":i,"songs":songs,"artist":"The Band","album":"Live","format":fmt})
            while s.get("step")=="exporting" and not s.get("error"): time.sleep(.1); s=call("/api/split/status",{"id":i})[1]
            ext={"mp3":"mp3","m4a":"m4a","wav":"wav","aiff":"aiff","flac":"flac"}[f.split(".")[-1]] if fmt=="same" else "m4a"
            want=["01 Più - forte- è."+ext,"02 Two."+ext]
            if fmt=="m4a" and f.endswith("m4a"): want=["01 Più - forte- è (2).m4a","02 Two (2).m4a"]
            ok(f"{f} export {fmt}",s.get("step")=="exported" and s["files"]==want,s)
            if s.get("step")!="exported": continue
            for n,q in zip(s["files"],[songs[0],songs[2]]):
                o=s["folder"]+"/"+n; j=json.loads(subprocess.check_output(["ffprobe","-v","error","-show_format","-show_streams","-of","json",o])); g={k.lower():v for k,v in j["format"].get("tags",{}).items()}
                ok(f"  {n} length, tags",abs(float(j["format"]["duration"])-(q["end"]-q["start"]))<(.2 if ext=="m4a" else .12) and g.get("title")==q["title"] and g.get("artist")=="The Band" and g.get("album")=="Live",(j["format"],))
                e=subprocess.run(["ffmpeg","-v","error","-nostdin","-i",o,"-f","null","-"],capture_output=True,text=True).stderr
                ok("  decodes cleanly",not e or (ext=="mp3" and len(e.splitlines())<3),e)
                if ext in("wav","aiff","flac"):
                    st=j["streams"][0]; r=int(st["sample_rate"]); a,b=int(q["start"]*r),int(q["end"]*r)
                    src=pcm(F+"/"+f)[a*4*st["channels"]:b*4*st["channels"]]; out=pcm(o)
                    ok(f"  sample-exact ({st['codec_name']} {st.get('bits_per_raw_sample') or st['bits_per_sample']} bit)",src==out,(len(src),len(out)))
    after=lib(); time.sleep(.5); after=lib(); x=[t for t in after if t["folder"].endswith(" - songs")]
    ok("exports appear in library with tags",len(x)==20 and all(t["artist"]=="The Band" and t["title"] in("Two","Più / forte: è") for t in x),(len(x),[t for t in x if t["artist"]!="The Band"]))
    ok("originals untouched",all(md(F+"/"+f)==h for f,h in before.items()))
    ok("cuts remembered",len(call("/api/split/data",{"id":L["solid.flac"]})[1]["saved"]["songs"])==3)
    call("/api/split/open",{"id":L["loud.mp3"]}); e=time.time()+20
    while (s:=call("/api/split/status",{"id":L["loud.mp3"]})[1])["step"]!="ready" and time.time()<e: time.sleep(.1)
    ok("reopened after export",s["step"]=="ready",s); i=L["loud.mp3"]
    def loud(o,a,n): x=array.array("i",pcm(o,"-ss",str(a),"-t",str(n),"-ac","1")); return (sum(v*v for v in x)/max(1,len(x)))**.5
    for f in ("loud.mp3","quiet-talk.m4a","talk24.wav","mono.aiff","solid.flac"):
        k=L[f]; call("/api/split/open",{"id":k}); e=time.time()+60
        while (s:=call("/api/split/status",{"id":k})[1])["step"]!="ready" and time.time()<e: time.sleep(.1)
        o=[]
        for fi,fo in ((0,0),(2,4)):
            s=call("/api/split/export",{"id":k,"songs":[{"start":30,"end":50,"title":"Fade","include":True}],"artist":"","album":"","format":"same","fadeIn":fi,"fadeOut":fo})[1]
            while s.get("step")=="exporting" and not s.get("error"): time.sleep(.1); s=call("/api/split/status",{"id":k})[1]
            o.append(s["folder"]+"/"+s["files"][0] if s.get("files") else None)
        r=[loud(o[1],a,.2)/max(1,loud(o[0],a,.2)) for a in (0,.9,1.4,3,10,15,17.9,19,19.75)] if all(o) else []
        ok(f"{f} fades",r and all(abs(x-w)<.09 for x,w in zip(r,(.05,.5,.75,1,1,1,.5,.225,.04))),(s,[round(x,3) for x in r]))
        e=subprocess.run(["ffmpeg","-v","error","-nostdin","-i",o[1],"-f","null","-"],capture_output=True,text=True).stderr if r else "no file"
        ok(f"{f} faded file decodes",not e or (f.endswith("mp3") and len(e.splitlines())<3),e)
    o=F+"/quiet-talk - songs/01 Fade (2).m4a"
    ok("faded M4A is lossless",subprocess.check_output(["ffprobe","-v","error","-show_entries","stream=codec_name","-of","csv=p=0",o],text=True).strip()=="alac")
    x,y=(array.array("i",pcm(f,"-af",f"atrim=start_sample={int(a*44100)}:end_sample={int((a+5)*44100)}")) for f,a in ((F+"/quiet-talk.m4a",35),(o,5)))
    d=max((abs(a-b) for a,b in zip(x,y)),default=2**31)/2**31
    ok("between the fades the sound is the original's",len(x)==len(y)>400000 and d<1e-5,(len(x),len(y),d))
    ok("fades remembered",call("/api/split/data",{"id":L["solid.flac"]})[1]["saved"].get("fadeOut")==4)
    ok("bad fade refused",call("/api/split/export",{"id":L["solid.flac"],"songs":[{"start":5,"end":20,"title":"","include":True}],"artist":"","album":"","fadeIn":-1})[0]==400)
    os.makedirs(W+"/elsewhere"); shutil.copy(F+"/solid.flac",W+"/elsewhere/far.flac"); r=call("/api/split/add",{"paths":[W+"/elsewhere/far.flac"]})[1]; k=r[0]["id"]
    ok("a file outside the library, first in the list",len(r)==6 and r[0]["track"]["file"]=="far.flac" and k not in [t["id"] for t in lib()],r[:1])
    call("/api/player",{"action":"playList","ids":[k]}); time.sleep(.4); s=call("/api/state")[1]; q=call("/api/queue")[1]; ok("it plays",s["playing"] and s["track"]["file"]=="far.flac" and len(q)==1,(s,q)); call("/api/player",{"action":"clear"})
    call("/api/split/open",{"id":k}); e=time.time()+60
    while (s:=call("/api/split/status",{"id":k})[1])["step"]!="ready" and time.time()<e: time.sleep(.1)
    ok("same recording, its cuts come along",((call("/api/split/data",{"id":k})[1].get("saved") or {}).get("songs") or [{}])[0].get("start")==5)
    ok("not twice, not other files",len(call("/api/split/add",{"paths":[W+"/elsewhere/far.flac"]})[1])==6 and call("/api/split/add",{"paths":[A+"/truth.json"]})[0]==400)
    os.rename(W+"/elsewhere/far.flac",W+"/elsewhere/x.flac"); r=call("/api/split/list",{})[1]; ok("missing file stays listed",len(r)==6 and "track" not in r[0],r[0])
    r=call("/api/split/remove",{"id":k})[1]; ok("taken off the list, file kept",len(r)==5 and os.path.exists(W+"/elsewhere/x.flac")); ok("phone can't add",call("/api/split/add",{"paths":[F]},"pho")[0]==403)
    ok("phone can't split",call("/api/split/export",{"id":i},"pho")[0]==403)
    ok("bad times refused",call("/api/split/export",{"id":i,"songs":[{"start":5,"end":2,"title":"","include":True}],"artist":"","album":""})[0]==400)
finally: p.terminate(); p.wait(5)
print(arch,"failures:",bad); sys.exit(bad>0)
