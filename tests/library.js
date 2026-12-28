// The library: albums, artists, folders and covers, in the Mac window and on the phone.
const {spawn,execSync}=require("child_process"),fs=require("fs"),os=require("os");const S=process.argv[2],W=S+"/work-library";
function make(){const ff=(...a)=>execSync("ffmpeg -v error -y -nostdin "+a.map(x=>`'${x}'`).join(" ")),M=W+"/Music";fs.mkdirSync(M,{recursive:true});
 for(const c of ["red","blue","green"])ff("-f","lavfi","-i",`color=${c}:s=600x600:d=1`,"-frames:v","1",`${W}/${c}.jpg`);
 const song=(path,tags,pic)=>{fs.mkdirSync(require("path").dirname(M+"/"+path),{recursive:true});ff("-f","lavfi","-i","sine=300:d=2",...(pic?["-i",`${W}/${pic}.jpg`,"-map","0:a","-map","1:v","-c:v","copy","-disposition:v","attached_pic"]:[]),...Object.entries(tags).flatMap(([k,v])=>["-metadata",k+"="+v]),M+"/"+path)};
 // Two records with the same name in folders with the same name; two discs in separate folders, and two in one; guests; a collection.
 for(const [b,y,c] of [["Queen","1981","red"],["ABBA","1992","blue"]])for(const n of [2,1])song(`${b}/Greatest Hits/${b[0]}${n}.mp3`,{title:`${b} ${n}`,artist:b,album:"Greatest Hits",date:y,track:n+"/2"},c);
 for(const d of [1,2])for(const n of [1,2])song(`The Trio/CD${d}/${n}.m4a`,{title:`Trio ${d}.${n}`,artist:"The Trio",album:"Live",track:n,disc:d,date:"2001-05-06"},d===1&&"green");
 for(const d of [1,2])for(const n of [10,2])song(`Box/${n}-${d}.flac`,{title:`Box ${d}.${n}`,artist:n===10&&d===2?"Solo feat. Guest":"Solo",album:"Box",track:n,disc:d},"green");
 for(const n of [1,2,3])song(`Mix/${n}.mp3`,{title:`Mix ${n}`,artist:["Queen","Other","Third"][n-1],album:"Mix",track:n});
 fs.copyFileSync(W+"/blue.jpg",M+"/Mix/Cover.JPG");song("loose.wav",{});}
fs.rmSync(W,{recursive:true,force:true});make();
const app=spawn(__dirname+"/../"+(process.env.OUT||"build")+"/AudioManager.app/Contents/MacOS/AudioManager",["--headless","--mute","--port","18761","--folder",W+"/Music","--store",W+"/store","--window-key","win","--phone-key","pho"]);
const ch=execSync("ls "+os.homedir()+"/Library/Caches/ms-playwright/chromium_headless_shell-1255/*/*shell").toString().trim().split("\n")[0];
const sleep=ms=>new Promise(r=>setTimeout(r,ms));let bad=0;const ok=(n,c,x)=>{if(!c)bad++;console.log(c?"PASS":"FAIL",n,c?"":JSON.stringify(x))};
let br;
async function page(url,w,h){const t=await(await fetch("http://127.0.0.1:18762/json/new?"+encodeURIComponent(url),{method:"PUT"})).json();const ws=new WebSocket(t.webSocketDebuggerUrl);await new Promise(r=>ws.onopen=r);let n=0;const wait={},errs=[];
 ws.onmessage=m=>{const d=JSON.parse(m.data);if(d.id)wait[d.id](d);if(d.method==="Runtime.exceptionThrown")errs.push(d.params.exceptionDetails.exception?.description);if(d.method==="Page.javascriptDialogOpening")send("Page.handleJavaScriptDialog",{accept:true})};
 const send=(method,params={})=>new Promise(r=>{wait[++n]=r;ws.send(JSON.stringify({id:n,method,params}))});
 await send("Runtime.enable");await send("Page.enable");await send("Emulation.setDeviceMetricsOverride",{width:w,height:h,deviceScaleFactor:1,mobile:false});
 const ev=async e=>{const r=(await send("Runtime.evaluate",{expression:e,awaitPromise:true,returnByValue:true})).result;if(r.exceptionDetails)throw Error(e+" -> "+r.exceptionDetails.exception?.description);return r.result.value};
 return{send,ev,errs,shot:async f=>fs.writeFileSync(f,Buffer.from((await send("Page.captureScreenshot")).result.data,"base64")),until:async(e,t=15000)=>{const z=Date.now()+t;while(Date.now()<z){if(await ev(e))return true;await sleep(100)}return false},
 mouse:(type,x,y)=>send("Input.dispatchMouseEvent",{type,x,y,button:"left",buttons:type==="mouseReleased"?0:1,clickCount:1})}}
(async()=>{try{
 await new Promise(r=>app.stdout.once("data",r));br=spawn(ch,["--remote-debugging-port=18762","--user-data-dir="+W+"/prof","about:blank"]);
 for(let i=0;i<50;i++){try{await fetch("http://127.0.0.1:18762/json/version");break}catch{await sleep(100)}}
 const B=t=>`[...document.querySelectorAll("button")].find(b=>b.textContent===${JSON.stringify(t)}&&b.offsetParent)`;
 const tiles=`[...document.querySelectorAll(".tile")].map(t=>[...t.querySelectorAll(".cut")].map(x=>x.textContent).join("|")).join(", ")`,rows=`[...document.querySelectorAll("#tracks .row")].map(r=>r.querySelector(".open").textContent).join()`;
 const colour=`(async b=>{const i=b.querySelector("img");await i.decode();const c=document.createElement("canvas");c.width=c.height=1;const x=c.getContext("2d");x.drawImage(i,0,0,1,1);const [r,g,l]=x.getImageData(0,0,1,1).data;return r>150?"red":l>150?"blue":g>80?"green":"?"})`;
 const errs=[];
 for(const [who,url,w,h] of [["mac","/#win",1100,740],["phone","/remote#pho",390,844]]){
  const p=await page("http://127.0.0.1:18761"+url,w,h);errs.push(p.errs);const say=(n,c,x)=>ok(who+" "+n,c,x);
  await p.until(`tracks.length===16&&!state.scanning`);if(who==="phone")await p.ev(`setView("albums")`);   // both pages share this browser's storage
  const t=await p.ev(tiles);say("albums: name, artist, year",t==="Box|Solo, Greatest Hits|ABBA · 1992, Greatest Hits|Queen · 1981, Live|The Trio · 2001, Mix|Various artists",t);
  say("covers",await p.until(`document.querySelectorAll(".tile .cover img").length===5`),await p.ev(`document.querySelectorAll(".tile .cover img").length`));
  const c=await p.ev(`Promise.all([...document.querySelectorAll(".tile .cover")].map(${colour}))`);say("the right covers",c.join()==="green,blue,red,green,blue",c);await p.shot(`${S}/library-${who}.png`);
  const pickSort=v=>p.ev(`(s=>{s.value="${v}";s.onchange({target:s})})($("sort-by"))`),names=`[...document.querySelectorAll(".tile .dim")].map(x=>x.textContent).join()`;
  await pickSort("newest");let y=await p.ev(names);say("albums, newest first",y==="The Trio · 2001,ABBA · 1992,Queen · 1981,Solo,Various artists",y);await p.shot(`${S}/years-${who}.png`);say("playing follows",await p.ev(`shown[0].title==="Trio 1.1"`));
  await pickSort("oldest");y=await p.ev(names);say("albums, oldest first",y==="Queen · 1981,ABBA · 1992,The Trio · 2001,Solo,Various artists",y);await pickSort("artist");y=await p.ev(names);say("albums by artist",y==="ABBA · 1992,Queen · 1981,Solo,The Trio · 2001,Various artists",y);await pickSort("name");
  await p.ev(`document.querySelectorAll(".tile")[3].click()`);let r=await p.ev(rows);say("two discs in order",who==="mac"?r==="Trio 1.1,Trio 1.2,Trio 2.1,Trio 2.2":r.indexOf("Trio 1.2")<r.indexOf("Trio 2.1"),r);
  say("disc titles",await p.ev(`[...document.querySelectorAll("#tracks h3")].map(x=>x.textContent).join()`)==="Disc 1,Disc 2");await p.until(`document.querySelector(".head img")`);await p.shot(`${S}/album-${who}.png`);
  await p.ev(B("Back")+".click()");await p.ev(`document.querySelectorAll(".tile")[0].click()`);r=await p.ev(`shown.map(t=>t.title).join()`);say("numbers, not names, give the order",r==="Box 1.2,Box 1.10,Box 2.2,Box 2.10",r);
  await p.ev(`document.querySelector(".head .main").click()`);say("plays the album",await p.until(`state.playing&&state.queueLength===4&&state.track.title==="Box 1.2"`),await p.ev("state"));await p.ev(`act("clear")`);
  await p.ev(`document.querySelector(".head .link").click()`);say("album to artist",await p.ev(`document.querySelector(".head h2").textContent`)==="Solo");await p.ev(B("Back")+".click()");say("back to the album",await p.ev(`document.querySelector(".head h2").textContent`)==="Box");
  await p.ev(`setView("artists")`);const a=await p.ev(`[...groups.artists.values()].map(a=>a.name+a.albums.length).join()`);say("artists",a==="ABBA1,Other1,Queen2,Solo1,Third1,The Trio1,0",a);await p.until(`document.querySelectorAll(".entry img").length>=6`);await p.shot(`${S}/artists-${who}.png`);
  await p.ev(`[...document.querySelectorAll(".entry")].find(e=>e.textContent.startsWith("Queen")).click()`);r=await p.ev(`shown.map(t=>t.title).join()`);say("one artist, also from a collection",r==="Queen 1,Queen 2,Mix 1",r);await p.until(`document.querySelectorAll(".part img").length===2`);
  say("albums closed at first",await p.ev(`!document.querySelector("#tracks .row")&&[...document.querySelectorAll(".part")].every(x=>x.ariaExpanded==="false")`));await p.shot(`${S}/artist-closed-${who}.png`);
  await p.ev(`document.querySelectorAll(".part")[0].click()`);r=await p.ev(rows);say("a click opens one",r.includes("Queen 1")&&r.includes("Queen 2")&&!r.includes("Mix"),r);await p.until(`document.querySelectorAll(".part img").length===2`);await p.shot(`${S}/artist-${who}.png`);
  await p.ev(`document.querySelectorAll(".part")[0].click()`);say("and closes it",await p.ev(`!document.querySelector("#tracks .row")`));
  await p.ev(`setView("folders")`);r=await p.ev(`[...groups.folders.values()].map(f=>f.place).join()`);say("folders",r==="Music,Music/ABBA/Greatest Hits,Music/Box,Music/Mix,Music/Queen/Greatest Hits,Music/The Trio/CD1,Music/The Trio/CD2",r);
  await p.ev(`setView("albums");$("search").value="abba";$("search").oninput()`);say("search in albums",await p.until(`document.querySelectorAll(".tile").length===1&&shown.length===2`));
  await p.ev(`$("search").value="";$("search").oninput()`);await p.until(`document.querySelectorAll(".tile").length===5`);await p.ev(`setView("songs")`);say("tabs on one line",await p.ev(`(()=>{$("back").hidden=false;const h=$("views").offsetHeight;$("back").hidden=true;return h<60})()`));say("songs",await p.ev(`document.querySelectorAll("#tracks .row").length`)===16);
  y=await p.ev(`[...document.querySelectorAll("#tracks .row")].find(r=>r.textContent.includes("ABBA 1")).textContent`);say("format and data rate",/MP3( · )?64( kbps)?/.test(y),y);await p.ev(`$("search").value="flac";$("search").oninput()`);say("search by format",await p.until(`shown.length===4`));await p.ev(`openGroup("albums",tracks.find(t=>t.album==="Box").of)`);y=await p.ev(`document.querySelector(".head").textContent`);say("format of an album",/FLAC · [\d–]+ kbps · 44.1 kHz · 16 bits/.test(y),y);
  await p.ev(`document.querySelector("#tracks .row .open").click()`);say("format of what is playing",await p.until(`/^FLAC · \\d+ kbps · 44.1 kHz · 16 bits$/.test($("quality").textContent)`),await p.ev(`$("quality").textContent`));await p.shot(`${S}/quality-${who}.png`);await p.ev(`act("clear")`);await p.ev(`$("search").value="";$("search").oninput()`);await p.until(`!nav.length&&shown.length===16`);
  if(who==="mac"){const order=`shown.map(t=>t.year||"-").join()`,up=await p.ev(`document.querySelector(".columns .year").click(),${order}`),down=await p.ev(`document.querySelector(".columns .year").click(),${order}`),none=await p.ev(`document.querySelector(".columns .year").click(),sort`);
   say("sorts by column, both ways, and back",up.startsWith("1981,1981,1992,1992,2001")&&down.startsWith("2001")&&down.includes("1981,1981,-")&&none===null,[up,down,none]);
   await p.ev(`document.querySelector("#tracks .more").click()`);say("menu inside the window",await p.ev(`(r=>r.right<=innerWidth&&r.bottom<=innerHeight)(document.querySelector(".menu").getBoundingClientRect())`));await p.until(`document.querySelectorAll("#tracks .row img").length>10`);await p.shot(S+"/songs-mac.png");
   await p.ev(`document.querySelector(".menu").dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",bubbles:true}))`);say("Escape closes the menu",await p.ev(`!document.querySelector(".menu")&&document.activeElement.classList.contains("more")`));
   await p.send("Emulation.setDeviceMetricsOverride",{width:720,height:460,deviceScaleFactor:1,mobile:false});y=await p.ev(`[".columns","#tracks .row:not(.columns)"].map(q=>[...document.querySelector(q).children].filter(x=>getComputedStyle(x).display!=="none").length).join()`);say("narrow: a heading for every column but the last (More)",/^(\d+),(\d+)$/.test(y)&&+y.split(",")[0]+1===+y.split(",")[1],y);await p.shot(S+"/songs-small.png")}else{await p.ev(`sort=null;drawTracks()`);await pickSort("newest");y=await p.ev(`shown.map(t=>t.year||"-").join()`);say("songs, newest first, undated last",y.startsWith("2001,2001,2001,2001,1992,1992,1981,1981,-"),y);y=await p.ev(`shown.slice(0,4).map(t=>t.title).join()`);say("each album still in its order",y==="Trio 1.1,Trio 1.2,Trio 2.1,Trio 2.2",y);await p.until(`document.querySelectorAll("#tracks .row img").length>10`);await p.shot(S+"/songs-phone.png")}
  say("width fits",await p.ev(`document.documentElement.scrollWidth<=innerWidth`));
  await p.ev(`setView("folders")`);await p.send("Page.reload");await sleep(300);say("the view is remembered",await p.until(`tracks.length===16&&view==="folders"`));
 }
 const get=(path,key)=>fetch("http://127.0.0.1:18761/api/"+path,{headers:{"X-Key":key}}),id=(await(await get("library","pho")).json()).find(t=>t.album==="Mix").id;
 ok("covers need a key",(await get("art/"+id,"x")).status===401&&(await get("art/"+id,"pho")).status===200&&(await get("art/..%2Fx","pho")).status===404&&(await get("folders","pho")).status===403);
 ok("covers are small",(await(await get("art/"+id,"pho")).arrayBuffer()).byteLength<40000);
 ok("no page errors",!errs.flat().length,errs);
}catch(e){bad++;console.log("ERROR",e)}finally{app.kill();br?.kill();console.log("failures",bad);process.exit(bad?1:0)}})();
