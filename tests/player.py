import json,subprocess,sys,time,urllib.request,urllib.error,socket
arch,port,folder=sys.argv[1],sys.argv[2],sys.argv[3]
import os
APP=os.path.join(os.path.dirname(os.path.abspath(__file__)),"..",os.environ.get("OUT","build"),"AudioManager.app/Contents/MacOS/AudioManager")
B=f"http://127.0.0.1:{port}"
p=subprocess.Popen(["arch","-"+arch,APP,"--headless","--mute","--port",port,"--folder",folder,"--window-key","win","--phone-key","pho"],stdout=subprocess.PIPE,text=True)
bad=0
def ok(n,c,x=""):
    global bad; bad+=not c; print(arch,"PASS" if c else "FAIL",n,"" if c else x)
def call(path,body=None,key="win"):
    r=urllib.request.Request(B+path,data=None if body is None else json.dumps(body).encode(),headers={"X-Key":key})
    try:
        with urllib.request.urlopen(r,timeout=10) as f: return f.status,json.load(f)
    except urllib.error.HTTPError as e: return e.code,json.load(e)
def P(a,**k): return call("/api/player",{"action":a,**k},"pho")[1]
def st(): return call("/api/state")[1]
def until(f,t=10):
    e=time.time()+t
    while time.time()<e:
        s=st()
        if f(s): return s
        time.sleep(.05)
    return st()
try:
    print(arch,p.stdout.readline().strip())
    until(lambda s:s["libraryRev"]>0 and not s["scanning"],20)
    L=call("/api/library")[1]; ids=[t["id"] for t in L]; T=[t["title"] for t in L]
    ok("library",T==["First Song","Second Song","03","Fourth","05","06-broken"],L)
    ok("tags/duration",L[0]["artist"]=="Test Band" and all(abs(t["duration"]-6)<.2 for t in L[:5]),L)
    for t in L[:5]:
        s=P("playList",ids=[t["id"]]); time.sleep(.4); s=st()
        ok("plays "+t["file"],s["playing"] and s["position"]>.1 and abs(s["duration"]-6)<.2,s)
    P("playList",ids=ids,id=ids[1]); s=P("seek",value=3); ok("seek",abs(s["position"]-3)<.3,s)
    s=P("pause"); a=s["position"]; time.sleep(.3); ok("pause",not st()["playing"] and abs(st()["position"]-a)<.05)
    P("play"); s=P("seek",value=5.7); s=until(lambda s:s["track"]["title"]=="03"); ok("auto next",s["playing"] and s["track"]["title"]=="03",s)
    s=P("previous"); ok("previous",s["track"]["title"]=="Second Song",s)
    P("repeat",value="one"); P("seek",value=5.7); time.sleep(1); s=st(); ok("repeat one",s["track"]["title"]=="Second Song" and s["position"]<2 and s["playing"],s)
    P("repeat",value="off")
    P("enqueue",ids=[ids[4]],next=True); q=call("/api/queue")[1]; ok("play next",q[2]["track"]["title"]=="05",q)
    s=P("shuffle",value=True); q=call("/api/queue")[1]; ok("shuffle keeps current",q[0]["key"]==s["key"] and len(q)==7)
    s=P("shuffle",value=False); q2=call("/api/queue")[1]; ok("unshuffle",[e["track"]["title"] for e in q2]==["First Song","Second Song","05","03","Fourth","05","06-broken"],q2)
    s=P("jump",key=q2[5]["key"]); s=P("next"); ok("broken file: message, no crash",not s["playing"] and s.get("error"),s)
    P("playList",ids=ids[:3]); q=call("/api/queue")[1]; s=P("remove",key=q[0]["key"]); ok("remove current",s["track"]["title"]=="Second Song" and s["playing"],s)
    s=P("volume",value=.3); ok("volume",abs(s["volume"]-.3)<.01)
    ok("no key",call("/api/state",key="x")[0]==401); ok("phone can't manage folders",call("/api/folders",key="pho")[0]==403 and call("/api/folders/remove",{"path":folder},"pho")[0]==403)
    P("playList",ids=ids[:4],id=ids[1]); K=lambda:[e["key"] for e in call("/api/queue")[1]]; k=K(); cur=k[1]
    s=P("move",key=k[3],before=k[0]); ok("move up",K()==[k[3],k[0],k[1],k[2]] and s["key"]==cur and s["playing"],K())
    s=P("move",key=cur); ok("move the playing one last",K()==[k[3],k[0],k[2],cur] and s["key"]==cur,K())
    P("move",key=cur,before=99999); P("move",key=cur,before=cur); ok("bad move: nothing changes",K()==[k[3],k[0],k[2],cur],K())
    P("move",key=cur,before=k[2]); P("seek",value=5.7); s=until(lambda s:s["key"]==k[2]); ok("goes on in the new order",s["key"]==k[2],s)
    P("shuffle",value=True); P("move",key=K()[3],before=K()[0]); P("shuffle",value=False); ok("shuffled moves don't touch the order from before",K()==[k[3],k[0],cur,k[2]],K())
    r=call("/api/remote")[1]; ok("pairing",r.get("url","").endswith("/remote#pho") and r["qr"].startswith("data:image/png"),str(r)[:200])
    ok("bad input",call("/api/player",{"action":"seek"})[0]==400 and call("/api/player",{"action":"nope"})[0]==400)
    try: c=urllib.request.urlopen(B+"/../../etc/passwd").status
    except urllib.error.HTTPError as e: c=e.code
    ok("no other files",c==404)
    k=socket.create_connection(("127.0.0.1",int(port))); k.sendall(b"garbage\r\n\r\n"); ok("garbage",b"400" in k.recv(200)); k.close()
    s=P("clear"); ok("clear",s["queueLength"]==0 and not s["playing"])
finally: p.terminate(); p.wait(5)
print(arch,"failures:",bad); sys.exit(bad>0)
