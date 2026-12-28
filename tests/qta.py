import json,subprocess,sys,time,urllib.request
arch,port,F=sys.argv[1:4]
p=subprocess.Popen(["arch","-"+arch,__import__("os").path.dirname(__import__("os").path.abspath(__file__))+"/../"+__import__("os").environ.get("OUT","build")+"/AudioManager.app/Contents/MacOS/AudioManager","--headless","--mute","--port",port,"--folder",F,"--store",F+"/../store"+arch,"--window-key","win"],stdout=subprocess.PIPE,text=True)
def call(x,b=None): return json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/api/"+x,data=None if b is None else json.dumps(b).encode(),headers={"X-Key":"win"}),timeout=30))
E=time.time()+100
def wait(i,k):
    while (s:=call("split/status",{"id":i}))["step"]!=k and not s.get("error"): time.sleep(.2); assert time.time()<E,s
    return s
bad=1
try:
    p.stdout.readline()
    while (s:=call("state"))["scanning"] or not s["libraryRev"]: time.sleep(.1)
    t=[t for t in call("library") if t["file"].endswith("qta")][0]; i=t["id"]; call("split/add",{"paths":[F]}); print(arch,t["title"],round(t["duration"]),t["quality"]); assert t["quality"]["format"]=="AAC" and 90<t["quality"]["kbps"]<170,t
    call("player",{"action":"playList","ids":[i]}); call("player",{"action":"seek","value":t["duration"]/2}); time.sleep(.6); s=call("state"); print(arch,"plays",s["playing"],round(s["position"]),s.get("error"))
    t0=time.time(); call("split/open",{"id":i}); print(arch,"measure",wait(i,"ready").get("error"),round(time.time()-t0,1),"s"); g=call("split/detect",{"id":i,"sensitivity":.5,"minSong":60})
    print(arch,len(g),"songs:",[f"{int(q['start']//60)}:{int(q['start']%60):02d} ({(q['end']-q['start'])/60:.1f}m)" for q in g])
    q=g[len(g)//2]; q["title"]="Test "+arch; call("split/export",{"id":i,"songs":[q],"artist":"A","album":"B"}); s=wait(i,"exported"); print(arch,s["files"],s.get("error"))
    print(round(q["end"]-q["start"],2),subprocess.check_output(["ffprobe","-v","error","-show_entries","stream=codec_name,channels,duration,bit_rate:format_tags=title,artist,album","-of","compact",s["folder"]+"/"+s["files"][0]],text=True))
    bad=not(len(g)==4 and s["files"]); print("FAIL" if bad else "PASS","qta")
finally: p.terminate()
sys.exit(bad)
