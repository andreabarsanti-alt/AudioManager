// Folders… > From Backup Manager…: made-up lists of drives. One has the id of this Mac's own disk, so its folders are there.
const {spawn,execSync}=require("child_process"),fs=require("fs"),os=require("os");fs.mkdirSync(process.argv[2],{recursive:true});const S=fs.realpathSync(process.argv[2]),W=S+"/work-backup";
fs.rmSync(W,{recursive:true,force:true});const M=W+"/Disk",D=W+"/bm/data";for(const d of [M,D+"/files",D+"/scans"])fs.mkdirSync(d,{recursive:true});
const root=execSync("diskutil info /System/Volumes/Data").toString().match(/Volume UUID:\s+(\S+)/)[1],AWAY="AAAAAAAA-0000-0000-0000-000000000001",COPY="AAAAAAAA-0000-0000-0000-000000000002";
const real=["Music/Abba/1.mp3","Music/Abba/2.mp3","Music/Queen/1.mp3","Music/Queen/Live/1.mp3","Music/Radio & Books/1.mp3","Music/Radio & Books/Best/1.mp3","Memos/1.mp3"];
execSync(`ffmpeg -v error -y -f lavfi -i sine=300:d=1 '${W}/a.mp3'`);for(const f of real){fs.mkdirSync(M+"/"+f.replace(/[^/]*$/,""),{recursive:true});fs.copyFileSync(W+"/a.mp3",M+"/"+f)}
const at=M.slice(1)+"/",tsv=l=>"path\tsize\tmtime\n"+l.map(([p,s])=>`${p}\t${s}\t1\n`).join("");
// A list in parts; also a photo, songs the app can't play, a project, a hidden folder, and a folder that is gone.
fs.mkdirSync(D+"/files/"+root);fs.writeFileSync(`${D}/files/${root}/a.tsv`,tsv([...real.slice(0,4).map(f=>[at+f,2e6]),[at+"Music/Abba/cover.jpg",5],[at+"Music/Abba/3.dsf",9],[at+"Film.fcpbundle/x.wav",9],[at+".Trash/x.mp3",9]]));
fs.writeFileSync(`${D}/files/${root}/b.tsv`,tsv([...real.slice(4).map(f=>[at+f,2e6]),[at+"Gone/1.mp3",2e6]]));
fs.writeFileSync(`${D}/files/${AWAY}.tsv`,tsv([["Songs/a\\tb.flac",3e9],["Songs/c.flac",1]]));fs.writeFileSync(`${D}/files/${COPY}.tsv`,tsv([["x.jpg",1]]));
fs.writeFileSync(D+"/volumes.json",JSON.stringify({[root]:{name:"Disk"},[AWAY]:{name:"Far"},[COPY]:{name:"Photos"}}));fs.writeFileSync(D+"/folders.json",JSON.stringify({"MAC-1":{name:"Tunes",machine:"No such Mac",path:M}}));fs.writeFileSync(D+"/files/MAC-1.tsv",tsv([["1.mp3",1]]));
fs.writeFileSync(D+"/backups.json",JSON.stringify({b:{primary:root,copies:[AWAY]}}));fs.writeFileSync(`${D}/scans/${root}.jsonl`,'{"scanned_at":"2026-12-05T12:00:00Z"}\n{"scanned_at":"2026-12-09T12:00:00Z","message":"Stopped by you"}\n');
const before=execSync(`find '${W}/bm' -type f -exec shasum {} + | sort`).toString();
const app=spawn(__dirname+"/../"+(process.env.OUT||"build")+"/AudioManager.app/Contents/MacOS/AudioManager",["--headless","--mute","--port","18771","--backup",W+"/bm","--store",W+"/store","--window-key","win","--phone-key","pho"]);
const ch=execSync("ls "+os.homedir()+"/Library/Caches/ms-playwright/chromium_headless_shell-1255/*/*shell").toString().trim().split("\n")[0];
const sleep=ms=>new Promise(r=>setTimeout(r,ms));let bad=0;const ok=(n,c,x)=>{if(!c)bad++;console.log(c?"PASS":"FAIL",n,c?"":JSON.stringify(x))};
let br;
async function page(url,w,h){const t=await(await fetch("http://127.0.0.1:18772/json/new?"+encodeURIComponent(url),{method:"PUT"})).json();const ws=new WebSocket(t.webSocketDebuggerUrl);await new Promise(r=>ws.onopen=r);let n=0;const wait={},errs=[];
 ws.onmessage=m=>{const d=JSON.parse(m.data);if(d.id)wait[d.id](d);if(d.method==="Runtime.exceptionThrown")errs.push(d.params.exceptionDetails.exception?.description);if(d.method==="Page.javascriptDialogOpening")send("Page.handleJavaScriptDialog",{accept:true})};
 const send=(method,params={})=>new Promise(r=>{wait[++n]=r;ws.send(JSON.stringify({id:n,method,params}))});
 await send("Runtime.enable");await send("Page.enable");await send("Emulation.setDeviceMetricsOverride",{width:w,height:h,deviceScaleFactor:1,mobile:false});
 const ev=async e=>{const r=(await send("Runtime.evaluate",{expression:e,awaitPromise:true,returnByValue:true})).result;if(r.exceptionDetails)throw Error(e+" -> "+r.exceptionDetails.exception?.description);return r.result.value};
 return{send,ev,errs,shot:async f=>fs.writeFileSync(f,Buffer.from((await send("Page.captureScreenshot")).result.data,"base64")),until:async(e,t=15000)=>{const z=Date.now()+t;let err;while(Date.now()<z){try{err=null;if(await ev(e))return true}catch(x){err=x}await sleep(100)}if(err)console.log("timed out, last error:",err.message);return false},
 mouse:(type,x,y)=>send("Input.dispatchMouseEvent",{type,x,y,button:"left",buttons:type==="mouseReleased"?0:1,clickCount:1})}}
const call=async(p,b,k="win")=>{const r=await fetch("http://127.0.0.1:18771/api/"+p,{method:b?"POST":"GET",headers:{"X-Key":k},body:b&&JSON.stringify(b)});return[r.status,await r.json()]};
(async()=>{try{
 await new Promise(r=>app.stdout.once("data",r));br=spawn(ch,["--remote-debugging-port=18772","--user-data-dir="+W+"/prof","about:blank"]);
 for(let i=0;i<50;i++){try{await fetch("http://127.0.0.1:18772/json/version");break}catch{await sleep(100)}}
 for(const [p,b] of [["backup"],["backup/found"],["backup/add",{add:[M]}]])ok("not for the phone: "+p,(await call(p,b,"pho"))[0]===403);
 let [,d]=await call("backup");ok("drives with audio, connected first",d.map(x=>x.name).join()==="Disk,Far,Tunes",d.map(x=>x.name));
 ok("only what the app can play",d[0].files===8&&d[0].folders.find(f=>f.path===at+"Music").other===1&&!d[0].folders.some(f=>/fcpbundle|Trash/.test(f.path)),d[0]);
 ok("copy, date, other Mac",d[1].copyOf==="Disk"&&!d[1].root&&d[1].files===2&&!d[1].folders.length&&d[0].scanned==="2026-12-05T12:00:00Z"&&d[2].place==="No such Mac"&&!d[2].root,d);
 const p=await page("http://127.0.0.1:18771/#win",1100,740);
 await p.until(`state`);await p.ev(`$("folders-btn").click()`);await p.until(`!$("add-backup").hidden&&$("folders-dlg").open`);await p.ev(`$("add-backup").click()`);await p.until(`document.querySelector(".found")`);
 const box=n=>`[...document.querySelectorAll(".found")].filter(x=>x.offsetParent&&(l=>l===${JSON.stringify(n)}||l.endsWith("/"+${JSON.stringify(n)}))(x.querySelector(".cut").textContent))[0]`,open=n=>p.ev(`${box(n)}.querySelector("button").click()`),click=n=>p.ev(`${box(n)}.querySelector("input").click()`),st=n=>p.ev(`(b=>b.disabled?"there":b.indeterminate?"some":b.checked?"yes":"no")(${box(n)}.querySelector("input"))`),button=()=>p.ev(`$("backup-ok").textContent`);
 ok("nothing ticked at first",await p.ev(`$("backup-ok").disabled&&document.querySelectorAll(".found").length===1`));
 await open("Disk");await open("Music");await open("Radio & Books");
 await click("Music");ok("ticks what is inside",await st("Abba")==="yes"&&await st("Disk")==="some"&&await button()==="Add 6 songs",await button());
 await click("Radio & Books");ok("one left out",await st("Music")==="some"&&await st("Abba")==="yes"&&await st("Best")==="no"&&await button()==="Add 4 songs",await button());
 await click("Best");ok("one inside that is kept",await st("Radio & Books")==="some"&&await button()==="Add 5 songs",await button());await p.shot(S+"/backup.png");
 await p.ev(`$("backup-ok").click()`);ok("added",await p.until(`!$("backup-dlg").open&&!state.scanning&&tracks.length===5`),await p.ev(`[$("backup-msg").textContent,tracks.length]`));
 const places=await p.ev(`tracks.map(t=>t.place).sort().join()`);ok("the right songs",places==="Best,Music/Abba,Music/Abba,Music/Queen,Music/Queen/Live",places);
 ok("the list of folders says so",await p.ev(`$("folders").textContent.includes("Without Radio & Books")`),await p.ev(`$("folders").textContent`));await p.shot(S+"/backup-folders.png");
 await p.ev(`$("add-backup").click()`);await p.until(`document.querySelector(".found")`);await open("Disk");await open("Music");ok("knows what is there",await st("Music")==="there"&&await st("Radio & Books")==="no"&&await st("Memos")==="no",[await st("Music"),await st("Radio & Books")]);
 await click("Gone");await p.ev(`$("backup-ok").click()`);ok("gone from the drive",await p.until(`$("backup-msg").textContent.includes("isn't there any more")&&!$("backup-ok").disabled`),await p.ev(`$("backup-msg").textContent`));
 await call("folders/remove",{path:M+"/Music"});let f=(await call("folders"))[1];ok("removing forgets what was left out",f.length===1&&f[0].path.endsWith("Best"),f);
 await call("backup/add",{add:[M+"/Music"],skip:[]});for(let i=0;i<50&&(await call("library"))[1].length!==6;i++)await sleep(100);ok("then all of it",(await call("library"))[1].length===6);
 ok("Backup Manager's data unchanged",execSync(`find '${W}/bm' -type f -exec shasum {} + | sort`).toString()===before);
 ok("no page errors",!p.errs.length,p.errs);
}catch(e){bad++;console.log("ERROR",e)}finally{app.kill();br?.kill();console.log("failures:",bad);process.exit(bad?1:0)}})();
