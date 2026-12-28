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
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(s):
        o=json.dumps({"id":ID,"title":"LP","date":"1977-02","artist-credit":credit,"media":[{"tracks":[{"number":f"A{i+1}","title":f"Brano {'abcd'[i]}","length":x*1000,"artist-credit":[{"name":f"Artista {i+1}"}]} for i,x in enumerate(L)]}]}).encode(); s.send_response(200); s.end_headers(); s.wfile.write(o)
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
def sound(f): return subprocess.run(["ffmpeg","-v","error","-nostdin","-i",f,"-map","0:a","-f","md5","-"],capture_output=True,text=True).stdout
def packets(f): return subprocess.run(["ffmpeg","-v","error","-nostdin","-i",f,"-map","0:a","-c","copy","-f","md5","-"],capture_output=True,text=True).stdout
def probe(f):
    j=json.loads(subprocess.check_output(["ffprobe","-v","error","-show_format","-show_streams","-of","json",f])); g={k.lower():v for k,v in j["format"].get("tags",{}).items()}
    return g,any(s["codec_type"]=="video" for s in j["streams"])
try:
    p.stdout.readline(); T=lib(); names=[n for n in T if n[0]!="x"]; opened={x["file"]:x for x in call("tags/open",{"id":T["v3.mp3"]["id"]})}
    ok("one folder at a time",set(opened)==set(names),opened.keys()); good=[n for n in names if not n.startswith("broken") and n!="a.caf"]
    want={"title":"Old","artist":"Òld Band","album":"Old LP","track":"3/9"}
    for n in ("v3.mp3","v4.mp3","end.m4a","start.m4a","a.flac","a.wav","a.aiff"): ok("reads "+n,all(opened[n]["tags"].get(k)==v or n=="a.wav" and k=="track" for k,v in want.items()),opened[n])
    ok("reads old tags",opened["v2.mp3"]["tags"].get("title")=="Old" and opened["unsync.mp3"]["tags"].get("title")=="Old",(opened["v2.mp3"],opened["unsync.mp3"]))
    ok("says what it can't change",all(opened[n].get("problem") for n in names if n not in good) and not any(opened[n].get("problem") for n in good),opened)
    before={n:(sound(F+"/"+n),packets(F+"/"+n),probe(F+"/"+n)) for n in good}; i=T["a.wav"]["id"]
    call("split/open",{"id":i}); call("split/save",{"id":i,"songs":[{"start":1,"end":9,"title":"Cut","include":True}],"artist":"","album":""})
    before["unsync.mp3"][2][0].update(genre="Rock",**{"id3v2_priv.x":"\\xff\\x00\\xff\\xe0"})   # as written above: ffprobe misreads this kind of tag
    new={"title":"Più nuovo – 新","artist":"Nuova","album":"Disco","albumArtist":"Vari","year":"1977","track":"7/11"}
    s=save([{"id":T[n]["id"],"tags":new} for n in good]); ok("saves",s["step"]=="saved" and s["done"]==len(good) and not s["problems"],s)
    T2=lib(); again={x["file"]:x["tags"] for x in call("tags/open",{"id":T["v3.mp3"]["id"]})}
    for n in good:
        g,pic=probe(F+"/"+n); a=before[n]
        ok(n+" sound identical",a[0] and a[0]==sound(F+"/"+n) and a[1]==packets(F+"/"+n)); ok(n+" reads back",again[n]==new,again[n])
        ok(n+" for other programs",g.get("title")==new["title"] and g.get("artist")=="Nuova" and g.get("album")=="Disco" and g.get("track","").split("/")[0]=="7" and "1977" in (g.get("date"),g.get("tyer")),g)
        ok(n+" keeps the rest",pic==a[2][1] and all(g.get(k)==a[2][0].get(k) for k in ("genre","comment","id3v2_priv.x")),(g,a[2]))
        ok(n+" in the library",T2[n]["title"]==new["title"] and T2[n]["album"]=="Disco",T2[n])
    ok("cuts follow the file",len((call("split/data",{"id":i}).get("saved") or {}).get("songs",[]))==1,call("split/data",{"id":i}).get("saved"))
    save([{"id":T[n]["id"],"tags":{"album":"","title":"Short"}} for n in good]); again={x["file"]:x["tags"] for x in call("tags/open",{"id":T["v3.mp3"]["id"]})}
    ok("again: one emptied, others left",all(again[n]=={k:v for k,v in {**new,"title":"Short"}.items() if k!="album"} for n in good),again); ok("sound still identical",all(before[n][0]==sound(F+"/"+n) for n in good))
    ok("nothing left behind",not [f for f in os.listdir(F) if f.startswith(".")],os.listdir(F))
    h=open(F+"/broken.m4a","rb").read(); s=save([{"id":T["broken.m4a"]["id"],"tags":new}]); ok("damaged file refused, untouched",len(s.get("problems",[]))==1 and h==open(F+"/broken.m4a","rb").read(),s)
    ok("bad values refused",all(call("tags/save",{"files":[{"id":i,"tags":t}]}).get("code")==400 for t in ({"year":"77"},{"track":"A1"})))
    X=[T[f"x{k}.flac"] for k in range(1,6)]; s=wait(call("tags/edition",{"edition":ID,"files":[{"id":t["id"],"title":t["title"],"track":"","duration":t["duration"]} for t in X]}),"looking"); r=s.get("release") or {}
    ok("matched by length",[r.get("match",{}).get(t["id"]) for t in X]==[3,2,1,0,None],r); ok("artists of the tracks",r and (r["artist"],r["year"],r["tracks"][1]["artist"],r["tracks"][1]["label"])==("Vari","1977","Artista 2","A2"),r)
    s=wait(call("tags/edition",{"edition":ID,"files":[{"id":"a","title":"brano C (live)","track":"","duration":99},{"id":"b","title":"?","track":"2","duration":38}]}),"looking"); ok("matched by title",s["release"]["match"]=={"a":2,"b":1},s)
    ok("phone can't edit",call("tags/save",{"files":[]},"pho").get("code")==403)
finally: p.terminate(); p.wait(5)
print(arch,"failures:",bad); sys.exit(bad>0)
