"use strict";
// Shared by the Mac window (index.html) and the phone (remote.html). The library itself is in library.js.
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
    body: body && JSON.stringify(body), signal: ["folders/add", "split/add", "tags/cover/choose", "backup"].includes(path) ? undefined : AbortSignal.timeout(8000) });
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
// "FLAC · 912 kbps · 44.1 kHz · 16 bits"; the short form stops after the rate.
const quality = (q, short) => !q?.format ? "" : [q.format, q.kbps ? `${q.kbps} kbps` : "", ...(short ? [] : [q.hz ? `${+(q.hz / 1000).toFixed(3)} kHz` : "", q.bits ? `${q.bits} bits` : ""])].filter(Boolean).join(" · ");
function el(tag, props = {}, ...kids) { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; }
const position = () => !state ? 0 : Math.min(state.duration, state.position + (state.playing ? (performance.now() - stateAt) / 1000 : 0));

function apply(s) {
  const nowChanged = state?.track?.id !== s.track?.id || state?.key !== s.key;
  state = s; stateAt = performance.now(); connected = true;
  $("title").textContent = s.track ? s.track.title : "Nothing playing";
  $("artist").textContent = s.track ? [s.track.artist, s.track.album || s.track.folder].filter(Boolean).join(" · ") : "";
  $("quality").textContent = quality(s.track?.quality);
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
  if (state.libraryRev !== libraryRev) { const rev = state.libraryRev; tracks = await api("library"); libraryRev = rev; queueRev = -1; forgetCovers(); buildLibrary(); drawTracks(); if (!phone) drawPickers(); }
  if (state.queueRev !== queueRev && !dragging) { const rev = state.queueRev; drawQueue(await api("queue")); queueRev = rev; }
  drawCount();
}
async function refresh() {
  const before = sent;
  try { const s = await api("state"); if (before === sent) { apply(s); await lists(); } } catch (e) { fail(e); }
}

// Dragging by the handle, with mouse or finger; the arrow keys work on it too.
let dragging = null;
function moveInQueue(row, before) { return act("move", { key: +row.dataset.key, before: before ? +before.dataset.key : null }); }
function startDrag(e, row) {
  if (e.button || dragging) return;
  e.preventDefault();
  const list = $("queue"), next = row.nextElementSibling, pane = phone ? document.scrollingElement : $("queue-pane"), handle = e.currentTarget;
  let y = e.clientY, over = false;
  dragging = row; row.classList.add("dragged"); handle.setPointerCapture(e.pointerId);
  // The other rows move around this one: a row that is taken out of the page loses the pointer.
  const put = before => {
    const all = [...list.children], to = before ? all.indexOf(before) : all.length;
    if (to > all.indexOf(row)) while (row.nextElementSibling !== before) list.insertBefore(row.nextElementSibling, row);
    else while (row.nextElementSibling !== before) list.insertBefore(row.previousElementSibling, row.nextElementSibling);
  };
  const place = () => {
    const others = [...list.querySelectorAll(".row")].filter(r => r !== row), at = others.find(r => { const b = r.getBoundingClientRect(); return y < b.top + b.height / 2; });
    put(at || null);
  };
  // Near the edge the list scrolls along.
  const roll = () => {
    if (over) return;
    const box = phone ? { top: 0, bottom: innerHeight } : pane.getBoundingClientRect(), by = y < box.top + 40 ? -8 : y > box.bottom - 40 ? 8 : 0;
    if (by) { pane.scrollTop += by; place(); }
    requestAnimationFrame(roll);
  };
  const end = async drop => {
    if (over) return;
    over = true; row.classList.remove("dragged");
    handle.onpointermove = handle.onpointerup = handle.onpointercancel = handle.onlostpointercapture = null; document.removeEventListener("keydown", escape, true);
    if (!drop) put(next);
    dragging = null;
    if (drop && row.nextElementSibling !== next) await moveInQueue(row, row.nextElementSibling);
    queueRev = -1; refresh();         // what came in meanwhile
  };
  const escape = k => { if (k.key === "Escape") { k.preventDefault(); end(false); } };
  handle.onpointermove = m => { y = m.clientY; place(); };
  handle.onpointerup = () => end(true); handle.onpointercancel = handle.onlostpointercapture = () => end(false);
  document.addEventListener("keydown", escape, true);
  requestAnimationFrame(roll);
}
async function nudge(e, row) {
  const up = e.key === "ArrowUp", to = up ? row.previousElementSibling : row.nextElementSibling;
  if (!up && e.key !== "ArrowDown") return;
  e.preventDefault(); if (!to) return;
  await moveInQueue(row, up ? to : to.nextElementSibling);
  document.querySelector(`#queue [data-key="${row.dataset.key}"] .grip`)?.focus();
}

function drawQueue(q) {
  $("queue").replaceChildren(...(q.length ? q.slice(0, LIMIT).map(({ key: k, track: t }) => {
    const r = el("div", { className: "row" }, el("button", { className: "plain grip", textContent: "≡", title: "Drag to reorder", ariaLabel: `Move ${t.title}: drag, or arrow keys`, onpointerdown: e => startDrag(e, r), onkeydown: e => nudge(e, r) }),
      el("button", { className: "open cut", textContent: t.title, onclick: () => act("jump", { key: k }) }),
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
$("search").oninput = () => { clearTimeout(searchTimer); searchTimer = setTimeout(() => { nav = []; drawTracks(); if (state) lists().catch(fail); }, 120); };

async function addFolder() { try { drawFolders(await api("folders/add", {})); refresh(); } catch (e) { fail(e); } }
function drawFolders(list) {
  $("folders").replaceChildren(...list.map(f => el("div", { className: "folder" }, el("span", { textContent: f.path + (f.available ? "" : " (not connected)") }, ...(f.skipped.length ? [el("small", { className: "dim", textContent: "Without " + f.skipped.map(s => s.slice(f.path.length + 1)).join(", ") })] : [])),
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
  // The automatic syncs only speak here. What the button said stays until they have something new to say.
  let note = "";
  const syncState = async byHand => {
    try {
      const d = await api("data"), g = d.git, n = [];
      if (d.note !== note && !byHand) { $("sync-msg").textContent = $("sync-msg").title = d.note || ""; $("sync-msg").className = "dim cut small"; }
      note = d.note;
      if (d.alert && !$("sync-dlg").open) { $("sync-about").textContent = d.alert; $("sync-dlg").showModal(); api("data/seen", {}).catch(() => {}); }
      if (d.attached && !g.repo) n.push("not a repository");
      if (g.changes) n.push(`${g.changes} unsaved`); if (g.ahead) n.push(`${g.ahead} to push`); if (g.behind) n.push(`${g.behind} to pull`);
      if (!$("sync").disabled) $("sync").textContent = n.length ? `Sync (${n.join(", ")})` : d.attached ? "Sync" : "Sync…";
    } catch {}
  };
  $("sync").onclick = async () => {
    $("sync").disabled = true; $("sync").textContent = "Syncing…"; $("sync-msg").textContent = ""; $("sync-msg").className = "dim cut";
    try {
      await flushCuts();
      const r = await fetch("/api/sync", { method: "POST", headers: { "X-Key": key }, body: "{}" }), j = await r.json();   // no time limit: it can wait for a dialog
      $("sync-msg").textContent = j.message || j.error || ""; $("sync-msg").title = $("sync-msg").textContent; $("sync-msg").classList.toggle("error", !r.ok);
      if (j.reopen) await rereadCuts();
    } catch (e) { fail(e); }
    $("sync").disabled = false; syncState(true);
  };
  syncState(); setInterval(() => syncState(), 15000);
  const lookForUpdate = async () => {
    try {
      const u = await api("update"); if (!u?.newer) return;
      $("update").textContent = `Install version ${u.latest}`; $("update").title = u.notes || ""; $("update").hidden = false;
      $("update").onclick = () => { if (confirm(`Install AudioManager ${u.latest}? The app restarts, and the music stops.`)) { $("update").disabled = true; $("update").textContent = "Installing…"; api("update/install", {}).catch(fail); } };
    } catch {}
  };
  setTimeout(lookForUpdate, 5000); setInterval(lookForUpdate, 600000);
  $("play-all").onclick = () => act("playList", { ids: shown.map(t => t.id) });
  $("folders-btn").onclick = async () => { try { drawFolders(await api("folders")); $("add-backup").hidden = !(await api("backup/found")).found; $("folders-dlg").showModal(); } catch (e) { fail(e); } };
  $("remote-btn").onclick = async () => { try { drawRemote(await api("remote")); $("remote-dlg").showModal(); } catch (e) { fail(e); } };
  $("add-folder").onclick = addFolder;
  $("rescan").onclick = () => api("rescan", {}).then(refresh, fail);
  $("reset-remote").onclick = async () => { if (confirm("Unpair all phones? Each one has to scan the new code.")) try { drawRemote(await api("remote/reset", {})); } catch (e) { fail(e); } };
  document.querySelectorAll("[data-close]").forEach(b => b.onclick = () => b.closest("dialog").close());
  document.onkeydown = e => { if (e.code === "Space" && !e.target.closest("input,button,select,textarea,dialog")) { e.preventDefault(); act("toggle"); } };
}
document.addEventListener("visibilitychange", () => { if (!document.hidden) refresh(); });
setInterval(tick, 250);
// Once the other scripts are there too.
addEventListener("DOMContentLoaded", async function poll() { if (!document.hidden) await refresh(); setTimeout(poll, 1000); });
