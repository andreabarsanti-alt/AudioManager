"use strict";
// Shared by the Mac window (index.html) and the phone (remote.html).
const $ = id => document.getElementById(id);
const phone = document.body.dataset.page === "phone";
const LIMIT = phone ? 200 : 1000;     // rows drawn; searching reaches the rest
let key = location.hash.slice(1);
// The phone remembers its pairing; the key also stays in the address for "Add to Home Screen".
if (phone) { if (key) localStorage.setItem("key", key); else key = localStorage.getItem("key") || ""; }

let state = null, tracks = [], shown = [], libraryRev = -1, queueRev = -1, stateAt = 0, connected = true, sent = 0;
let seeking = false, changingVolume = false;

async function api(path, body) {
  const r = await fetch("/api/" + path, { method: body ? "POST" : "GET", headers: { "X-Key": key },
    body: body && JSON.stringify(body), signal: path === "folders/add" ? undefined : AbortSignal.timeout(8000) });
  const j = await r.json();
  if (!r.ok) throw Object.assign(new Error(j.error), { status: r.status });
  return j;
}
async function act(action, more = {}) {
  sent++;
  try { apply(await api("player", { action, ...more })); await lists(); } catch (e) { fail(e); }
}
function fail(e) {
  connected = false;
  $("error").textContent = e.status ? e.message : "The Mac is not answering. Is AudioManager open, and the phone on the same Wi-Fi?";
}
const clock = s => { s = Math.max(0, Math.floor(s || 0)); const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = String(s % 60).padStart(2, "0"); return h ? `${h}:${String(m).padStart(2, "0")}:${x}` : `${m}:${x}`; };
function el(tag, props = {}, ...kids) { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; }
const position = () => !state ? 0 : Math.min(state.duration, state.position + (state.playing ? (performance.now() - stateAt) / 1000 : 0));

function apply(s) {
  const nowChanged = state?.track?.id !== s.track?.id || state?.key !== s.key;
  state = s; stateAt = performance.now(); connected = true;
  $("title").textContent = s.track ? s.track.title : "Nothing playing";
  $("artist").textContent = s.track ? [s.track.artist, s.track.album || s.track.folder].filter(Boolean).join(" · ") : "";
  $("error").textContent = s.error || "";
  $("play").textContent = s.playing ? "Pause" : "Play";
  $("play").disabled = !s.queueLength;
  $("shuffle").classList.toggle("on", s.shuffle); $("shuffle").setAttribute("aria-pressed", s.shuffle);
  $("repeat").classList.toggle("on", s.repeat !== "off");
  $("repeat").textContent = { off: "Repeat", all: "Repeat all", one: "Repeat one" }[s.repeat];
  $("seek").max = s.duration || 1; $("seek").disabled = !s.duration;
  $("dur").textContent = clock(s.duration);
  if (!changingVolume) $("volume").value = s.volume;
  tick();
  if (nowChanged) mark();
}
function tick() {
  if (seeking || !connected) return;
  $("seek").value = position(); $("pos").textContent = clock(position());
}
function mark() {
  document.querySelectorAll("#tracks .row").forEach(r => r.classList.toggle("now", r.dataset.id === state?.track?.id));
  document.querySelectorAll("#queue .row").forEach(r => r.classList.toggle("now", +r.dataset.key === state?.key));
}
async function lists() {
  if (state.libraryRev !== libraryRev) { const rev = state.libraryRev; tracks = await api("library"); libraryRev = rev; queueRev = -1; drawTracks(); }
  if (state.queueRev !== queueRev) { const rev = state.queueRev; drawQueue(await api("queue")); queueRev = rev; }
  if (!phone) $("count").textContent = (state.scanning ? "Scanning… " : "") + `${shown.length} file${shown.length === 1 ? "" : "s"}`;
}
async function refresh() {
  const before = sent;
  try { const s = await api("state"); if (before === sent) { apply(s); await lists(); } } catch (e) { fail(e); }
}

function drawTracks() {
  const words = $("search").value.toLowerCase().split(/\s+/).filter(Boolean);
  shown = tracks.filter(t => { const s = `${t.title} ${t.artist} ${t.album} ${t.folder} ${t.file}`.toLowerCase(); return words.every(w => s.includes(w)); });
  const rows = shown.slice(0, LIMIT).map(t => {
    const play = () => act("playList", { ids: shown.map(x => x.id), id: t.id });
    const next = el("button", { textContent: "Play next", onclick: () => act("enqueue", { ids: [t.id], next: true }) });
    const add = el("button", { textContent: phone ? "Add" : "Add to queue", onclick: () => act("enqueue", { ids: [t.id] }) });
    const r = phone
      ? el("div", { className: "row" }, el("button", { className: "open", onclick: play }, el("div", { className: "cut", textContent: t.title }), el("small", { className: "dim cut", textContent: [t.artist || t.folder, clock(t.duration)].join(" · ") })), add)
      : el("div", { className: "row" }, el("button", { className: "open cut", textContent: t.title, title: t.file, onclick: play }), el("span", { className: "cut", textContent: t.artist }), el("span", { className: "cut dim", textContent: t.album || t.folder }), el("span", { className: "num dim", textContent: clock(t.duration) }),
          el("span", {}, next, " ", add, " ", el("button", { textContent: "Split…", onclick: () => openSplit(t) }), " ", el("button", { textContent: "Tags…", onclick: () => openTags(t) }), " ", el("button", { textContent: "Show", title: "Show in Finder", onclick: () => api("reveal", { id: t.id }).catch(fail) })));
    r.dataset.id = t.id; return r;
  });
  if (shown.length > LIMIT) rows.push(el("p", { className: "dim empty", textContent: `${shown.length - LIMIT} more: search to narrow the list.` }));
  if (!shown.length) {
    const e = el("div", { className: "empty dim", textContent: tracks.length ? "Nothing matches the search." : phone ? "The library is empty. Add a folder on the Mac." : "Add a folder with your audio files to start." });
    if (!tracks.length && !phone) e.append(el("p", {}, el("button", { className: "main", textContent: "Add folder…", onclick: addFolder })));
    rows.push(e);
  }
  $("tracks").replaceChildren(...rows); mark();
}
function drawQueue(q) {
  $("queue").replaceChildren(...(q.length ? q.slice(0, LIMIT).map(({ key: k, track: t }) => {
    const r = el("div", { className: "row" }, el("button", { className: "open cut", textContent: t.title, onclick: () => act("jump", { key: k }) }),
      el("button", { className: "plain", textContent: "Remove", ariaLabel: `Remove ${t.title}`, onclick: () => act("remove", { key: k }) }));
    r.dataset.key = k; return r;
  }) : [el("div", { className: "empty dim", textContent: "The queue is empty." })])); mark();
}

$("play").onclick = () => act("toggle");
$("next").onclick = () => act("next");
$("previous").onclick = () => act("previous");
$("clear").onclick = () => act("clear");
$("shuffle").onclick = () => act("shuffle", { value: !state?.shuffle });
$("repeat").onclick = () => act("repeat", { value: { off: "all", all: "one", one: "off" }[state?.repeat || "off"] });
$("seek").oninput = () => { seeking = true; $("pos").textContent = clock(+$("seek").value); };
$("seek").onchange = async () => { await act("seek", { value: +$("seek").value }); seeking = false; };
let volumeTimer;
$("volume").oninput = () => { changingVolume = true; clearTimeout(volumeTimer); volumeTimer = setTimeout(async () => { await act("volume", { value: +$("volume").value }); changingVolume = false; }, 80); };
let searchTimer;
$("search").oninput = () => { clearTimeout(searchTimer); searchTimer = setTimeout(() => { drawTracks(); if (state) lists().catch(fail); }, 120); };

async function addFolder() { try { drawFolders(await api("folders/add", {})); refresh(); } catch (e) { fail(e); } }
function drawFolders(list) {
  $("folders").replaceChildren(...list.map(f => el("div", { className: "folder" }, el("span", { textContent: f.path + (f.available ? "" : " (not connected)") }),
    el("button", { textContent: "Remove", onclick: async () => { try { drawFolders(await api("folders/remove", { path: f.path })); } catch (e) { fail(e); } } }))));
}
function drawRemote(r) {
  $("remote").replaceChildren(...(r.url ? [el("p", { className: "dim", textContent: "Scan with the phone's camera, on the same Wi-Fi as this Mac. Anyone with this code can control playback." }), el("img", { src: r.qr, alt: "Pairing code" }), el("div", { className: "dim", style: "overflow-wrap:anywhere;user-select:text", textContent: r.url })]
    : [el("p", { textContent: "This Mac is not connected to a network." })]));
}
if (phone) {
  const tab = q => { $("queue-pane").hidden = !q; $("library-pane").hidden = q; $("tab-queue").classList.toggle("on", q); $("tab-library").classList.toggle("on", !q); };
  $("tab-library").onclick = () => tab(false); $("tab-queue").onclick = () => tab(true);
} else {
  const syncState = async () => {
    try {
      const d = await api("data"), g = d.git, n = [];
      if (d.attached && !g.repo) n.push("not a repository");
      if (g.changes) n.push(`${g.changes} unsaved`); if (g.ahead) n.push(`${g.ahead} to push`); if (g.behind) n.push(`${g.behind} to pull`);
      if (!$("sync").disabled) $("sync").textContent = n.length ? `Sync (${n.join(", ")})` : d.attached ? "Sync" : "Sync…";
    } catch {}
  };
  $("sync").onclick = async () => {
    $("sync").disabled = true; $("sync").textContent = "Syncing…"; $("sync-msg").textContent = "";
    try {
      const r = await fetch("/api/sync", { method: "POST", headers: { "X-Key": key }, body: "{}" }), j = await r.json();   // no time limit: it can wait for a dialog
      $("sync-msg").textContent = j.message || j.error || ""; $("sync-msg").title = $("sync-msg").textContent; $("sync-msg").classList.toggle("error", !r.ok);
    } catch (e) { fail(e); }
    $("sync").disabled = false; syncState();
  };
  syncState(); setInterval(syncState, 15000);
  const lookForUpdate = async () => {
    try {
      const u = await api("update"); if (!u?.newer) return;
      $("update").textContent = `Install version ${u.latest}`; $("update").title = u.notes || ""; $("update").hidden = false;
      $("update").onclick = () => { if (confirm(`Install AudioManager ${u.latest}? The app restarts, and the music stops.`)) { $("update").disabled = true; $("update").textContent = "Installing…"; api("update/install", {}).catch(fail); } };
    } catch {}
  };
  setTimeout(lookForUpdate, 5000); setInterval(lookForUpdate, 600000);
  $("play-all").onclick = () => act("playList", { ids: shown.map(t => t.id) });
  $("folders-btn").onclick = async () => { try { drawFolders(await api("folders")); $("folders-dlg").showModal(); } catch (e) { fail(e); } };
  $("remote-btn").onclick = async () => { try { drawRemote(await api("remote")); $("remote-dlg").showModal(); } catch (e) { fail(e); } };
  $("add-folder").onclick = addFolder;
  $("rescan").onclick = () => api("rescan", {}).then(refresh, fail);
  $("reset-remote").onclick = async () => { if (confirm("Unpair all phones? Each one has to scan the new code.")) try { drawRemote(await api("remote/reset", {})); } catch (e) { fail(e); } };
  document.querySelectorAll("[data-close]").forEach(b => b.onclick = () => b.closest("dialog").close());
  document.onkeydown = e => { if (e.code === "Space" && !e.target.closest("input,button,select,textarea,dialog")) { e.preventDefault(); act("toggle"); } };
}
document.addEventListener("visibilitychange", () => { if (!document.hidden) refresh(); });
setInterval(tick, 250);
(async function poll() { if (!document.hidden) await refresh(); setTimeout(poll, 1000); })();
