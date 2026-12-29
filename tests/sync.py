# Two "Macs" (two data folders, the same recording in different places) syncing through a throwaway repository: with the
# button, then by themselves (AM_AUTOSYNC).
import socket,threading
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
        s.d=f"{T}/data{n}"; s.port=port; s.name=name; git("clone","-q","r.git",s.d); git("config","user.name","t",cwd=s.d); git("config","user.email","t@example.invalid",cwd=s.d)
        os.makedirs(f"{T}/music{n}/{name}"); shutil.copy(W+"/Concerts/loud.mp3",f"{T}/music{n}/{name}/{name}.mp3"); s.folder=f"{T}/music{n}"
        s.start()
    def start(s,auto=None,*extra):
        env={k:v for k,v in os.environ.items() if k!="AM_AUTOSYNC"}|({"AM_AUTOSYNC":auto} if auto else {})
        s.p=subprocess.Popen([APP,"--headless","--mute","--port",str(s.port),"--folder",s.folder,"--data",s.d,"--window-key","win","--phone-key","pho",*extra],stdout=subprocess.PIPE,text=True,env=env); s.p.stdout.readline()
        running.append(s.p)
        while (q:=s.call("state"))["scanning"] or not q["libraryRev"]: time.sleep(.1)
        s.id=next(t["id"] for t in s.call("library") if t["file"]==s.name+".mp3"); s.call("split/add",{"paths":[s.folder]}); s.open()
    def quit(s):
        """As from the menu. The seconds it took."""
        t=time.time(); s.call("data/event",{"event":"quit"})
        try: s.p.wait(15)
        except subprocess.TimeoutExpired: s.p.kill(); return 99
        return round(time.time()-t,2)
    def head(s,r="HEAD"): return git("rev-parse",r,cwd=s.d).strip()
    def call(s,x,b=None,key="win"):
        try: return json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{s.port}/api/"+x,data=None if b is None else json.dumps(b).encode(),headers={"X-Key":key}),timeout=40))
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
running=[]
def until(f,seconds=12):
    e=time.time()+seconds
    while time.time()<e:
        if f(): return True
        time.sleep(.15)
    return False
main=lambda: git("--git-dir",T+"/r.git","rev-parse","audiomanager").strip()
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
    for m in macs: m.p.terminate(); m.p.wait()

    # by themselves
    git("remote","set-url","origin",T+"/r.git",cwd=A.d); h=main(); A.start(); time.sleep(3)
    ok("test mode: off without the variable",A.head()!=h and main()==h and not A.call("data").get("note")); A.p.terminate(); A.p.wait()
    A.start("sends"); ok("on opening: sent",until(lambda:main()==A.head()!=h)); opened=time.time()
    # another Mac, without the app
    C=T+"/other"; git("clone","-q","r.git",C)
    def other(f,text):
        git("pull","-q","--rebase",cwd=C); os.makedirs(os.path.dirname(C+"/"+f) or C,exist_ok=True); open(C+"/"+f,"w").write(text); git("add","-A",cwd=C); git("commit","-qm","other",cwd=C); git("push","-q",cwd=C)
    known=lambda t:open(C+"/known-songs.jsonl").read()+json.dumps({"heard":t+" words","title":t})+"\n"
    git("pull","-q",cwd=C); other("known-songs.jsonl",known("Gamma"))
    B.start("receives"); ok("on opening: received","Gamma" not in A.known() and until(lambda:"Gamma" in B.known()),B.known())
    B.cuts(); B.save(B.song("From B")); B.call("split/close",{"id":B.id}); B.call("data/event",{"event":"left"}); h=main(); time.sleep(6.5); t=B.quit()
    ok("only receives: committed, never pushed",main()==h and B.head()!=h and git("status","--porcelain",cwd=B.d)=="",t); ok("only receives: quits at once",t<2,t)
    B.start("receives"); r=B.sync(); ok("the button sends all the same",main()==B.head() and "message" in r,r); B.quit()
    A.call("data/event",{"event":"back"}); time.sleep(1.5); ok("coming back: at most once a minute","Gamma" not in A.known())
    # music goes on, and what is played stays, while data comes in
    A.call("player",{"action":"playList","ids":[A.id,A.id]}); before=A.call("state"); moved=[]
    time.sleep(max(0,61-(time.time()-opened))); A.call("data/event",{"event":"back"}); t0=time.time(); p0=A.call("state")["position"]
    while time.time()-t0<4: moved.append(A.call("state")); time.sleep(.05)
    ok("coming back after a minute: received","Gamma" in A.known() and A.head()==main(),A.known())
    q=moved[-1]; ok("playback goes on meanwhile",all(x["playing"] for x in moved) and all(b["position"]>=a["position"] for a,b in zip(moved,moved[1:])) and abs(q["position"]-p0-4)<.4 and all(q[k]==before[k] for k in("key","queueLength","queueRev","track","libraryRev")),(p0,q))
    A.call("player",{"action":"pause"}); A.open(); A.cuts()
    # leaving, tasks, the recording that is open
    A.save(A.song("Left")); A.call("data/event",{"event":"left"}); ok("on leaving: sent",until(lambda:main()==A.head() and git("status","--porcelain",cwd=A.d)=="",5)); h=main()
    A.call("split/export",{"id":A.id,"artist":"","album":"","songs":[A.song("Delta",w("Delta"))]}); A.wait("exported"); ok("after a task: sent",until(lambda:main()!=h and main()==A.head() and "Delta" in A.known()))
    f=next("cuts/"+x for x in os.listdir(A.d+"/cuts") if json.load(open(A.d+"/cuts/"+x))["file"] in("Concert.mp3","Copy elsewhere.mp3")); mine=json.load(open(A.d+"/"+f)); git("pull","-q","--rebase",cwd=C); mine["songs"][0]["title"]="Elsewhere"; other(f,json.dumps(mine,indent=1))
    A.quit(); A.start("sends"); ok("other cuts: received",until(lambda:json.load(open(A.d+"/"+f))["songs"][0]["title"]=="Elsewhere")); A.cuts()
    mine["songs"][0]["title"]="While open"; other(f,json.dumps(mine,indent=1)); other("known-songs.jsonl",known("Epsilon"))
    open(A.d+"/known-songs.jsonl","a").write(json.dumps({"heard":"zeta words","title":"Zeta"})+"\n"); A.call("data/event",{"event":"left"})
    ok("cuts of the open recording wait",until(lambda:"when you close this" in (A.call("data").get("note") or "")) and A.cuts()[0]["title"]=="Elsewhere" and "Epsilon" not in A.known(),A.call("data"))
    A.call("split/close",{"id":A.id}); ok("and come in when it is closed",until(lambda:main()==A.head() and "Epsilon" in A.known() and json.load(open(A.d+"/"+f))["songs"][0]["title"]=="While open"),A.call("data"))
    ok("nothing to send: quits at once",(t:=A.quit())<1.5,t)
    # quitting sends
    A.start("sends"); until(lambda:git("rev-parse","@{u}",cwd=A.d).strip()==main()); time.sleep(2); A.save(A.song("At the end")); t=A.quit(); ok("on quitting: sent",main()==A.head() and t<5 and "At the end" in git("--git-dir",T+"/r.git","show","audiomanager:"+f),t)
    # offline: a repository that is gone, and one that never answers
    git("remote","set-url","origin",T+"/gone.git",cwd=A.d); A.start("sends"); ok("unreachable: only a note",until(lambda:"can't be reached" in (A.call("data").get("note") or "")) and not A.call("data").get("alert"),A.call("data"))
    A.save(A.song("Offline again")); t=A.quit(); ok("unreachable: quits, committed",t<5 and git("status","--porcelain",cwd=A.d)=="" and git("rev-list","--count","@{u}..HEAD",cwd=A.d).strip()=="1",t)
    hang=socket.socket(); hang.bind(("127.0.0.1",0)); hang.listen(20); asked=[]
    threading.Thread(target=lambda:[asked.append(hang.accept()) for _ in range(20)],daemon=True).start(); url="http://127.0.0.1:%d/r.git"%hang.getsockname()[1]
    helpers=lambda:subprocess.run(["pgrep","-f",url],capture_output=True,text=True).stdout.split()
    git("remote","set-url","origin",url,cwd=A.d); A.start("sends"); ok("no answer: asked",until(lambda:asked and helpers())); t0=time.time(); A.save(A.song("Hanging")); A.cuts(); t1=time.time()-t0
    ok("no answer: saving doesn't wait",t1<8 and A.cuts()[0]["title"]=="Hanging",t1); t=A.quit(); locks=[x for x in os.listdir(A.d+"/.git") if x.endswith(".lock") and not x.startswith("audiomanager")]
    ok("no answer: quits within 5 seconds",3<t<5.3,t); ok("no git left, no lock, all committed",not helpers() and not locks and not os.path.exists(A.d+"/.git/rebase-merge") and git("status","--porcelain",cwd=A.d)=="",(helpers(),locks))
    git("remote","set-url","origin",T+"/r.git",cwd=A.d); A.start("sends"); ok("back online: sent",until(lambda:main()==A.head())); A.quit()
    B.start("receives"); until(lambda:B.head()==main()); B.quit(); git("remote","set-url","origin",url,cwd=B.d); B.start("sends"); until(helpers); t=B.quit(); time.sleep(.3); ok("no answer and nothing to send: quits at once",t<1.5 and not helpers(),t); git("remote","set-url","origin",T+"/r.git",cwd=B.d)
    # a task that hangs on: recognising, with a service that never answers
    A.start("sends","--records",url); until(lambda:main()==A.head()); time.sleep(2); h=main(); A.call("tags/keys",{"app":"a","user":"u"}); A.call("tags/recognise",{"ids":[A.id]}); A.save(A.song("During a task")); A.call("data/event",{"event":"left"}); time.sleep(5)
    ok("waits for a running task",main()==h and A.call("tags/status",{})["step"]=="listening",A.call("tags/status",{})); A.call("tags/stop",{}); ok("and sends after it",until(lambda:main()==A.head()!=h)); A.quit()
    # a newer data format: neither way, not even with the button
    A.start("receives"); time.sleep(2.5); A.save(A.song("Older app")); A.quit(); a=A.head(); other("data-format.json",'{"version": 2}'); h=main()
    A.start("sends"); ok("newer data: says so",until(lambda:"Update AudioManager on this Mac" in (A.call("data").get("note") or "")),A.call("data")); r=A.sync(); t=A.quit()
    ok("newer data: nothing in or out","Update AudioManager" in r.get("error","") and A.head()==a and main()==h and t<5,(r,t)); git("rm","-q","data-format.json",cwd=C); git("commit","-qm","back",cwd=C); git("push","-q",cwd=C)
    # a conflict
    mine["songs"][0]["title"]="Theirs"; other(f,json.dumps(mine,indent=1)); h=main(); text=open(A.d+"/"+f).read()
    A.start("sends"); ok("conflict: told",until(lambda:"changed here and on another Mac" in (A.call("data").get("alert") or "")),A.call("data"))
    ok("conflict: nothing changed",A.head()==a and main()==h and open(A.d+"/"+f).read()==text and not os.path.exists(A.d+"/.git/rebase-merge") and git("status","--porcelain",cwd=A.d)=="" and git("rev-parse","--abbrev-ref","HEAD",cwd=A.d).strip()=="audiomanager")
    A.call("data/seen",{}); A.quit(); other("known-songs.jsonl",known("Eta")); A.start("sends"); time.sleep(3); d=A.call("data"); ok("conflict: told once, and paused after a restart",not d.get("alert") and "conflict" in d["note"] and git("rev-parse","@{u}",cwd=A.d).strip()==h and A.quit()<2,d)
    subprocess.run(["git","pull","-q","--rebase","-X","ours"],cwd=A.d,capture_output=True); A.start("sends"); time.sleep(2.5); h=main(); r=A.sync(); d=A.call("data"); ok("a sync by hand ends the pause","message" in r and not d.get("note") and not os.path.exists(A.d+"/.git/audiomanager-paused.json") and main()==A.head(),(r,d))
    ok("the phone can't",[A.call(x,b,"pho").get("error") for x,b in(("data",None),("sync",{}),("data/seen",{}),("data/event",{"event":"quit"}))]==["Only on the Mac"]*4); A.quit()
    # a rebase that was cut short
    def half(d):
        """Leaves the folder in the middle of a rebase, and returns where it was."""
        mine["songs"][0]["title"]=str(time.time()); other(f,json.dumps(mine,indent=1)); open(d+"/"+f,"w").write("{}\n"); git("commit","-qam","here",cwd=d); x=git("rev-parse","HEAD",cwd=d); git("fetch","-q",cwd=d); subprocess.run(["git","rebase","-q","@{u}"],cwd=d,capture_output=True); assert os.path.exists(d+"/.git/rebase-merge"); return x.strip()
    x=half(A.d); open(A.d+"/.git/audiomanager-rebase","w"); A.start(); ok("a sync cut short is undone at the start",A.head()==x and not os.path.exists(A.d+"/.git/rebase-merge") and not os.path.exists(A.d+"/.git/audiomanager-rebase") and git("status","--porcelain","-b",cwd=A.d).startswith("## audiomanager...")); A.p.terminate(); A.p.wait()
    git("reset","-q","--hard","@{u}",cwd=A.d); half(A.d); x=A.head(); A.start("sends"); time.sleep(2.5); r=A.sync(); ok("a rebase by hand is left alone","by hand" in r.get("error","") and A.head()==x and os.path.exists(A.d+"/.git/rebase-merge"),r)
finally:
    for p in running:
        if p.poll() is None: p.terminate()
print("failures",bad); sys.exit(bad>0)
