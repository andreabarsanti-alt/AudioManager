# Placing a record's tracks, with a stand-in for MusicBrainz (busy at first, as the real one often is).
import http.server,json,os,random,shutil,subprocess,sys,threading,time,urllib.request
arch,port,A=sys.argv[1:4]; W=f"{A}/vinyl-{arch}"; shutil.rmtree(W,ignore_errors=True); os.makedirs(W+"/in"); HERE=os.path.dirname(os.path.abspath(__file__)); SPEED=1.015
def ff(*a): subprocess.run(["ffmpeg","-v","error","-y","-nostdin",*a],check=True)
# (song, seconds used): s2 is cut before its fade and runs into s3; s4 has a quiet passage.
def side(name,seq):
    args=[];flt=[];t=0;out=[]
    for i,(what,d) in enumerate(seq):
        if what: args+=["-t",str(d),"-i",f"{A}/parts/{what}.wav"]; out.append([t/SPEED,(t+d)/SPEED])
        else: args+=["-f","lavfi","-t",str(d),"-i","anullsrc=r=44100:cl=stereo"]
        flt.append(f"[{i}]"+("volume='if(between(t,30,38),0.12,1)':eval=frame" if what=="s4" else "anull")+f"[a{i}]"); t+=d
    n=len(seq); random.seed(1); clicks="+".join(f"0.3*between(t,{x:.3f},{x+.0004:.4f})" for x in sorted(random.uniform(0,t) for _ in range(40)))
    ff(*args,"-f","lavfi","-i",f"anoisesrc=d={t}:a=0.006:c=pink:r=44100","-f","lavfi","-i",f"aevalsrc='{clicks}':d={t}:s=44100","-filter_complex",
       ";".join(flt)+";"+"".join(f"[a{i}]" for i in range(n))+f"concat=n={n}:v=0:a=1[m];[m][{n}][{n+1}]amix=3:normalize=0,asetrate={int(44100*SPEED)},aresample=44100","-c:a","pcm_s16le",f"{W}/in/{name}.wav")
    return out
a=[(None,6),("s1",90),(None,1.5),("s2",72),("s3",100)]; b=[("s4",80),(None,1.2),("s1",90),(None,8)]
truth={"both":side("both",a+[(None,18)]+b),"sideB":side("sideB",[(None,4)]+b)}
# Listed lengths are a little off, as in real editions.
def track(n,title,s): return {"number":n,"title":title,"length":s and int(s*1000),"recording":{"length":None}}
T=[track("A1","Uno",92),track("A2","Due",71),track("A3","Tre’s",101.5),track("B1","Quattro",79),track("B2","Cinque",91)]
credit=[{"name":"The Band","joinphrase":" & "},{"name":"Guest"}]; ID="00000000-0000-4000-8000-00000000000"; asked=[]
R={ID+"1":T,ID+"2":[{**t,"length":None} for t in T],ID+"3":[track("A1","Wrong",300),track("A2","Lengths",200)]}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(s):
        asked.append((time.time(),s.path,s.headers["User-Agent"])); p=urllib.parse.urlparse(s.path); q=urllib.parse.parse_qs(p.query); i=p.path.rsplit("/",1)[-1]
        if len(asked)<3: code,d=503,{"error":"busy"}
        elif i: code,d=200,{"id":i,"title":"Il Disco","artist-credit":credit,"media":[{"position":1,"format":'12" Vinyl',"tracks":R[i]}]}
        else: code,d=200,{"releases":[] if "nothing" in q["query"][0] else [{"id":ID+"1","title":"Il Disco","date":"1977-02-04","country":"IT","artist-credit":credit,"label-info":[{"label":{"name":"Etichetta"}},{}],"media":[{"format":'12" Vinyl',"track-count":5}]}]}
        o=json.dumps(d).encode(); s.send_response(code); s.end_headers(); s.wfile.write(o)
    def log_message(s,*a): pass
web=http.server.ThreadingHTTPServer(("127.0.0.1",0),H); threading.Thread(target=web.serve_forever,daemon=True).start()
p=subprocess.Popen(["arch","-"+arch,HERE+"/../"+os.environ.get("OUT","build")+"/AudioManager.app/Contents/MacOS/AudioManager","--headless","--mute","--port",port,"--folder",W+"/in","--store",W+"/store","--window-key","win","--phone-key","pho","--records",f"http://127.0.0.1:{web.server_port}"],stdout=subprocess.PIPE,text=True)
bad=0
def ok(n,c,x=""):
    global bad; bad+=not c; print(arch,"PASS" if c else "FAIL",n,"" if c else str(x)[:900])
def call(x,b=None,key="win"):
    try: return json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/api/"+x,data=None if b is None else json.dumps(b).encode(),headers={"X-Key":key}),timeout=30))
    except urllib.error.HTTPError as e: return {**json.load(e),"code":e.code}
def job(what,**b):
    s=call("split/"+what,b); e=time.time()+40
    while s.get("step") in ("searching","placing","measuring","exporting") and not s.get("error") and time.time()<e: time.sleep(.05); s=call("split/status",{"id":b["id"]})
    return s
def times(g): return [[round(q["start"],1),round(q["end"],1)] for q in g]
def close(g,t): return len(g)==len(t) and all(-1.1<b[0]-a["start"]<=1.1 and -.6<a["end"]-b[1]<2.3 for a,b in zip(g,t)) and all(x["end"]<=y["start"] for x,y in zip(g,g[1:]))
try:
    p.stdout.readline()
    while (s:=call("state"))["scanning"] or not s["libraryRev"]: time.sleep(.1)
    L={t["file"]:t["id"] for t in call("library")}
    call("split/add",{"paths":[W+"/in"]})
    for f in ("both","sideB"):
        i=L[f+".wav"]; ok(f+" measured",job("open",id=i)["step"]=="ready")
        if f=="both":
            s=job("record",id=i,record="Il Disco: AND (l'uno)",artist="Band"); e=s.get("editions") or [{}]
            ok("search, after a busy service",e[0].get("artist")=="The Band & Guest" and e[0]["about"]=='1977 · IT · Etichetta · 12" Vinyl · 5 tracks',s)
            q=urllib.parse.parse_qs(urllib.parse.urlparse(asked[-1][1]).query)["query"][0]; ok("only the names are sent",q=="release:(+il +disco +and +l'uno) AND artist:(+band) AND format:*vinyl*" and asked[-1][2]=="AudioManager",(q,asked[-1]))
            ok("no such record",job("record",id=i,record="nothing").get("editions")==[])
        t0=time.time(); s=job("record",id=i,edition=ID+"1"); print(arch,f,"placed in",round(time.time()-t0,1),"s"); r=s.get("placed") or {"songs":[]}
        ok(f+" finds the sides",r.get("side")==("0-1" if f=="both" else "1-1") and r["fits"] and [c["label"] for c in r["choices"]]==["Side A","Whole record","Side B"],{**r,"songs":0})
        if f=="both" and len(r["songs"])==5:
            # No pause at all between the 2nd and the 3rd: only the listed lengths can tell, and they are a little off.
            x,y=r["songs"][1:3]; m=truth[f][1][1]; ok("joined songs",x["end"]==y["start"] and abs(x["end"]-m)<3,(x["end"],m)); x["end"]=y["start"]=m
        ok(f+" cuts",close(r["songs"],truth[f]),(times(r["songs"]),[[round(x,1) for x in t] for t in truth[f]]))
        w=job("record",id=i,edition=ID+"3").get("placed"); ok(f+" says when it doesn't fit",w and not w["fits"],w)
    w=job("record",id=i,edition=ID+"2",cuts=2)["placed"]; ok("no lengths, titles only",not w["timed"] and not w["listed"] and w["side"]=="1-1" and [x["title"] for x in w["songs"]]==["Quattro","Cinque"],w)
    s=job("export",id=i,songs=r["songs"],artist="The Band",album="Il Disco"); ok("numbers of the record",s.get("files")==["04 Quattro.wav","05 Cinque.wav"],s)
    s=job("export",id=i,songs=[{**x,"track":4} for x in r["songs"]],artist="",album=""); ok("doubled numbers aren't used",s.get("files")==["01 Quattro.wav","02 Cinque.wav"],s)
    ok("calm pace",all(y[0]-x[0]>1 for x,y in zip(asked,asked[1:])),asked); ok("phone can't search",call("split/record",{"id":i,"record":"x"},"pho").get("code")==403)
    call("split/record",{"id":i,"record":"stop me"}); call("split/stop",{"id":i}); time.sleep(.6); ok("stops",call("split/status",{"id":i})["step"]=="stopped"); ok("opens again",job("open",id=i)["step"]=="ready")
finally: p.terminate(); p.wait(5)
print(arch,"failures:",bad); sys.exit(bad>0)
