const {spawn,execSync}=require("child_process"),fs=require("fs"),os=require("os");const S=process.argv[2],W=S+"/work-ui";
fs.rmSync(W,{recursive:true,force:true});fs.cpSync(S+"/Concerts",W+"/Concerts",{recursive:true});
const app=spawn(__dirname+"/../"+(process.env.OUT||"build")+"/AudioManager.app/Contents/MacOS/AudioManager",["--headless","--mute","--port","18751","--folder",W+"/Concerts","--store",W+"/store","--window-key","win","--phone-key","pho"]);
const ch=execSync("ls "+os.homedir()+"/Library/Caches/ms-playwright/chromium_headless_shell-1255/*/*shell").toString().trim().split("\n")[0];
const sleep=ms=>new Promise(r=>setTimeout(r,ms));let bad=0;const ok=(n,c,x)=>{if(!c)bad++;console.log(c?"PASS":"FAIL",n,c?"":JSON.stringify(x))};
let br;
async function page(url,w,h){const t=await(await fetch("http://127.0.0.1:18752/json/new?"+encodeURIComponent(url),{method:"PUT"})).json();const ws=new WebSocket(t.webSocketDebuggerUrl);await new Promise(r=>ws.onopen=r);let n=0;const wait={},errs=[];
 ws.onmessage=m=>{const d=JSON.parse(m.data);if(d.id)wait[d.id](d);if(d.method==="Runtime.exceptionThrown")errs.push(d.params.exceptionDetails.exception?.description);if(d.method==="Page.javascriptDialogOpening")send("Page.handleJavaScriptDialog",{accept:true})};
 const send=(method,params={})=>new Promise(r=>{wait[++n]=r;ws.send(JSON.stringify({id:n,method,params}))});
 await send("Runtime.enable");await send("Page.enable");await send("Emulation.setDeviceMetricsOverride",{width:w,height:h,deviceScaleFactor:1,mobile:false});
 const ev=async e=>{const r=(await send("Runtime.evaluate",{expression:e,awaitPromise:true,returnByValue:true})).result;if(r.exceptionDetails)throw Error(e+" -> "+r.exceptionDetails.exception?.description);return r.result.value};
 return{send,ev,errs,shot:async f=>fs.writeFileSync(f,Buffer.from((await send("Page.captureScreenshot")).result.data,"base64")),until:async(e,t=15000)=>{const z=Date.now()+t;while(Date.now()<z){if(await ev(e))return true;await sleep(100)}return false},
 mouse:(type,x,y)=>send("Input.dispatchMouseEvent",{type,x,y,button:"left",buttons:type==="mouseReleased"?0:1,clickCount:1})}}
(async()=>{try{
 await new Promise(r=>app.stdout.once("data",r));br=spawn(ch,["--remote-debugging-port=18752","--user-data-dir="+W+"/prof","about:blank"]);
 for(let i=0;i<50;i++){try{await fetch("http://127.0.0.1:18752/json/version");break}catch{await sleep(100)}}
 const p=await page("http://127.0.0.1:18751/#win",1100,740),B=t=>`[...document.querySelectorAll("button")].find(b=>b.textContent===${JSON.stringify(t)}&&b.offsetParent)`;
 ok("tracks listed",await p.until(`document.querySelectorAll("#tracks .row").length===5`));
 await p.ev(`[...document.querySelectorAll("#tracks .row")].find(r=>r.textContent.includes("loud")).querySelectorAll("button")[3].click()`);
 ok("4 songs found",await p.until(`document.querySelectorAll("#songs .row").length===4`),await p.ev(`$("split-msg").textContent`));
 await p.ev(`$("setlist").value="1. Alpha\\n2) Beta\\nGamma\\n\\n4 - Delta";$("setlist-ok").click()`);
 ok("song list and Export visible",await p.ev(`$("detail").offsetHeight===170&&$("songs").clientHeight>200&&$("export").getBoundingClientRect().bottom<=innerHeight`));
 ok("setlist",(await p.ev(`S.songs.map(s=>s.title).join()`))==="Alpha,Beta,Gamma,Delta",await p.ev(`S.songs`));
 await p.ev(B("Hear start")+".click()");await sleep(700);ok("hear start",await p.ev(`state.playing&&Math.abs(position()-S.songs[0].start)<2`),await p.ev("state"));
 const r=await p.ev(`(()=>{const r=$("detail").getBoundingClientRect();return{x:r.left+(S.songs[0].start-S.from)/S.span*r.width,y:r.top+80,k:S.span/r.width,s:S.songs[0].start}})()`);
 await p.mouse("mousePressed",r.x,r.y);await p.mouse("mouseMoved",r.x+30,r.y);await p.mouse("mouseMoved",r.x+60,r.y);await p.mouse("mouseReleased",r.x+60,r.y);
 const moved=await p.ev(`S.songs[0].start`);ok("drag edge",Math.abs(moved-r.s-60*r.k)<.2,[r,moved]);
 await p.ev(`playFrom(60)`);await p.ev(B("Split at playhead")+".click()");ok("split at playhead",await p.ev(`S.songs.length===5&&Math.abs(S.songs[1].start-60)<1`),await p.ev("S.songs"));
 await p.ev(B("Join next")+".click()");ok("join",await p.ev(`S.songs.length===4&&S.songs[0].title==="Alpha"`),await p.ev("S.songs"));
 await p.ev(`(()=>{const i=document.querySelectorAll("#songs .row input")[2];i.value="0:15.5";i.onchange({target:i})})()`);ok("typed time",await p.ev(`S.songs[0].start===15.5`));
 await p.ev(`act("pause")`);await p.ev(`zoom(3)`);await p.shot(S+"/split.png");
 await p.ev(`$("export").click()`);ok("export",await p.until(`$("split-msg").textContent.startsWith("4 songs saved")`,20000),await p.ev(`$("split-msg").textContent`));
 ok("files",fs.readdirSync(W+"/Concerts/loud - songs").sort().join()==="01 Alpha.mp3,02 Beta.mp3,03 Gamma.mp3,04 Delta.mp3",fs.readdirSync(W+"/Concerts/loud - songs"));
 await p.ev(`$("split-back").click()`);ok("new songs in library",await p.until(`document.querySelectorAll("#tracks .row").length===9`));
 await p.ev(`[...document.querySelectorAll("#tracks .row")].find(r=>r.textContent.startsWith("loud")).querySelectorAll("button")[3].click()`);
 ok("cuts restored",await p.until(`S?.songs.length===4&&S.songs[0].start===15.5&&S.songs[3].title==="Delta"`));
 const q=await page("http://127.0.0.1:18751/remote#pho",390,844);ok("phone lists",await q.until(`document.querySelectorAll("#tracks .row").length===9`));
 await q.ev(`document.querySelector("#tracks .open").click()`);ok("phone plays",await q.until(`state.playing`));await q.ev(`act("pause")`);await q.shot(S+"/phone.png");
 ok("phone width fits",await q.ev(`document.documentElement.scrollWidth<=390`));ok("no page errors",!p.errs.length&&!q.errs.length,[p.errs,q.errs]);
}catch(e){bad++;console.log("ERROR",e)}finally{app.kill();br?.kill();console.log("failures",bad);process.exit(bad?1:0)}})();
