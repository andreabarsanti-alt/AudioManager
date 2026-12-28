# Two "Macs" (two data folders, the same recording in different places) syncing through a throwaway repository.
import json,os,shutil,subprocess,sys,time,urllib.request,urllib.error
port,W=int(sys.argv[1]),sys.argv[2]; T=W+"/work-sync"; shutil.rmtree(T,ignore_errors=True); os.makedirs(T)
APP=os.path.join(os.path.dirname(os.path.abspath(__file__)),"..",os.environ.get("OUT","build"),"AudioManager.app/Contents/MacOS/AudioManager")
bad=0
def ok(n,c,x=""):
    global bad; bad+=not c; print("PASS" if c else "FAIL",n,"" if c else str(x)[:500],flush=True)
def git(*a,cwd=T): return subprocess.run(["git","-c","user.name=t","-c","user.email=t@example.invalid",*a],cwd=cwd,capture_output=True,text=True,check=True).stdout
git("init","-q","--bare","-b","audiomanager","r.git"); git("clone","-q","r.git","seed")
open(T+"/seed/.gitattributes","w").write("*.jsonl merge=union\n"); git("add","-A",cwd=T+"/seed"); git("commit","-qm","start",cwd=T+"/seed"); git("push","-q","origin","HEAD:audiomanager",cwd=T+"/seed")
class Mac:
    def __init__(s,n,port,name):
        s.d=f"{T}/data{n}"; s.port=port; git("clone","-q","r.git",s.d); git("config","user.name","t",cwd=s.d); git("config","user.email","t@example.invalid",cwd=s.d)
        os.makedirs(f"{T}/music{n}/{name}"); shutil.copy(W+"/Concerts/loud.mp3",f"{T}/music{n}/{name}/{name}.mp3"); s.folder=f"{T}/music{n}"
        s.p=subprocess.Popen([APP,"--headless","--mute","--port",str(port),"--folder",s.folder,"--data",s.d,"--window-key","win"],stdout=subprocess.PIPE,text=True); s.p.stdout.readline()
        while (q:=s.call("state"))["scanning"] or not q["libraryRev"]: time.sleep(.1)
        s.id=s.call("library")[0]["id"]; s.call("split/add",{"paths":[s.folder]}); s.open()
    def call(s,x,b=None):
        try: return json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{s.port}/api/"+x,data=None if b is None else json.dumps(b).encode(),headers={"X-Key":"win"}),timeout=40))
        except urllib.error.HTTPError as e: return json.load(e)
    def wait(s,k):
        e=time.time()+30
        while (q:=s.call("split/status",{"id":s.id}))["step"]!=k and not q.get("error") and time.time()<e: time.sleep(.1)
        return q
    def open(s): s.call("split/open",{"id":s.id}); s.wait("ready")
    def cuts(s): return (s.call("split/data",{"id":s.id}).get("saved") or {}).get("songs")
    def song(s,t,heard=None): return {"start":14.5,"end":100.25,"title":t,"include":True,**({"heard":heard} if heard else {})}
    def save(s,*songs): return s.call("split/save",{"id":s.id,"artist":"Band","album":"Live","songs":list(songs)})
    def sync(s): return s.call("sync",{})
    def known(s): return sorted(json.loads(l)["title"] for l in open(s.d+"/known-songs.jsonl")) if os.path.exists(s.d+"/known-songs.jsonl") else []
macs=[]
try:
    A=Mac("A",port,"Concert"); macs.append(A); B=Mac("B",port+1,"Copy elsewhere"); macs.append(B)
    A.save(A.song("One")); r=A.sync(); ok("send",r.get("message")=="Synced",r)
    r=B.sync(); ok("receive",r.get("message","").startswith("Synced: 1 change") and B.cuts() and B.cuts()[0]["title"]=="One",(r,B.cuts()))
    B.save(B.song("One, renamed")); B.sync(); A.sync(); ok("and back",A.cuts()[0]["title"]=="One, renamed",A.cuts())
    w=lambda k:[f"{k}{i} some words sung in line {i}" for i in range(6)]
    for m,t in((A,"Alpha"),(B,"Beta")): m.call("split/export",{"id":m.id,"artist":"","album":"","songs":[m.song(t,w(t))]}); m.wait("exported")
    A.sync(); before=open(B.d+"/cuts/"+os.listdir(B.d+"/cuts")[0]).read(); r=B.sync()
    ok("conflict stops, nothing lost","error" in r and "nothing was changed" in r["error"] and open(B.d+"/cuts/"+os.listdir(B.d+"/cuts")[0]).read()==before and not os.path.exists(B.d+"/.git/rebase-merge"),r)
    # taking the other Mac's cuts settles it; the named songs of both are kept
    subprocess.run(["git","pull","-q","--rebase","-X","ours"],cwd=B.d,capture_output=True); r=B.sync(); ok("after settling",r.get("message","").startswith("Synced"),r); A.sync()
    ok("named songs of both",A.known()==B.known()==["Alpha","Beta"],(A.known(),B.known()))
    time.sleep(.2); A.save(A.song("Later")); time.sleep(6.5); d=A.call("data"); ok("committed by itself",d["git"]["changes"]==0 and d["git"]["ahead"]==1,d)
    log=git("log","--name-only","--format=",cwd=A.d); ok("only text goes to git",set(x.rsplit(".",1)[-1] for x in log.split())<= {"json","jsonl","gitattributes"},log)
    h=git("rev-parse","HEAD",cwd=B.d); B.sync(); A.sync(); B.sync(); x=git("rev-parse","HEAD",cwd=B.d); B.sync(); ok("nothing new, no commit",x==git("rev-parse","HEAD",cwd=B.d)==git("rev-parse","HEAD",cwd=A.d))
    git("remote","set-url","origin",T+"/gone.git",cwd=A.d); A.save(A.song("Offline")); r=A.sync(); ok("repository unreachable: clear error, kept here","error" in r and A.cuts()[0]["title"]=="Offline",r)
finally:
    for m in macs: m.p.terminate()
print("failures",bad); sys.exit(bad>0)
