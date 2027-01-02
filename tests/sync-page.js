// Sync in the page: cuts of the open recording changed elsewhere, the automatic syncs' notes, and a conflict.
const {spawn,execSync}=require("child_process"),fs=require("fs"),os=require("os");fs.mkdirSync(process.argv[2],{recursive:true});const S=fs.realpathSync(process.argv[2]),W=S+"/work-sync-page";
fs.rmSync(W,{recursive:true,force:true});fs.mkdirSync(W+"/music",{recursive:true});
const git=(d,c)=>execSync("git -c user.name=t -c user.email=t@example.invalid "+c,{cwd:W+"/"+d,stdio:["ignore","pipe","ignore"]}).toString().trim();
git("","init -q --bare -b audiomanager r.git");git("","clone -q r.git other");fs.writeFileSync(W+"/other/.gitattributes","*.jsonl merge=union\n");git("other","add -A");git("other","commit -qm start");git("other","push -q origin HEAD:audiomanager");git("","clone -q -b audiomanager r.git data");git("other","fetch -q");git("other","checkout -q -B audiomanager origin/audiomanager");git("data","config user.name t");git("data","config user.email t@example.invalid");
execSync(`ffmpeg -v error -y -f lavfi -i sine=300:d=130 '${W}/music/a.mp3'`);
const app=spawn(__dirname+"/../"+(process.env.OUT||"build")+"/AudioManager.app/Contents/MacOS/AudioManager",["--headless","--mute","--port","18781","--folder",W+"/music","--data",W+"/data","--window-key","win"],{env:{...process.env,AM_AUTOSYNC:"sends"}});
const ch=execSync("ls "+os.homedir()+"/Library/Caches/ms-playwright/chromium_headless_shell-1255/*/*shell").toString().trim().split("\n")[0];
const sleep=ms=>new Promise(r=>setTimeout(r,ms));let bad=0;const ok=(n,c,x)=>{if(!c)bad++;console.log(c?"PASS":"FAIL",n,c?"":JSON.stringify(x))};
let br;
async function page(url,w,h){const t=await(await fetch("http://127.0.0.1:18782/json/new?"+encodeURIComponent(url),{method:"PUT"})).json();const ws=new WebSocket(t.webSocketDebuggerUrl);await new Promise(r=>ws.onopen=r);let n=0;const wait={},errs=[];
 ws.onmessage=m=>{const d=JSON.parse(m.data);if(d.id)wait[d.id](d);if(d.method==="Runtime.exceptionThrown")errs.push(d.params.exceptionDetails.exception?.description);if(d.method==="Page.javascriptDialogOpening")send("Page.handleJavaScriptDialog",{accept:true})};
 const send=(method,params={})=>new Promise(r=>{wait[++n]=r;ws.send(JSON.stringify({id:n,method,params}))});
 await send("Runtime.enable");await send("Page.enable");await send("Emulation.setDeviceMetricsOverride",{width:w,height:h,deviceScaleFactor:1,mobile:false});
 const ev=async e=>{const r=(await send("Runtime.evaluate",{expression:e,awaitPromise:true,returnByValue:true})).result;if(r.exceptionDetails)throw Error(e+" -> "+r.exceptionDetails.exception?.description);return r.result.value};
 return{send,ev,errs,shot:async f=>fs.writeFileSync(f,Buffer.from((await send("Page.captureScreenshot")).result.data,"base64")),until:async(e,t=15000)=>{const z=Date.now()+t;let err;while(Date.now()<z){try{err=null;if(await ev(e))return true}catch(x){err=x}await sleep(100)}if(err)console.log("timed out, last error:",err.message);return false},
 mouse:(type,x,y)=>send("Input.dispatchMouseEvent",{type,x,y,button:"left",buttons:type==="mouseReleased"?0:1,clickCount:1})}}
const event=x=>fetch("http://127.0.0.1:18781/api/data/event",{method:"POST",headers:{"X-Key":"win"},body:JSON.stringify({event:x})}),cuts=d=>W+"/"+d+"/cuts/"+fs.readdirSync(W+"/"+d+"/cuts")[0];
const other=title=>{git("other","pull -q --rebase");const f=cuts("other"),j=JSON.parse(fs.readFileSync(f));j.songs[0].title=title;j.artist="Elsewhere";fs.writeFileSync(f,JSON.stringify(j,null,1));git("other","commit -qam other");git("other","push -q")};
(async()=>{try{
 await new Promise(r=>app.stdout.once("data",r));br=spawn(ch,["--remote-debugging-port=18782","--user-data-dir="+W+"/prof","about:blank"]);
 for(let i=0;i<50;i++){try{await fetch("http://127.0.0.1:18782/json/version");break}catch{await sleep(100)}}
 const p=await page("http://127.0.0.1:18781/#win",1100,740),title=()=>p.ev(`$("songs").querySelector("input:not([type=checkbox])").value`),msg=()=>p.ev(`$("sync-msg").textContent`),type=t=>p.ev(`(i=>{i.value=${JSON.stringify(t)};i.oninput({target:i})})($("songs").querySelector("input:not([type=checkbox])"))`);
 await p.until(`state&&!state.scanning&&tracks.length===1`);await p.ev(`api("split/add",{paths:[${JSON.stringify(W+"/music")}]}).then(()=>openSplit(tracks[0]))`);await p.until(`S?.songs.length`);
 await type("Here");await p.ev(`$("sync").click()`);ok("the button sends what was just typed",await p.until(`$("sync-msg").textContent==="Synced"&&!$("sync").disabled`)&&JSON.parse(git("r.git","show audiomanager:"+cuts("data").replace(W+"/data/",""))).songs[0].title==="Here",await msg());
 other("There");await p.ev(`$("sync").click()`);ok("cuts from another Mac show up in the open recording",await p.until(`S.songs[0].title==="There"`)&&await title()==="There"&&await p.ev(`$("s-artist").value`)==="Elsewhere"&&(await msg()).startsWith("Synced: 1 change"),[await title(),await msg()]);
 await sleep(1500);ok("and are not undone",JSON.parse(fs.readFileSync(cuts("data"))).songs[0].title==="There");
 // By itself: waits for the open recording, says so, and goes on when it is closed.
 other("Later");fs.writeFileSync(W+"/data/known-songs.jsonl",'{"heard":"x","title":"X"}\n');await event("left");
 ok("says that it waits",await p.until(`$("sync-msg").textContent.includes("when you close this")`,30000)&&await title()==="There",await msg());await p.shot(S+"/sync-note.png");
 await p.ev(`$("split-back").click()`);for(let i=0;i<100&&!fs.readFileSync(cuts("data"),"utf8").includes('"Later"');i++)await sleep(100);await sleep(500);
 await p.ev(`openSplit(tracks[0])`);await p.until(`S?.songs.length`);ok("closing lets them in",await title()==="Later",await title());ok("the note goes",await p.until(`$("sync-msg").textContent===""`,20000),await msg());
 await type("Mine");await sleep(700);other("Theirs");await p.ev(`$("split-back").click()`);await event("left");
 ok("a conflict is told",await p.until(`$("sync-dlg").open`,30000)&&await p.ev(`$("sync-about").textContent.includes("nothing was changed")`)&&JSON.parse(fs.readFileSync(cuts("data"))).songs[0].title==="Mine");await p.shot(S+"/sync-conflict.png");
 await p.ev(`$("sync-dlg").querySelector("button").click()`);await sleep(16000);ok("once",!await p.ev(`$("sync-dlg").open`)&&(await msg()).includes("conflict"),await msg());
 ok("no page errors",!p.errs.length,p.errs);
}catch(e){bad++;console.log("ERROR",e)}finally{app.kill();br?.kill();console.log("failures:",bad);process.exit(bad?1:0)}})();
