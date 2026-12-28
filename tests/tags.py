# The tag editor on every format: the sound stays bit for bit, other tags and pictures stay, cuts follow the file.
import http.server,json,os,shutil,struct,subprocess,sys,threading,time,urllib.request,urllib.parse
arch,port,A=sys.argv[1:4]; W=f"{A}/tags-{arch}"; F=W+"/in"; shutil.rmtree(W,ignore_errors=True); os.makedirs(F+"/album"); HERE=os.path.dirname(os.path.abspath(__file__))
def ff(*a): subprocess.run(["ffmpeg","-v","error","-y","-nostdin",*a],check=True)
ff("-f","lavfi","-i","color=red:s=64x64:d=1","-frames:v","1",W+"/c.jpg"); ff("-t","20","-i",A+"/parts/s1.wav","-ac","1",W+"/s.wav")
M=["-metadata","title=Old","-metadata","artist=Òld Band","-metadata","album=Old LP","-metadata","genre=Rock","-metadata","comment=keep me","-metadata","track=3/9"]; art=["-i",W+"/c.jpg","-map","0:a","-map","1:v","-disposition:v","attached_pic"]
src=["-i",W+"/s.wav"]
ff(*src,*art,*M,"-id3v2_version","3","-write_id3v1","1",F+"/v3.mp3"); ff(*src,*art,*M,"-id3v2_version","4",F+"/v4.mp3"); ff(*src,"-map_metadata","-1","-id3v2_version","0","-write_xing","0",F+"/bare.mp3")
ff(*src,*art,*M,"-c:v","copy",F+"/end.m4a"); ff(*src,*art,*M,"-c:v","copy","-movflags","+faststart",F+"/start.m4a"); ff(*src,"-map_metadata","-1","-fflags","+bitexact","-c:a","alac",F+"/bare.m4a")
ff(*src,*art,*M,"-c:v","copy",F+"/a.flac"); ff(*src,*M,F+"/a.wav"); ff(*src,"-c:a","pcm_s24le","-map_metadata","-1","-fflags","+bitexact",F+"/bare.wav"); ff(*src,*M,"-write_id3v2","1",F+"/a.aiff"); ff(*src,F+"/a.caf")
# ID3 2.2, and 2.3 with "unsynchronised" bytes, written by hand.
raw=open(F+"/bare.mp3","rb").read(); ss=lambda n:bytes(n>>s&127 for s in(21,14,7,0))
b=b"".join(i+len(t).to_bytes(3,"big")+t for i,t in((b"TT2",b"\0Old"),(b"TCO",b"\0Rock"))); open(F+"/v2.mp3","wb").write(b"ID3\2\0\0"+ss(len(b)+50)+b+bytes(50)+raw)
b=b"".join(i+struct.pack(">I",len(t))+b"\0\0"+t for i,t in((b"TIT2",b"\1\xff\xfeO\0l\0d\0"),(b"TCON",b"\0Rock"),(b"PRIV",b"x\0\xff\0\xff\xe0"))).replace(b"\xff\0",b"\xff\0\0").replace(b"\xff\xe0",b"\xff\0\xe0").replace(b"\xff\xfe",b"\xff\0\xfe"); open(F+"/unsync.mp3","wb").write(b"ID3\3\0\x80"+ss(len(b))+b+raw)
open(F+"/broken.m4a","wb").write(open(F+"/end.m4a","rb").read()[:-300])
# A record: names without meaning, in the wrong order, 1.5% off, and one file that isn't on it.
L=[31,38,26,45]; ID="00000000-0000-4000-8000-000000000001"
for n,d in (("x1",45.6),("x2",26.3),("x3",38.5),("x4",31.4),("x5",12)): ff("-f","lavfi","-i",f"sine=300:d={d}",F+f"/album/{n}.flac")
credit=[{"name":"Vari"}]
G="00000000-0000-4000-8000-0000000000aa"; heard=[]; fronts=[]
def rel(n,title,pos,of,year,artist="Vari",media=1): return {"id":ID[:-1]+str(n),"title":title,"country":"IT","date":{"year":year},"artists":[{"name":artist}],"medium_count":media,"track_count":of,"mediums":[{"position":1,"format":"CD","track_count":of,"tracks":[{"position":pos,"title":f"Vero {pos}","artists":[{"name":"Uno","joinphrase":" & "},{"name":"Due"}]}]}]}
def rec(pos,score=.95): return {"id":"x","score":score,"recordings":[{"id":"r","title":f"Vero {pos}","artists":[{"name":"Uno"}],"releasegroups":[
    {"id":ID[:-1]+"b"+"","type":"Album","secondarytypes":["Compilation"],"title":f"Hits {pos}","releases":[rel(5+pos-1,f"Hits {pos}",9,20,1970,"Various Artists")]},{"id":G,"type":"Album","title":"Il Vero LP","releases":[rel(4,"Il Vero LP",pos,4,1981),rel(3,"Il Vero LP",pos,4,1977,media=2)]}]}]}
KNOWN={46:[rec(1)],26:[rec(2)],39:[rec(3,.6)],31:[{"id":"y","score":.9,"recordings":[{"id":"q","title":"Senza disco","artists":[{"name":"Solo"}]},{"id":"z"}]},{"id":"w","score":.2,"recordings":[{"id":"n","title":"No"}]}]}
class H(http.server.BaseHTTPRequestHandler):
    def say(s,code,o,kind="application/json"):
        o=o if isinstance(o,bytes) else json.dumps(o).encode(); s.send_response(code); s.send_header("Content-Type",kind); s.end_headers(); s.wfile.write(o)
    def do_POST(s):
        q=urllib.parse.parse_qs(s.rfile.read(int(s.headers["Content-Length"])).decode()); heard.append((time.time(),s.path,dict(s.headers),q)); k=s.headers.get("Acoustid-App-Key"); u=s.headers.get("Acoustid-User-Key")
        if k!="appkey": return s.say(400,{"status":"error","error":{"code":4,"message":"invalid API key"}})
        if u!="me-1": return s.say(400,{"status":"error","error":{"code":6 if u else 21,"message":"user"}})
        if len(heard)==5: return s.say(429,{"status":"error","error":{"code":14,"message":"too many"}})
        d=int(q["duration"][0]); s.say(200,{"status":"ok","results":KNOWN.get(d,[])})
    def do_GET(s):
        if "/front-1200" in s.path:
            fronts.append(s.path)
            if s.path=="/release-group/"+G+"/front-1200": s.send_response(307); s.send_header("Location","/pic.jpg"); s.end_headers(); return
            return s.say(404,{})
        if s.path=="/pic.jpg": return s.say(200,open(W+"/c.jpg","rb").read(),"image/jpeg")
        o=json.dumps({"id":ID,"title":"LP","date":"1977-02","artist-credit":credit,"release-group":{"id":G,"genres":[{"name":"rock","count":1},{"name":"trip hop","count":4}]},"media":[{"tracks":[{"number":f"A{i+1}","title":f"Brano {'abcd'[i]}","length":x*1000,"artist-credit":[{"name":f"Artista {i+1}"}]} for i,x in enumerate(L)]}]}).encode(); s.send_response(200); s.end_headers(); s.wfile.write(o)
    def log_message(s,*a): pass
web=http.server.ThreadingHTTPServer(("127.0.0.1",0),H); threading.Thread(target=web.serve_forever,daemon=True).start()
p=subprocess.Popen(["arch","-"+arch,HERE+"/../"+os.environ.get("OUT","build")+"/AudioManager.app/Contents/MacOS/AudioManager","--headless","--mute","--port",port,"--folder",F,"--store",W+"/store","--window-key","win","--phone-key","pho","--records",f"http://127.0.0.1:{web.server_port}"],stdout=subprocess.PIPE,text=True)
bad=0
def ok(n,c,x=""):
    global bad; bad+=not c; print(arch,"PASS" if c else "FAIL",n,"" if c else str(x)[:900])
def call(x,b=None,key="win"):
    try: return json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/api/"+x,data=None if b is None else json.dumps(b).encode(),headers={"X-Key":key}),timeout=30))
    except urllib.error.HTTPError as e: return {**json.load(e),"code":e.code}
def wait(s,*steps):
    e=time.time()+30
    while s.get("step") in steps and not s.get("error") and time.time()<e: time.sleep(.05); s=call("tags/status",{})
    return s
def save(files): return wait(call("tags/save",{"files":files}),"saving")
def lib():
    time.sleep(.1); e=time.time()+20
    while ((s:=call("state"))["scanning"] or not s["libraryRev"]) and time.time()<e: time.sleep(.05)
    return {t["file"]:t for t in call("library")}
def wait2(i):
    e=time.time()+20
    while call("split/status",{"id":i}).get("step")!="ready" and time.time()<e: time.sleep(.05)
    return (call("split/data",{"id":i}).get("saved") or {}).get("songs")
def look(): return {x["file"]:x for x in wait(call("tags/open",{"ids":[t["id"] for t in T.values()]}),"reading")["files"]}
def sound(f): return subprocess.run(["ffmpeg","-v","error","-nostdin","-i",f,"-map","0:a","-f","md5","-"],capture_output=True,text=True).stdout
def packets(f): return subprocess.run(["ffmpeg","-v","error","-nostdin","-i",f,"-map","0:a","-c","copy","-f","md5","-"],capture_output=True,text=True).stdout
def probe(f):
    j=json.loads(subprocess.check_output(["ffprobe","-v","error","-show_format","-show_streams","-of","json",f])); g={k.lower():v for k,v in j["format"].get("tags",{}).items()}
    return g,any(s["codec_type"]=="video" for s in j["streams"])
try:
    p.stdout.readline(); T=lib(); names=[n for n in T if n[0]!="x"]; opened=look()
    ok("files of several folders",set(opened)==set(T),opened.keys()); good=[n for n in names if not n.startswith("broken") and n!="a.caf"]
    want={"title":"Old","artist":"Òld Band","album":"Old LP","track":"3/9","genre":"Rock","comment":"keep me"}
    for n in ("v3.mp3","v4.mp3","end.m4a","start.m4a","a.flac","a.wav","a.aiff"): ok("reads "+n,all(opened[n]["tags"].get(k)==v or n=="a.wav" and k=="track" for k,v in want.items()),opened[n])
    ok("reads old tags",opened["v2.mp3"]["tags"].get("title")=="Old" and opened["unsync.mp3"]["tags"].get("title")=="Old",(opened["v2.mp3"],opened["unsync.mp3"]))
    for n in good+["a.caf"]:
        j=[x for x in json.loads(subprocess.check_output(["ffprobe","-v","error","-show_streams","-of","json",F+"/"+n]))["streams"] if x["codec_type"]=="audio"][0]; size=sum(int(x) for x in subprocess.check_output(["ffprobe","-v","error","-select_streams","a:0","-show_entries","packet=size","-of","csv=p=0",F+"/"+n],text=True).replace(",","").split()); kbps=size*8/float(j["duration"])/1000; q=T[n]["quality"]; e=n.split(".")[-1]
        ok(n+" format and data rate",q["format"]==({"m4a":"ALAC" if j["codec_name"]=="alac" else "AAC"}.get(e) or e.upper()) and abs(q["kbps"]-kbps)<=max(2,kbps*.02) and q["hz"]==int(j["sample_rate"]) and q["bits"]==(0 if j["codec_name"] in("mp3","aac") else 24 if n=="bare.wav" else 16) and opened[n]["quality"]==q,(q,j["codec_name"],round(kbps,1),j["sample_rate"]))
    ok("says what it can't change",all(opened[n].get("problem") for n in names if n not in good) and not any(opened[n].get("problem") for n in good),opened)
    before={n:(sound(F+"/"+n),packets(F+"/"+n),probe(F+"/"+n)) for n in good}; i=T["a.wav"]["id"]; call("split/add",{"paths":[F+"/a.wav"]})
    call("split/open",{"id":i}); call("split/save",{"id":i,"songs":[{"start":1,"end":9,"title":"Cut","include":True}],"artist":"","album":""})
    before["unsync.mp3"][2][0].update(genre="Rock",**{"id3v2_priv.x":"\\xff\\x00\\xff\\xe0"})   # as written above: ffprobe misreads this kind of tag
    new={"title":"Più nuovo – 新","artist":"Nuova","album":"Disco","albumArtist":"Vari","year":"1977","track":"7/11"}
    s=save([{"id":T[n]["id"],"tags":new} for n in good]); ok("saves",s["step"]=="saved" and s["done"]==len(good) and not s["problems"],s)
    T2=lib(); again={k:x["tags"] for k,x in look().items()}
    for n in good:
        g,pic=probe(F+"/"+n); a=before[n]
        ok(n+" sound identical",a[0] and a[0]==sound(F+"/"+n) and a[1]==packets(F+"/"+n)); ok(n+" reads back",{k:v for k,v in again[n].items() if k not in("genre","comment")}==new,again[n])
        ok(n+" for other programs",g.get("title")==new["title"] and g.get("artist")=="Nuova" and g.get("album")=="Disco" and g.get("track","").split("/")[0]=="7" and "1977" in (g.get("date"),g.get("tyer")),g)
        ok(n+" keeps the rest",pic==a[2][1] and all(g.get(k)==a[2][0].get(k) for k in ("genre","comment","id3v2_priv.x")),(g,a[2]))
        ok(n+" in the library",T2[n]["title"]==new["title"] and T2[n]["album"]=="Disco",T2[n])
    ok("cuts follow the file",len((call("split/data",{"id":i}).get("saved") or {}).get("songs",[]))==1,call("split/data",{"id":i}).get("saved"))
    save([{"id":T[n]["id"],"tags":{"album":"","title":"Short"}} for n in good]); again={k:x["tags"] for k,x in look().items()}
    ok("again: one emptied, others left",all({k:v for k,v in again[n].items() if k not in("genre","comment")}=={k:v for k,v in {**new,"title":"Short"}.items() if k!="album"} for n in good),again); ok("sound still identical",all(before[n][0]==sound(F+"/"+n) for n in good))
    # More fields, and covers: a new one everywhere, then the earlier ones back.
    more={"disc":"2/3","genre":"Prog – Italiano","composer":"Bach, J. S.","comment":"due\nrighe – è"}; ff("-f","lavfi","-i","color=blue:s=300x300:d=1","-frames:v","1",W+"/new.jpg"); ff("-f","lavfi","-i","color=green:s=40x40:d=1","-frames:v","1",W+"/new.png")
    was=look(); ok("reads covers",all((was[n]["cover"]!="")==before[n][2][1] for n in good),{n:was[n]["cover"] for n in good})
    def art(f): return subprocess.run(["ffmpeg","-v","error","-nostdin","-i",f,"-map","0:v","-c","copy","-f","image2pipe","-"],capture_output=True).stdout
    first={n:art(F+"/"+n) for n in good}
    c=call("tags/cover/choose",{"path":W+"/new.jpg"})["cover"]; g=call("tags/cover/choose",{"path":W+"/new.png"})["cover"]; ok("only pictures",call("tags/cover/choose",{"path":F+"/a.wav"}).get("code")==400)
    s=save([{"id":T[n]["id"],"tags":more,"cover":c} for n in good]); ok("saves more fields and a cover",s["step"]=="saved" and s["done"]==len(good) and not s["problems"],s); full=look()
    for n in good:
        ok(n+" more fields",all(full[n]["tags"].get(k)==v for k,v in more.items()) and full[n]["tags"].get("title")=="Short" and full[n]["cover"]==c,full[n]); q,pic=probe(F+"/"+n)
        ok(n+" more, for other programs",q.get("genre")==more["genre"] and (n in("a.wav","bare.wav","v2.mp3") or q.get("composer")==more["composer"] and q.get("disc","").split("/")[0]=="2") and (n.endswith("wav") or art(F+"/"+n)==open(W+"/new.jpg","rb").read()),(q,len(art(F+"/"+n))))
        ok(n+" sound identical again",before[n][0]==sound(F+"/"+n) and before[n][1]==packets(F+"/"+n))
    s=save([{"id":T[n]["id"],"tags":{},"cover":was[n]["cover"]} for n in good]); back=look(); ok("earlier covers put back",not s["problems"] and all(back[n]["cover"]==was[n]["cover"] and (not was[n]["cover"] or n.endswith("wav") or first[n] and art(F+"/"+n)==first[n]) for n in good),(s,{n:(back[n]["cover"],was[n]["cover"]) for n in good}))
    save([{"id":T[n]["id"],"tags":{},"cover":g} for n in good]); x=look(); ok("PNG covers",all(x[n]["cover"]==g for n in good)); save([{"id":T[n]["id"],"tags":{},"cover":""} for n in good]); x=look(); ok("covers removed, the rest stays",all(x[n]["cover"]=="" and x[n]["tags"]==full[n]["tags"] for n in good),x); ok("and the sound",all(before[n][0]==sound(F+"/"+n) for n in good))
    call("tags/close",{}); ok("closed: no more earlier covers",call("tags/save",{"files":[{"id":T["a.flac"]["id"],"tags":{},"cover":was["a.flac"]["cover"]}]}).get("code")==400)
    # New names: never over another file, also when two files swap names.
    h={n:open(F+"/"+n,"rb").read() for n in ("v3.mp3","v4.mp3","v2.mp3","bare.mp3")}; r=lambda **k:call("tags/rename",{"files":[{"id":T[a.replace("_",".")]["id"],"name":b} for a,b in k.items()]})
    s=r(v3_mp3="v4"); ok("never replaces a file",len(s["problems"])==1 and not s["files"] and open(F+"/v4.mp3","rb").read()==h["v4.mp3"],s)
    s=r(v3_mp3="v4",v4_mp3="Più: nuovo/è"); ok("one makes room for the other",len(s["files"])==2 and open(F+"/v4.mp3","rb").read()==h["v3.mp3"] and open(F+"/Più- nuovo-è.mp3","rb").read()==h["v4.mp3"],s)
    s=r(v2_mp3="V2"); ok("only capitals",s["files"] and "V2.mp3" in os.listdir(F) and open(F+"/V2.mp3","rb").read()==h["v2.mp3"],s); s=r(bare_mp3="..."); ok("empty name refused",len(s["problems"])==1 and os.path.exists(F+"/bare.mp3"),s)
    call("player",{"action":"playList","ids":[T["a.flac"]["id"]]}); r(a_flac="a due"); s=call("state"); ok("playing goes on under the new name",s["playing"] and s["track"]["file"]=="a due.flac" and len(call("queue"))==1,s); call("player",{"action":"clear"})
    ok("known by the earlier id too",save([{"id":T["a.flac"]["id"],"tags":{"title":"Due"}}]).get("done")==1 and lib()["a due.flac"]["title"]=="Due"); call("tags/rename",{"files":[{"id":T["a.flac"]["id"],"name":"a"}]}); lib()
    r2=[x["track"]["file"] for x in call("split/list",{})]; call("tags/rename",{"files":[{"id":i,"name":"b"}]}); ok("the Split list follows",r2==["a.wav"] and [x["track"]["file"] for x in call("split/list",{})]==["b.wav"],call("split/list",{})); ok("cuts too",os.path.exists(F+"/b.wav") and len((call("split/open",{"id":i}) and wait2(i)) or [])==1)
    # Recognising by sound, and covers from the archive.
    X=lib(); xs=[X[f"x{i}.flac"]["id"] for i in range(1,6)]; go=lambda ids=xs:wait(call("tags/recognise",{"ids":ids}),"listening"); before_x={f:open(F+f"/album/{f}.flac","rb").read() for f in("x1","x2")}
    ok("no key: asks",call("tags/recognise",{"ids":xs}).get("code")==400 and call("tags/keys",{})=={"app":False,"user":False,"builtIn":False} and not heard)
    call("tags/keys",{"app":"nope"}); s=go(); ok("wrong application key",s.get("need")=="app" and s.get("error"),s)
    call("tags/keys",{"app":" appkey\n"}); s=go(); ok("personal key needed",s.get("need")=="user",s); call("tags/keys",{"user":"bad"}); s=go(); ok("personal key refused",s.get("need")=="user",s)
    k=call("tags/keys",{"user":"me-1"}); ok("keys are kept, not shown",k=={"app":True,"user":True,"builtIn":False},k); n=len(heard); s=go(); h=s.get("heard") or {}; b=[(h.get(i) or [{}])[0] for i in xs]
    ok("recognised",s["step"]=="heard" and [x.get("title") for x in b]==["Vero 1","Vero 2","Vero 3","Senza disco",None],s)
    ok("one record for all, the earliest edition",all(x["album"]=="Il Vero LP" and x["year"]=="1977" and x["albumArtist"]=="Vari" and x["artist"]=="Uno & Due" and x["track"]==f"{i+1}/4" and x["disc"]=="1/2" and x["group"]==G for i,x in enumerate(b[:3])),b)
    ok("others to choose from",[x["album"] for x in h[xs[0]]]==["Il Vero LP","Il Vero LP","Hits 1"] and b[3]["album"]=="" and len(h[xs[3]])==1 and b[2]["score"]==.6,h[xs[0]])
    q=heard[n:]; ok("only fingerprint and length are sent",all(set(x[3])=={"format","meta","duration","fingerprint"} and x[1]=="/v2/lookup" and x[2]["User-Agent"]=="AudioManager" for x in q),q[0][2:]); ok("asks again when busy, never fast",len(q)==6 and all(b[0]-a[0]>.36 for a,b in zip(q,q[1:])) and max(b[0]-a[0] for a,b in zip(q,q[1:]))>.95,[x[0]-q[0][0] for x in q])
    many=call("tags/recognise",{"ids":xs*61}); ok("not too many",many.get("code")==400); ok("phone can't",call("tags/recognise",{"ids":xs},"pho")["code"]==403 and call("tags/keys",{},"pho")["code"]==403)
    call("tags/recognise",{"ids":xs}); time.sleep(.3); call("tags/stop",{}); n=len(heard); time.sleep(1.2); ok("stops",len(heard)<=n+1 and call("tags/status",{})["step"]=="",(n,len(heard)))
    s=wait(call("tags/cover/find",{"releases":[{"release":ID,"group":G},{"release":ID[:-1]+"9"}]}),"fetching"); c=(s.get("covers") or {}).get(ID); ok("cover, from the record when the edition has none",s["step"]=="fetched" and list(s["covers"])==[ID] and fronts==["/release/"+ID+"/front-1200","/release-group/"+G+"/front-1200","/release/"+ID[:-1]+"9/front-1200"],(s,fronts))
    ok("nothing written yet",all(open(F+f"/album/{f}.flac","rb").read()==v for f,v in before_x.items())); s=save([{"id":xs[4],"tags":{},"cover":c}]); ok("found cover saved",not s["problems"] and art(F+"/album/x5.flac")==open(W+"/c.jpg","rb").read(),s)
    ok("nothing left behind",not [f for f in os.listdir(F) if f.startswith(".")],os.listdir(F))
    h=open(F+"/broken.m4a","rb").read(); s=save([{"id":T["broken.m4a"]["id"],"tags":new}]); ok("damaged file refused, untouched",len(s.get("problems",[]))==1 and h==open(F+"/broken.m4a","rb").read(),s)
    ok("bad values refused",all(call("tags/save",{"files":[{"id":i,"tags":t}]}).get("code")==400 for t in ({"year":"77"},{"track":"A1"},{"disc":"x"})))
    X=[T[f"x{k}.flac"] for k in range(1,6)]; s=wait(call("tags/edition",{"edition":ID,"files":[{"id":t["id"],"title":t["title"],"track":"","duration":t["duration"]} for t in X]}),"looking"); r=s.get("release") or {}
    ok("matched by length",[r.get("match",{}).get(t["id"]) for t in X]==[3,2,1,0,None],r); ok("artists of the tracks",r and (r["artist"],r["year"],r["tracks"][1]["artist"],r["tracks"][1]["label"])==("Vari","1977","Artista 2","A2"),r)
    s=wait(call("tags/edition",{"edition":ID,"files":[{"id":"a","title":"brano C (live)","track":"","duration":99},{"id":"b","title":"?","track":"2","duration":38}]}),"looking"); ok("matched by title",s["release"]["match"]=={"a":2,"b":1},s)
    ok("phone can't edit",call("tags/save",{"files":[]},"pho").get("code")==403)
finally: p.terminate(); p.wait(5)
print(arch,"failures:",bad); sys.exit(bad>0)
