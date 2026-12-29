"use strict";
// Splitting a recording (Mac window only). Uses api, act, el, clock, position and state from app.js.
let S = null;   // { id, title, duration, pps, peaks, songs, from, span }
const splitApi = (what, more = {}) => api("split/" + what, { id: S.id, ...more });
const exact = t => { const m = Math.floor(t / 60); return `${m}:${(t - m * 60).toFixed(1).padStart(4, "0")}`; };
const parseTime = s => { const p = s.trim().split(":").map(Number); return p.length <= 3 && p.every(x => Number.isFinite(x) && x >= 0) && s.trim() ? p.reduce((a, b) => a * 60 + b, 0) : NaN; };
const message = (t, bad) => { $("split-msg").textContent = t; $("split-msg").classList.toggle("error", !!bad); };
const wait = ms => new Promise(r => setTimeout(r, ms));
const here = () => state?.track?.id === S.id ? position() : S.from;
const wholeView = () => { S.from = 0; S.span = S.duration; };

async function openSplit(track) {
  if (S?.id === track.id) return setMode("split");      // open already, as it was left
  if (S) closeSplit();
  S = { id: track.id, title: track.title, songs: [], duration: 0 };
  const mine = S;
  $("split-pick").hidden = true; $("split-edit").hidden = false; setMode("split"); $("split-name").textContent = track.title; $("songs").replaceChildren(); lock(true);
  try {
    let j = await splitApi("open");
    while (j.step !== "ready") {
      if (j.error) throw new Error(j.error);
      message(`Listening to the recording… ${Math.round(j.progress * 100)}%`);
      await wait(400); if (S !== mine) return;
      j = await splitApi("open");
    }
    const d = await splitApi("data"); if (S !== mine) return;
    Object.assign(S, { duration: d.duration, pps: d.peaksPerSecond, peaks: Uint8Array.from(atob(d.peaks), c => c.charCodeAt(0)), folder: d.folder, speechReady: d.speechReady });
    wholeView();
    $("format").replaceChildren(el("option", { value: "same", textContent: `Same as original (${d.format.toUpperCase()})` }),
      ...(d.format === "m4a" ? [] : [el("option", { value: "m4a", textContent: "M4A (smaller, re-encoded)" })]));
    $("s-artist").value = d.saved ? d.saved.artist : track.artist; $("s-album").value = d.saved ? d.saved.album : track.album || track.title;
    $("fade-in").value = d.saved?.fadeIn ?? 0; $("fade-out").value = d.saved?.fadeOut ?? 0; fadeNote();
    lock(false);
    if (d.saved) { S.songs = d.saved.songs; drawSongs(); message("Your earlier cuts are back."); } else await detect();
  } catch (e) { if (S === mine) message(e.message, true); }
}
function lock(on) { document.querySelectorAll("#split .tools button, #split .tools input, #split .tools select, #split-play").forEach(b => b.disabled = on); }
async function detect() {
  const mine = S, songs = await splitApi("detect", { sensitivity: +$("sens").value, minSong: +$("min-song").value });
  if (S !== mine) return;       // another recording was opened
  songs.forEach((s, i) => s.title = S.songs[i]?.title || "");
  S.songs = songs; changed();
  message(songs.length === 1 ? "One continuous stretch found. Try More cuts, or split at the playhead." : `${songs.length} songs found. Check the cuts below.`);
}

let saveTimer;
function body() { return { artist: $("s-artist").value, album: $("s-album").value, songs: S.songs, fadeIn: +$("fade-in").value, fadeOut: +$("fade-out").value }; }
function save() { clearTimeout(saveTimer); const mine = S; saveTimer = setTimeout(() => { if (S === mine) splitApi("save", body()).catch(e => message(e.message, true)); }, 400); }
// Before a sync by hand, and after one that brought other cuts for this recording.
async function flushCuts() { if (!S?.peaks) return; clearTimeout(saveTimer); await splitApi("save", body()); }
function showCuts(saved) {
  $("s-artist").value = saved.artist; $("s-album").value = saved.album;
  $("fade-in").value = saved.fadeIn ?? 0; $("fade-out").value = saved.fadeOut ?? 0; fadeNote();
  S.songs = saved.songs; drawSongs();
}
async function rereadCuts() {
  const mine = S; if (!S?.peaks) return;
  const d = await splitApi("data");
  if (S === mine && d.saved) { showCuts(d.saved); message("Another Mac changed these cuts: here they are."); }
}
function changed() { S.songs.sort((a, b) => a.start - b.start); drawSongs(); save(); }

async function playFrom(t) {
  if (state?.track?.id !== S.id) await act("playList", { ids: [S.id] });
  await act("seek", { value: t }); if (!state.playing) await act("play");
}
function setEdge(i, edge, t) {
  const s = S.songs[i], before = S.songs[i - 1]?.end ?? 0, after = S.songs[i + 1]?.start ?? S.duration;
  const was = s[edge];
  s[edge] = edge === "start" ? Math.min(Math.max(t, before), s.end - 1) : Math.max(Math.min(t, after), s.start + 1);
  if (Math.abs(s[edge] - was) > 20) { delete s.heard; delete s.suggestions; }
}
function hints(s) {
  const box = el("div", { className: "hints" });
  if (s.suggestions?.length) for (const x of s.suggestions) {
    if (x.title === s.title) continue;
    box.append(el("button", { textContent: x.title + (x.source === "yours" ? " (from your recordings)" : x.artist ? ` (${x.artist})` : ""), title: `${Math.round(x.match * 100)}% of the words heard fit`, onclick: () => { s.title = x.title; changed(); } }));
  } else if (s.suggestions && !s.title) box.append(el("small", { className: "dim", textContent: s.heard?.length ? "No match. Heard: " + s.heard.slice(0, 4).join(" / ") : "No words heard." }));
  return box;
}
// The record's own numbers, as long as every ticked song has a different one. Export does the same.
function trackNumbers() {
  const on = S.songs.filter(s => s.include).map(s => s.track);
  return on.every(Boolean) && new Set(on).size === on.length ? on : null;
}
function drawSongs() {
  let n = 0; const numbers = trackNumbers();
  $("songs").replaceChildren(...S.songs.map((s, i) => {
    const time = edge => el("input", { value: exact(s[edge]), className: "num", ariaLabel: `Song ${i + 1} ${edge}`, onchange: e => { const t = parseTime(e.target.value); if (!Number.isNaN(t)) setEdge(i, edge, t); changed(); } });
    return el("div", { className: "row" + (s.include ? "" : " off") },
      el("input", { type: "checkbox", checked: s.include, ariaLabel: `Export song ${i + 1}`, onchange: e => { s.include = e.target.checked; changed(); } }),
      el("span", { className: "num dim", textContent: s.include ? (n++, numbers?.[n - 1] ?? n) : "" }),
      el("div", {}, el("input", { value: s.title, placeholder: "Title", ariaLabel: `Title of song ${i + 1}`, oninput: e => { s.title = e.target.value; save(); draw(); } }), hints(s)),
      time("start"), time("end"), el("span", { className: "num dim", textContent: clock(s.end - s.start) }),
      el("span", {}, el("button", { textContent: "Hear start", onclick: () => { show(s.start); playFrom(s.start); } }), " ",
        el("button", { textContent: "Hear end", onclick: () => { show(s.end); playFrom(Math.max(s.start, s.end - 5)); } }), " ",
        el("button", { textContent: "Join next", disabled: i === S.songs.length - 1, onclick: () => { const x = S.songs[i + 1]; s.end = x.end; s.title ||= x.title; delete s.heard; delete s.suggestions; S.songs.splice(i + 1, 1); changed(); } }), " ",
        el("button", { textContent: "Delete", onclick: () => { S.songs.splice(i, 1); changed(); } })));
  }));
  if (!S.songs.length) $("songs").append(el("div", { className: "empty dim", textContent: "No songs marked. Move the slider towards More cuts and find again, or add one at the playhead." }));
  draw();
}

// Waveforms: the whole recording above, the zoomed part below.
function show(t) { if (S.span > 90) S.span = Math.min(60, S.duration); S.from = Math.max(0, Math.min(t - S.span / 2, S.duration - S.span)); draw(); }
function zoom(k, at = here()) {
  const span = Math.min(S.duration, Math.max(8, S.span * k)), inside = at >= S.from && at <= S.from + S.span ? (at - S.from) / S.span : 0.5;
  if (inside === 0.5) at = S.from + S.span / 2;
  S.from = Math.max(0, Math.min(at - inside * span, S.duration - span)); S.span = span; draw();
}
function paint(c, from, span, main) {
  const ratio = devicePixelRatio || 1, w = c.clientWidth, h = c.clientHeight, css = getComputedStyle(document.body), g = c.getContext("2d");
  if (c.width !== Math.round(w * ratio)) c.width = Math.round(w * ratio);
  if (c.height !== Math.round(h * ratio)) c.height = Math.round(h * ratio);
  const accent = css.getPropertyValue("--accent"), dim = css.getPropertyValue("--dim"), text = css.getPropertyValue("--text");
  g.setTransform(ratio, 0, 0, ratio, 0, 0); g.clearRect(0, 0, w, h);
  const x = t => (t - from) / span * w;
  g.fillStyle = accent; g.globalAlpha = 0.16;
  for (const s of S.songs) if (s.include) g.fillRect(x(s.start), 0, x(s.end) - x(s.start), h);
  g.globalAlpha = 1; g.fillStyle = dim;
  for (let px = 0; px < w; px++) {
    const a = Math.floor((from + px / w * span) * S.pps), b = Math.max(a + 1, Math.floor((from + (px + 1) / w * span) * S.pps));
    let m = 0; for (let i = a; i < b && i < S.peaks.length; i++) if (S.peaks[i] > m) m = S.peaks[i];
    const y = Math.max(1, m / 255 * (h - (main ? 26 : 6))); g.fillRect(px, (h - y) / 2, 1, y);
  }
  if (main) {
    g.font = "12px -apple-system, sans-serif";
    S.songs.forEach((s, i) => {
      g.fillStyle = accent;
      for (const t of [s.start, s.end]) if (t >= from && t <= from + span) g.fillRect(x(t) - 1, 0, 2, h);
      const l = Math.max(0, x(s.start)), r = Math.min(w, x(s.end));
      if (r - l > 24) { g.save(); g.beginPath(); g.rect(l, 0, r - l, h); g.clip(); g.fillStyle = text; g.fillText(s.title || `Song ${i + 1}`, l + 6, 14); g.restore(); }
    });
  } else { g.strokeStyle = text; g.strokeRect(x(S.from) + .5, .5, Math.max(3, S.span / span * w - 1), h - 1); }
  if (state?.track?.id === S.id) { g.fillStyle = text; g.fillRect(x(position()), 0, 1.5, h); }
}
function draw() { if (!S?.peaks || $("split").hidden) return; paint($("overview"), 0, S.duration, false); paint($("detail"), S.from, S.span, true); }

const timeAt = e => { const r = $("detail").getBoundingClientRect(); return S.from + (e.clientX - r.left) / r.width * S.span; };
function edgeAt(e) {
  const near = 7 / $("detail").clientWidth * S.span, t = timeAt(e); let best = null;
  S.songs.forEach((s, i) => ["start", "end"].forEach(k => { const d = Math.abs(s[k] - t); if (d < near && (!best || d < best.d || (d === best.d && k === "start" && t > s[k]))) best = { i, k, d }; }));
  return best;
}
let drag = null;
$("detail").onpointerdown = e => { if (!S?.peaks) return; const edge = edgeAt(e); if (edge) { drag = edge; $("detail").setPointerCapture(e.pointerId); } else playFrom(timeAt(e)); };
$("detail").onpointermove = e => { if (!S?.peaks) return; if (drag) { setEdge(drag.i, drag.k, timeAt(e)); draw(); } else $("detail").style.cursor = edgeAt(e) ? "ew-resize" : "pointer"; };
$("detail").onpointerup = $("detail").onpointercancel = () => { if (drag) { drag = null; changed(); } };
$("detail").addEventListener("wheel", e => {
  if (!S?.peaks) return; e.preventDefault();
  if (e.ctrlKey || Math.abs(e.deltaY) > Math.abs(e.deltaX)) zoom(Math.exp(e.deltaY * 0.004), timeAt(e));
  else { S.from = Math.max(0, Math.min(S.from + e.deltaX / $("detail").clientWidth * S.span, S.duration - S.span)); draw(); }
}, { passive: false });
$("overview").onpointerdown = e => { if (S?.peaks) { const r = $("overview").getBoundingClientRect(); show((e.clientX - r.left) / r.width * S.duration); } };

$("zoom-in").onclick = () => zoom(0.5); $("zoom-out").onclick = () => zoom(2);
$("split-play").onclick = () => state?.track?.id === S.id ? act("toggle") : playFrom(S.from);
$("cut-here").onclick = () => {
  const t = here(), i = S.songs.findIndex(s => t > s.start + 1 && t < s.end - 1);
  if (i < 0) return message("Put the playhead inside a song first.", true);
  S.songs.splice(i + 1, 0, { start: t, end: S.songs[i].end, title: "", include: true }); S.songs[i].end = t; delete S.songs[i].heard; delete S.songs[i].suggestions; changed(); message("");
};
$("new-song").onclick = () => {
  const t = here(); if (S.songs.some(s => t >= s.start && t < s.end)) return message("There is already a song here: use Split at playhead.", true);
  const next = S.songs.find(s => s.start > t)?.start ?? S.duration;
  if (next - t < 1) return message("There is no room for a song here.", true);
  S.songs.push({ start: t, end: next, title: "", include: true }); changed(); message("");
};
$("detect").onclick = () => { if (!S.songs.length || confirm("Find the songs again? This replaces the cuts you have now.")) detect().catch(e => message(e.message, true)); };
// Titles from the sung words: the untitled songs, or all of them when every one has a title.
const untitled = () => { const on = S.songs.filter(s => s.include), empty = on.filter(s => !s.title.trim()); return empty.length ? empty : on; };
let listening = false;
$("titles").onclick = () => {
  if (listening) { splitApi("stop").catch(() => {}); return message("Stopping…"); }
  if (!untitled().length) return message("No song is ticked.", true);
  $("model-note").hidden = S.speechReady; $("titles-dlg").showModal();
};
$("titles-ok").onclick = async () => {
  $("titles-dlg").close();
  const mine = S, songs = untitled(); let seen = 0;
  lock(true); listening = true; $("titles").disabled = false; $("titles").textContent = "Stop"; $("songs").inert = true;
  try {
    let j = await splitApi("titles", { songs });
    for (;;) {
      for (; seen < j.titles.length; seen++) Object.assign(songs[seen], { heard: j.titles[seen].heard, suggestions: j.titles[seen].suggestions });
      if (S !== mine) return;
      drawSongs();
      if (j.error) throw new Error(j.error);
      if (j.step === "titled") break;
      message(j.step === "model" ? `Downloading the speech model… ${Math.round(j.progress * 100)}%` : `Listening to song ${Math.min(seen + 1, songs.length)} of ${songs.length}…`);
      await wait(500); if (S !== mine) return; j = await splitApi("status");
    }
    S.speechReady = true;
    const got = songs.filter(s => s.suggestions?.length), open = got.filter(s => !s.title.trim());
    message(`Suggestions for ${got.length} of ${songs.length} songs. Check them: they can be wrong.`);
    if (open.length) $("split-msg").append(" ", el("button", { textContent: "Use the first ones", onclick: () => { open.forEach(s => s.title ||= s.suggestions[0].title); changed(); message("Titles filled in. Check them before exporting."); } }));
  } catch (e) { if (S === mine) message(e.message, true); }
  finally { listening = false; $("titles").textContent = "Suggest titles"; $("songs").inert = false; if (S === mine) { lock(false); save(); } }
};
$("s-artist").oninput = $("s-album").oninput = save;
// Copied M4A can't change volume: with fades it is saved as Apple Lossless.
function fadeNote() {
  const same = $("format").options[0], m4a = same.textContent.includes("(M4A"), on = +$("fade-in").value || +$("fade-out").value;
  if (m4a) same.textContent = on ? "Same as original (M4A, lossless for the fades: larger files)" : "Same as original (M4A)";
}
$("fade-in").onchange = $("fade-out").onchange = () => { fadeNote(); save(); };
$("setlist-btn").onclick = () => $("setlist-dlg").showModal();
$("setlist-ok").onclick = () => {
  const titles = $("setlist").value.split("\n").map(l => l.replace(/^\s*\d+\s*[.)\-:]\s*/, "").trim()).filter(Boolean), songs = S.songs.filter(s => s.include);
  songs.forEach((s, i) => { if (titles[i]) s.title = titles[i]; });
  $("setlist-dlg").close(); changed();
  message(titles.length === songs.length ? "Titles filled in." : `${titles.length} titles for ${songs.length} songs: check where they stop matching.`, titles.length !== songs.length);
};
// A record: its track list, and the cuts from the track lengths.
let recordJob = 0;
async function recordWork(more, busy) {
  const mine = S, job = ++recordJob;
  let j = await splitApi("record", more);
  for (;;) {
    if (S !== mine || job !== recordJob) return null;
    if (j.error) throw new Error(j.error);
    if (!["searching", "placing"].includes(j.step)) return j;
    busy(); await wait(300); if (S !== mine || job !== recordJob) return null; j = await splitApi("status");
  }
}
const recordNote = (t, bad) => { $("r-msg").textContent = t; $("r-msg").classList.toggle("error", !!bad); };
// The search is shared with the tag editor. recordFor: what it is for, how to search and stop, and what to do with the edition.
let recordFor = null;
function openRecord(use) {
  recordFor = use; $("r-about").textContent = use.about; $("editions").replaceChildren(); recordNote("");
  $("r-record").value = use.record || ""; $("r-artist").value = use.artist || "";
  $("record-dlg").showModal(); $("r-record").focus();
}
$("record-btn").onclick = () => openRecord({ about: "titles, and the track lengths to place the cuts", artist: $("s-artist").value,
  search: (names, busy) => recordWork(names, busy), stop: () => { recordJob++; return splitApi("stop"); }, pick: id => placeRecord(id, "") });
$("record-dlg").addEventListener("close", () => { if ($("r-search").disabled) { recordFor.stop().catch(() => {}); } });
$("record-form").onsubmit = async e => {
  e.preventDefault(); $("editions").replaceChildren(); $("r-search").disabled = true;
  try {
    const j = await recordFor.search({ record: $("r-record").value, artist: $("r-artist").value }, () => recordNote("Searching… MusicBrainz is often busy, so this can take a while."));
    if (j?.editions) {
      recordNote(j.editions.length ? "Choose your edition. If unsure, any with the same tracks will do." : "Nothing found. Check the spelling, or leave the artist empty.");
      $("editions").replaceChildren(...j.editions.map(x => el("button", { onclick: () => { $("record-dlg").close(); recordFor.pick(x.id, x); } },
        el("span", { textContent: `${x.title} – ${x.artist}` }), el("small", { className: "dim", textContent: x.about }))));
    }
  } catch (x) { recordNote(x.message, true); }
  $("r-search").disabled = false;
};
async function placeRecord(edition, side) {
  const mine = S, on = S.songs.filter(s => s.include), before = JSON.stringify(body()); lock(true); $("songs").inert = true;
  try {
    const p = (await recordWork({ edition, side, cuts: on.length }, () => message("Getting the track list and placing the songs…")))?.placed;
    if (!p) return;
    if (p.timed) S.songs = p.songs;
    else p.songs.forEach((x, i) => { if (on[i]) Object.assign(on[i], { title: x.title, track: x.track }); });
    $("s-artist").value = p.artist; $("s-album").value = p.album; changed();
    const what = p.choices.find(c => c.key === p.side).label;
    if (p.timed) message(p.fits ? `${what}: ${p.songs.length} songs placed. Check the cuts.` : `${what}: the track lengths don't fit this recording well. Try another side or edition.`, !p.fits);
    else message(`${p.listed ? "The recording is too short for this edition" : "This edition has no track lengths"}, so only the titles were filled in: ${p.songs.length} titles for ${on.length} songs.`, !p.fits);
    if (p.choices.length > 1) $("split-msg").append(" ", el("select", { ariaLabel: "What was recorded", onchange: e => placeRecord(edition, e.target.value) },
      ...p.choices.map(c => el("option", { value: c.key, textContent: c.label, selected: c.key === p.side }))));
    $("split-msg").append(" ", el("button", { textContent: "Undo", onclick: () => {
      const b = JSON.parse(before); S.songs = b.songs; $("s-artist").value = b.artist; $("s-album").value = b.album; changed(); message("Your earlier cuts are back.");
    } }));
  } catch (e) { if (S === mine) message(e.message, true); }
  finally { $("songs").inert = false; if (S === mine) lock(false); }
}
$("export").onclick = async () => {
  const mine = S; clearTimeout(saveTimer); lock(true);
  try {
    let j = await splitApi("export", { ...body(), format: $("format").value });
    while (j.step === "exporting") {
      if (j.error) throw new Error(j.error);
      message(`Exporting… ${j.files.length} done`); await wait(300); if (S !== mine) return; j = await splitApi("status");
    }
    if (S !== mine) return;
    message(`${j.files.length} songs saved in “${j.folder.split("/").pop()}”, next to the recording.`);
    $("split-msg").append(" ", el("button", { textContent: "Show in Finder", onclick: () => splitApi("show") }));
  } catch (e) { if (S === mine) message(e.message, true); }
  if (S === mine) lock(false);
};
function closeSplit() {
  clearTimeout(saveTimer);
  splitApi("stop").catch(() => {});
  // Changes from other Macs to this recording may come in once its cuts are saved.
  const id = S.id, saved = S.peaks ? splitApi("save", body()).catch(fail) : Promise.resolve();
  saved.then(() => { if (S?.id !== id) api("split/close", { id }).catch(() => {}); });
  $("split-edit").hidden = true; $("split-pick").hidden = false; S = null; drawPickers();
}
$("split-back").onclick = closeSplit;
addEventListener("resize", draw);
setInterval(() => { if (S?.peaks) { $("split-play").textContent = state?.playing && state.track?.id === S.id ? "Pause" : "Play"; if (!drag) draw(); } }, 200);
