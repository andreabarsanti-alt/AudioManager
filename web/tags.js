"use strict";
// The tag editor (Mac window only): the files of one folder. Uses api, el, clock and tracks from app.js, openRecord from split.js.
let T = null;   // { files: [{ id, file, duration, problem, tags, was, on }], release, match, last }
let tagJob = 0;
const FIELDS = ["title", "artist", "album", "albumArtist", "year", "track"], SHARED = ["artist", "album", "albumArtist", "year"];
const tagApi = (what, body = {}) => api("tags/" + what, body);
const tagNote = (t, bad) => { $("tags-msg").textContent = t; $("tags-msg").classList.toggle("error", !!bad); };
const ticked = () => T.files.filter(f => f.on);
const changes = f => Object.fromEntries(FIELDS.filter(k => f.tags[k].trim() !== f.was[k]).map(k => [k, f.tags[k].trim()]));
const changedFiles = () => T.files.filter(f => Object.keys(changes(f)).length);

async function openTags(track) {
  // Open already with something typed or being saved: as it was left.
  if (T && (T.busy || changedFiles().length && T.files.some(f => f.id === track.id))) return setMode("tags");
  if (T && !closeTags()) return;
  T = { files: [], release: null, match: {}, last: null };
  const mine = T;
  $("tags-pick").hidden = true; $("tags-edit").hidden = false; setMode("tags"); $("tags-name").textContent = track.folder; $("tag-rows").replaceChildren(); tagNote("Reading the tags…"); drawShared();
  try {
    const list = await tagApi("open", { id: track.id }); if (T !== mine) return;
    T.files = list.map(f => { const was = Object.fromEntries(FIELDS.map(k => [k, f.tags[k] || ""])); return { ...f, was, tags: { ...was } }; });
    // Start with the album this file belongs to.
    const first = T.files.find(f => f.id === track.id);
    for (const f of T.files) f.on = !f.problem && (f === first || !!first.was.album && f.was.album === first.was.album);
    tagNote(""); drawTags();
  } catch (e) { if (T === mine) tagNote(e.message, true); }
}
function drawTags() {
  const r = T.release;
  $("tag-rows").replaceChildren(...T.files.map((f, i) => {
    const field = (k, name) => el("input", { value: f.tags[k], className: f.tags[k].trim() !== f.was[k] ? "changed" : "", disabled: !!f.problem, placeholder: name, ariaLabel: `${name} of ${f.file}`,
      oninput: e => { f.tags[k] = e.target.value; e.target.classList.toggle("changed", f.tags[k].trim() !== f.was[k]); drawShared(); } });
    const pick = r && !f.problem && f.on ? el("select", { ariaLabel: `Track of the record for ${f.file}`, onchange: e => { T.match[f.id] = e.target.value === "" ? undefined : +e.target.value; fill(f); drawTags(); } },
      el("option", { value: "", textContent: "No track" }),
      ...r.tracks.map((t, n) => el("option", { value: n, selected: T.match[f.id] === n, textContent: `${t.label} ${t.title}${t.seconds ? ` (${clock(t.seconds)})` : ""}` }))) : "";
    return el("div", { className: "row" + (f.on ? "" : " off") },
      el("input", { type: "checkbox", checked: f.on, disabled: !!f.problem, ariaLabel: `Include ${f.file}`, onchange: e => { f.on = e.target.checked; drawTags(); } }),
      field("track", "No."), field("title", "Title"), field("artist", "Artist"),
      el("div", { className: "file" }, el("div", { className: "cut dim", textContent: f.file, title: f.file }), f.problem ? el("small", { className: "error", textContent: f.problem }) : "", pick),
      el("span", { className: "num dim", textContent: clock(f.duration) }));
  }));
  drawShared();
}
// The fields above the list: what the ticked files have in common; typing changes them all.
function drawShared() {
  const on = ticked();
  for (const k of SHARED) {
    const x = $("tag-" + k), all = new Set(on.map(f => f.tags[k]));
    if (document.activeElement !== x) x.value = all.size === 1 ? [...all][0] : "";
    x.placeholder = all.size > 1 ? "Several" : ""; x.disabled = !on.length;
  }
  $("tags-all").checked = on.length > 0 && T.files.every(f => f.on || f.problem);
  $("tags-all").indeterminate = on.length > 0 && !$("tags-all").checked;
  const n = changedFiles().length;
  $("tags-save").textContent = n ? `Save ${n} file${n === 1 ? "" : "s"}` : "Save"; $("tags-save").disabled = !n;
  $("tags-record").disabled = !on.length;
}
for (const k of SHARED) $("tag-" + k).oninput = e => { for (const f of ticked()) f.tags[k] = e.target.value; drawTags(); };
$("tags-all").onchange = e => { for (const f of T.files) f.on = e.target.checked && !f.problem; drawTags(); };

function fill(f) {
  const r = T.release, t = r.tracks[T.match[f.id]];
  // Without a track, back to the file's own tags.
  Object.assign(f.tags, t ? { title: t.title, artist: t.artist, album: r.album, albumArtist: r.artist, year: r.year || f.tags.year, track: `${t.number}/${r.tracks.length}` } : f.was);
}
async function tagWork(what, body, busy) {
  const mine = T, job = ++tagJob;
  let j = await tagApi(what, body);
  for (;;) {
    if (T !== mine || job !== tagJob) return null;
    if (j.error) throw new Error(j.error);
    if (!["searching", "looking", "saving"].includes(j.step)) return j;
    busy(j); await wait(250); if (T !== mine || job !== tagJob) return null; j = await tagApi("status");
  }
}
const lockTags = on => { if (T) T.busy = on; $("tag-rows").inert = on; document.querySelectorAll("#tags .tools button, #tags .tools input, #tags-back").forEach(b => b.disabled = on); if (!on && T) drawShared(); };
$("tags-record").onclick = () => openRecord({
  about: "titles, artist, album, year and track numbers", record: $("tag-album").value, artist: $("tag-albumArtist").value || $("tag-artist").value,
  search: (names, busy) => tagWork("search", names, busy), stop: () => { tagJob++; return tagApi("stop"); },
  pick: async edition => {
    const mine = T, on = ticked(); lockTags(true);
    try {
      const files = on.map(f => ({ id: f.id, title: f.tags.title || f.file.replace(/\.[^.]*$/, "").replace(/^\d+[\s.\-]+/, ""), track: f.tags.track, duration: f.duration }));
      const r = (await tagWork("edition", { edition, files }, () => tagNote("Getting the track list…")))?.release;
      if (!r) return;
      T.release = r; T.match = r.match; on.forEach(f => { if (r.match[f.id] !== undefined) fill(f); }); drawTags();
      const n = Object.keys(r.match).length;
      tagNote(`${n} of ${on.length} files matched. Check them, then save: nothing is written yet.`, n < on.length);
    } catch (e) { if (T === mine) tagNote(e.message, true); }
    finally { lockTags(false); }
  } });

async function writeTags(list, done) {
  const mine = T; lockTags(true);
  try {
    const j = await tagWork("save", { files: list }, s => tagNote(`Saving… ${s.done} of ${list.length}`));
    if (!j) return;
    // Read again: what counts is what is in the files.
    const now = await tagApi("open", { id: list[0].id }); if (T !== mine) return;
    const undo = list.map(c => ({ id: c.id, tags: Object.fromEntries(Object.keys(c.tags).map(k => [k, T.files.find(f => f.id === c.id).was[k]])) }));
    for (const x of now) { const f = T.files.find(f => f.id === x.id); if (!f || !list.some(c => c.id === x.id)) continue; const typed = { ...f.tags };
      for (const k of FIELDS) f.was[k] = x.tags[k] || "";
      f.tags = j.problems.some(p => p.startsWith(f.file + ":")) ? typed : { ...f.was }; }
    drawTags(); tagNote(j.problems.length ? `${j.done} saved. ${j.problems.join(" ")}` : done(j.done), j.problems.length > 0);
    return undo;
  } catch (e) { if (T === mine) tagNote(e.message, true); }
  finally { lockTags(false); refresh(); }
}
$("tags-save").onclick = async () => {
  const undo = await writeTags(changedFiles().map(f => ({ id: f.id, tags: changes(f) })), n => `Tags saved in ${n} file${n === 1 ? "" : "s"}. The sound is unchanged.`);
  if (undo) $("tags-msg").append(" ", el("button", { textContent: "Undo", onclick: () => writeTags(undo, () => "The earlier tags are back.") }));
};
function closeTags() {
  if (changedFiles().length && !confirm(`Leave the tags of “${$("tags-name").textContent}” without saving the changes?`)) return false;
  tagJob++; tagApi("stop").catch(() => {}); $("tags-edit").hidden = true; $("tags-pick").hidden = false; T = null; drawPickers(); return true;
}
$("tags-back").onclick = closeTags;
