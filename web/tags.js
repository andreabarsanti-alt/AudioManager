"use strict";
// The tag editor (Mac window only): any files of the library, in a table, with tools for many at once. Nothing is written before Save.
// Uses api, el, clock and tracks from app.js, picture and openMenu from library.js, openRecord and wait from split.js.
// T: { files: [{ id, file, place, duration, problem, tags, was, on }], list: the ones shown, release, match, done, undone, sort }
let T = null, tagJob = 0;
const LABEL = { track: "No.", disc: "Disc", title: "Title", artist: "Artist", album: "Album", albumArtist: "Album artist", year: "Year", genre: "Genre", composer: "Composer", comment: "Comment" };
const FIELDS = Object.keys(LABEL), ALL = [...FIELDS, "cover"], TEXT = ["title", "artist", "album", "albumArtist", "genre", "composer", "comment"], ONE = ["track", "title"];
const tagApi = (what, body = {}) => api("tags/" + what, body);
const tagNote = (t, bad) => { $("tags-msg").textContent = t; $("tags-msg").classList.toggle("error", !!bad); };
const ticked = () => T.list.filter(f => f.on);          // what the tools work on: ticked, and not hidden by the filter
const value = (f, k) => k === "cover" ? f.tags.cover : f.tags[k].trim(), isChanged = (f, k) => value(f, k) !== f.was[k];
const changedFiles = () => T.files.filter(f => ALL.some(k => isChanged(f, k)));
const files = n => count(n, "file");
// What Save sends. The cover goes by its name; "" removes it.
function change(f) { const c = { id: f.id, tags: Object.fromEntries(FIELDS.filter(k => isChanged(f, k)).map(k => [k, value(f, k)])) }; if (isChanged(f, "cover")) c.cover = f.tags.cover; return c; }

function openTags(track) {
  const list = track.of ? track.of.tracks : tracks.filter(t => !t.of && t.folderId === track.folderId);
  return openTagFiles(list, track.of ? track.of.name : track.folder, track.of ? null : track);
}
/// `only`: the one to tick; otherwise all.
async function openTagFiles(list, name, only) {
  if (T?.busy) return setMode("tags");
  if (T && changedFiles().length && list.some(t => T.files.some(f => f.id === t.id))) return setMode("tags");      // as it was left
  if (T && !closeTags()) return;
  T = { files: [], list: [], release: null, match: {}, done: [], undone: [], sort: null };
  const mine = T;
  $("tags-pick").hidden = true; $("tags-edit").hidden = false; $("tag-find").value = ""; $("tag-show").value = "all"; setMode("tags"); $("tags-name").textContent = name; $("tag-rows").replaceChildren(); tagNote("Reading the tags…"); drawPanel();
  try {
    const j = await tagWork("open", { ids: list.map(t => t.id) }, s => tagNote(`Reading the tags… ${s.done} of ${list.length}`)); if (!j || T !== mine) return;
    T.files = j.files.map(f => { const was = tagsOf(f); return { ...f, was, tags: { ...was }, on: !f.problem && (!only || f.id === only.id) }; });
    tagNote(""); drawTags();
  } catch (e) { if (T === mine) tagNote(e.message, true); }
}
const tagsOf = f => ({ ...Object.fromEntries(FIELDS.map(k => [k, f.tags[k] || ""])), cover: f.cover });

// MARK: changing, with undo

/// Every change goes through here. Changes with the same `key`, one after the other (typing), are undone together.
function edit(list, make, key) {
  const step = new Map();
  for (const f of list) { if (f.problem) continue; const was = { ...f.tags }; Object.assign(f.tags, make(f)); if (ALL.some(k => f.tags[k] !== was[k])) step.set(f, [was, { ...f.tags }]); }
  if (!step.size) return 0;
  const last = T.done.at(-1);
  if (key && last?.key === key) for (const [f, [was, now]] of step) { if (last.step.has(f)) last.step.get(f)[1] = now; else last.step.set(f, [was, now]); }
  else T.done.push({ key, step });
  T.undone = []; refreshRows([...step.keys()]); return step.size;
}
function travel(from, to, side) {
  const x = from.pop(); if (!x) return;
  x.key = null; to.push(x); for (const [f, both] of x.step) f.tags = { ...both[side] };
  refreshRows([...x.step.keys()]);
}
$("tag-undo").onclick = () => travel(T.done, T.undone, 0);
$("tag-redo").onclick = () => travel(T.undone, T.done, 1);

// MARK: the table

const MISSING = { title: "a title", artist: "an artist", album: "an album", track: "a number", year: "a year", genre: "a genre", cover: "a cover" };
$("tag-show").append(...[["all", "All files"], ["changed", "Changed"], ...Object.entries(MISSING).map(([k, n]) => ["no-" + k, "Without " + n]), ["problem", "Can't be changed"]].map(([value, textContent]) => el("option", { value, textContent })));
const byField = k => k === "file" ? (a, b) => collator.compare(a.place + "/" + a.file, b.place + "/" + b.file) : k === "length" ? (a, b) => a.duration - b.duration : k === "kbps" ? (a, b) => a.quality.kbps - b.quality.kbps : k === "format" ? (a, b) => byName(a.quality.format, b.quality.format) || b.quality.kbps - a.quality.kbps : (a, b) => !value(a, k) - !value(b, k) || collator.compare(value(a, k), value(b, k));
function drawTags() {
  const words = $("tag-find").value.toLowerCase().split(/\s+/).filter(Boolean), show = $("tag-show").value;
  T.list = T.files.filter(f => {
    const all = FIELDS.map(k => f.tags[k]).join(" ").toLowerCase() + " " + `${f.place}/${f.file} ${f.quality.format}`.toLowerCase();
    return words.every(w => all.includes(w)) && (show === "all" || (show === "changed" ? ALL.some(k => isChanged(f, k)) : show === "problem" ? f.problem : !value(f, show.slice(3))));
  });
  if (T.sort) { const by = byField(T.sort.k); T.list.sort((a, b) => by(a, b) * (T.sort.down ? -1 : 1)); }
  const head = (k, name) => el("th", { scope: "col", className: "c-" + k, ariaSort: T.sort?.k === k ? (T.sort.down ? "descending" : "ascending") : "none" }, el("button", { className: "plain" + (T.sort?.k === k ? " on" : ""), textContent: name + (T.sort?.k === k ? (T.sort.down ? " ↓" : " ↑") : ""),
    onclick: () => { T.sort = T.sort?.k !== k ? { k, down: false } : T.sort.down ? null : { k, down: true }; drawTags(); } }));
  const all = el("input", { type: "checkbox", id: "tags-all", ariaLabel: "Tick all the files shown", onchange: e => { for (const f of T.list) f.on = e.target.checked && !f.problem; refreshRows(T.list); } });
  const body = el("tbody", {}, ...T.list.slice(0, LIMIT).map(f => { f.row = null; return rowOf(f); }));
  for (const f of T.list.slice(LIMIT)) f.row = null;
  const table = el("table", {}, el("thead", {}, el("tr", {}, el("th", { className: "c-on" }, all), el("th", { className: "c-cover" }), ...(T.release ? [el("th", { className: "c-match", textContent: "Track of the record" })] : []), ...FIELDS.map(k => head(k, LABEL[k])), head("format", "Format"), head("kbps", "kbps"), head("length", "Length"), head("file", "File"))), body);
  $("tag-rows").replaceChildren(table, ...(T.list.length > LIMIT ? [el("p", { className: "dim about", textContent: `Only the first ${LIMIT} of ${T.list.length} files are listed. The tools change all the ticked ones.` })] : []), ...(T.list.length ? [] : [el("p", { className: "dim empty", textContent: T.files.length ? "No file fits the filter." : "" })]));
  drawPanel();
}
function rowOf(f) {
  const cell = k => { const td = el("td", { className: "c-" + k, tabIndex: -1 }); td.dataset.k = k; return td; }, r = T.release;
  const pick = !r ? [] : [el("td", { className: "c-match" }, f.problem ? "" : el("select", { ariaLabel: `Track of the record for ${f.file}`, onchange: e => { T.match[f.id] = e.target.value === "" ? undefined : +e.target.value; edit([f], fromRelease); } },
    el("option", { value: "", textContent: "No track" }), ...r.tracks.map((t, n) => el("option", { value: n, selected: T.match[f.id] === n, textContent: `${t.label} ${t.title}${t.seconds ? ` (${clock(t.seconds)})` : ""}` }))))];
  f.row = el("tr", {}, el("td", { className: "c-on" }, el("input", { type: "checkbox", disabled: !!f.problem, ariaLabel: `Tick ${f.file}`, onclick: e => tick_(f, e) })), el("td", { className: "c-cover" }), ...pick, ...FIELDS.map(cell),
    el("td", { className: "c-format dim", textContent: f.quality.format, title: quality(f.quality) }), el("td", { className: "c-kbps num dim", textContent: f.quality.kbps || "", title: quality(f.quality) }), el("td", { className: "c-length num dim", textContent: clock(f.duration) }), el("td", { className: "c-file dim", title: `${f.place}/${f.file}` }));
  f.row.file = f; fillRow(f); return f.row;
}
function fillRow(f) {
  if (!f.row) return;
  f.row.classList.toggle("off", !f.on); f.row.querySelector(".c-on input").checked = f.on;
  for (const td of f.row.querySelectorAll("[data-k]")) { const k = td.dataset.k; if (td.textContent !== f.tags[k] || td.firstElementChild) td.textContent = f.tags[k]; td.title = f.tags[k]; td.classList.toggle("changed", isChanged(f, k)); }
  const c = f.row.querySelector(".c-cover"); if (c.dataset.now !== f.tags.cover) { c.dataset.now = f.tags.cover; c.replaceChildren(f.tags.cover ? picture("", "tags/cover/" + f.tags.cover) : ""); }
  c.classList.toggle("changed", isChanged(f, "cover"));
  const file = f.row.querySelector(".c-file"); file.replaceChildren(f.file, ...(f.problem ? [el("small", { className: "error", textContent: f.problem })] : []));
}
function refreshRows(list) { list.forEach(fillRow); drawPanel(); }
let lastTick = null;
function tick_(f, e) {      // with Shift: everything from the last one ticked
  const a = T.list.indexOf(lastTick), b = T.list.indexOf(f), some = e.shiftKey && a >= 0 ? T.list.slice(Math.min(a, b), Math.max(a, b) + 1) : [f];
  for (const x of some) x.on = e.target.checked && !x.problem;
  lastTick = f; refreshRows(some);
}
for (const x of ["tag-find", "tag-show"]) $(x).oninput = () => drawTags();

// Cells work as in a spreadsheet: click or type to change, Return and Tab go on, pasted lines fill the cells below.
const cellOf = e => { const td = e.target.closest("td[data-k]"); return td && !td.parentElement.file.problem ? td : null; };
function editCell(td, text) {
  const f = td.parentElement.file, k = td.dataset.k, long = k === "comment"; if (td.firstElementChild) return;
  const box = el(long ? "textarea" : "input", { value: text ?? f.tags[k], ariaLabel: `${LABEL[k]} of ${f.file}` }); let open = true;
  const done = keepIt => { if (!open) return; open = false; const v = box.value; td.textContent = f.tags[k]; if (keepIt) edit([f], () => ({ [k]: v })); };
  box.onblur = () => done(true);
  box.onkeydown = e => {
    e.stopPropagation(); if (e.isComposing) return;
    if (e.key === "Escape") { done(false); td.focus(); } else if (e.key === "Enter" && !(long && e.shiftKey)) { e.preventDefault(); done(true); go(td, 1, 0); } else if (e.key === "Tab") { e.preventDefault(); done(true); go(td, 0, e.shiftKey ? -1 : 1); }
  };
  td.replaceChildren(box); box.focus(); if (text === undefined) box.select();
}
function go(td, down, right) {
  const rows = [...td.closest("tbody").rows], r = rows.indexOf(td.parentElement), k = FIELDS.indexOf(td.dataset.k) + right;
  const next = rows[r + down + (k < 0 ? -1 : k >= FIELDS.length ? 1 : 0)]?.querySelector(`[data-k="${FIELDS[(k + FIELDS.length) % FIELDS.length]}"]`);
  (next || td).focus(); (next || td).scrollIntoView({ block: "nearest", inline: "nearest" });
}
$("tag-rows").onclick = e => { const td = cellOf(e); if (td) editCell(td); };
$("tag-rows").onkeydown = e => {
  const td = cellOf(e); if (!td || e.target !== td) return;
  const to = { ArrowDown: [1, 0], ArrowUp: [-1, 0], ArrowRight: [0, 1], ArrowLeft: [0, -1], Tab: [0, e.shiftKey ? -1 : 1] }[e.key];
  if (to) { e.preventDefault(); go(td, ...to); } else if (e.metaKey || e.ctrlKey) return;
  else if (e.key === "Enter" || e.key === "F2") { e.preventDefault(); editCell(td); } else if (e.key === "Backspace" || e.key === "Delete") { e.preventDefault(); edit([td.parentElement.file], () => ({ [td.dataset.k]: "" })); }
  else if (e.key.length === 1 && !e.altKey) { e.preventDefault(); editCell(td, e.key); }
  e.stopPropagation();
};
// WebKit offers Copy and Paste outside text fields only when these are stopped.
for (const x of ["beforecopy", "beforepaste"]) $("tag-rows").addEventListener(x, e => { const td = cellOf(e); if (td && !td.firstElementChild) e.preventDefault(); });
$("tag-rows").addEventListener("paste", e => {
  const td = cellOf(e); if (!td || td.firstElementChild) return;
  e.preventDefault(); const lines = e.clipboardData.getData("text").replace(/\r/g, "").replace(/\n+$/, "").split("\n").map(l => l.split("\t")), at = T.list.indexOf(td.parentElement.file), k = FIELDS.indexOf(td.dataset.k);
  const some = T.list.slice(at, at + lines.length), n = edit(some, f => Object.fromEntries(lines[some.indexOf(f)].slice(0, FIELDS.length - k).map((v, i) => [FIELDS[k + i], v])));
  if (n) tagNote(`Pasted into ${files(n)}.`);
});
$("tag-rows").addEventListener("copy", e => { const td = cellOf(e); if (td && !td.firstElementChild && !String(getSelection())) { e.preventDefault(); e.clipboardData.setData("text/plain", td.parentElement.file.tags[td.dataset.k]); } });
$("tag-rows").oncontextmenu = e => {
  const tr = e.target.closest("tbody tr"), td = cellOf(e); if (!tr || e.target.matches("input,textarea,select")) return;
  e.preventDefault(); const f = tr.file, k = td?.dataset.k, on = ticked();
  openMenu(td || tr, e.clientX, e.clientY, [...(td && on.length ? [[`Copy this ${LABEL[k].toLowerCase()} to ${on.length} ticked`, () => edit(on, () => ({ [k]: f.tags[k] }))], [`Clear ${LABEL[k].toLowerCase()} in ${on.length} ticked`, () => edit(on, () => ({ [k]: "" }))]] : []),
    ...(f.tags.cover && on.length ? [[`Copy this cover to ${on.length} ticked`, () => edit(on, () => ({ cover: f.tags.cover }))]] : []),
    ["Play", () => act("playList", { ids: T.list.map(x => x.id), id: f.id })], ["Show in Finder", () => api("reveal", { id: f.id }).catch(fail)]]);
};

// MARK: the panel: what the ticked files have in common; typing changes them all

$("tag-fields").append(...["title", "artist", "album", "albumArtist", "year", "genre", "track", "disc", "composer", "comment"].map(k => el("label", {}, el("span", { className: "dim", textContent: k === "track" ? "Number" : LABEL[k] }),
  el(k === "comment" ? "textarea" : "input", { id: "tag-" + k, rows: 2, oninput: e => { const v = e.target.value; edit(ticked(), () => ({ [k]: v }), "panel " + k); }, onchange: () => { const last = T?.done.at(-1); if (last) last.key = null; } }),
  el("button", { className: "plain clear", id: "clear-" + k, textContent: "Clear", title: `Clear ${LABEL[k].toLowerCase()} in all the ticked files`, onclick: () => edit(ticked(), () => ({ [k]: "" })) }))));
function drawPanel() {
  const on = ticked(), same = k => { const all = new Set(on.map(f => f.tags[k])); return all.size === 1 ? [...all][0] : null; };
  $("tag-count").textContent = on.length ? `${on.length} of ${files(T.list.length)} ticked` : T.files.length ? "Tick files to change them together." : "";
  for (const k of FIELDS) {
    const x = $("tag-" + k), v = same(k), single = ONE.includes(k) && on.length > 1;
    if (document.activeElement !== x || v !== null && x.value !== v) x.value = v ?? "";
    x.placeholder = on.length > 1 && v === null ? "Several" : ""; x.disabled = !on.length || single; x.title = single ? "For one file at a time. In the table, or with the tools above, you can change many." : "";
    $("clear-" + k).hidden = single || !on.some(f => f.tags[k]);
  }
  const c = same("cover"), some = on.some(f => f.tags.cover), now = !on.length ? "" : c === null ? "several" : c, box = $("tag-cover");
  if (box.dataset.now !== now || !box.firstChild) { box.dataset.now = now; box.replaceChildren(c ? picture("", "tags/cover/" + c) : el("span", { className: "cover none", textContent: !on.length ? "" : c === null ? "Several covers" : "No cover" })); }
  $("cover-choose").disabled = $("cover-find").disabled = !on.length; $("cover-remove").disabled = !some;
  const all = $("tags-all"); if (all) { all.checked = on.length > 0 && T.list.every(f => f.on || f.problem); all.indeterminate = on.length > 0 && !all.checked; }
  const n = changedFiles().length;
  $("tags-save").textContent = n ? `Save ${files(n)}` : "Save"; $("tags-save").disabled = !n || !!T.busy;
  $("tag-undo").disabled = !T.done.length || !!T.busy; $("tag-redo").disabled = !T.undone.length || !!T.busy;
  for (const b of document.querySelectorAll("#tag-tools button")) b.disabled = !on.length || !!T.busy;
}
$("cover-choose").onclick = async () => {
  const mine = T; try { const r = await tagApi("cover/choose"); if (T === mine && r.cover) edit(ticked(), () => ({ cover: r.cover })); } catch (e) { if (T === mine) tagNote(e.message, true); }
};
$("cover-remove").onclick = () => edit(ticked(), () => ({ cover: "" }));

// MARK: tools: each shows what it would do before doing it

const PARTS = { track: "track", disc: "disc", title: "title", artist: "artist", album: "album", "album artist": "albumArtist", year: "year", genre: "genre", composer: "composer" };
const literal = s => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), baseName = f => f.file.replace(/\.[^.]*$/, "");
function readName(pattern) {
  const keys = [], shape = { track: "\\d{1,3}", disc: "\\d{1,2}", year: "\\d{4}" };
  const re = pattern.split(/(\{[^}]*\})/).map(x => {
    if (!/^\{.*\}$/.test(x)) return literal(x).replace(/\s+/g, "\\s*");
    const name = x.slice(1, -1).trim().toLowerCase(); if (name === "skip") return "[^/]*?";
    if (!PARTS[name]) throw new Error(`{${name}} is not known.`); if (keys.includes(PARTS[name])) throw new Error(`{${name}} is there twice.`);
    keys.push(PARTS[name]); return `(${shape[PARTS[name]] || "[^/]+?"})`;
  }).join("");
  if (!keys.length) throw new Error("Use at least one part, such as {title}.");
  const whole = new RegExp(`^\\s*${re}\\s*$`, "i"), folders = pattern.split("/").length - 1;
  return f => { const m = whole.exec([...f.place.split("/").slice(folders ? -folders : Infinity), baseName(f)].join("/")); return m ? Object.fromEntries(keys.map((k, i) => [k, k === "track" || k === "disc" ? String(+m[i + 1]) : m[i + 1].trim()])) : {}; };
}
function makeName(pattern, f) {
  let missing = null;
  const name = pattern.replace(/\{([^}]*)\}/g, (_, x) => { const k = PARTS[x.trim().toLowerCase()]; if (!k) throw new Error(`{${x}} is not known.`); let v = value(f, k); if (k === "track" || k === "disc") { v = v.split("/")[0]; if (k === "track" && v) v = v.padStart(2, "0"); } if (!v) missing = x; return v; });
  return missing ? { missing } : { name: name.replace(/[/:\\]/g, "-").trim() };
}
const CASES = { title: ["Every Word", s => s.toLowerCase().replace(/(^|[\s(["“/\-–])(\p{L})/gu, (_, a, b) => a + b.toUpperCase())], sentence: ["First word only", s => s.toLowerCase().replace(/\p{L}/u, x => x.toUpperCase())], upper: ["ALL CAPITALS", s => s.toUpperCase()], lower: ["all small", s => s.toLowerCase()] };
const textFields = first => [...(first ? [first] : []), ...TEXT.map(k => [k, LABEL[k]])], anyText = ["*", "Title, artist, album and album artist"], those = k => k === "*" ? ["title", "artist", "album", "albumArtist"] : [k];
const NAMES = "Parts: " + Object.keys(PARTS).map(x => `{${x}}`).join(" ");
const TOOLS = {
  number: { name: "Number tracks", about: "In the order of the table.", ask: [["again", "Start again for", "select", [["record", "Each album and disc"], ["folder", "Each folder"], ["never", "Never"]]], ["start", "First number", "number", 1], ["total", "Add the total (3/12)", "checkbox", true]],
    make(o) {
      const n = new Map(), list = ticked(), group = f => o.again === "folder" ? f.folderId : o.again === "never" ? "" : [f.tags.album, f.tags.albumArtist, f.tags.disc.split("/")[0]].join("\0").toLowerCase(), first = Math.max(1, Math.round(+o.start) || 1), size = new Map();
      for (const f of list) size.set(group(f), (size.get(group(f)) || 0) + 1);
      if (Math.max(...size.values()) + first - 1 > 999) throw new Error("Numbers go up to 999.");
      return f => { const g = group(f), i = n.get(g) ?? first; n.set(g, i + 1); return { track: o.total ? `${i}/${size.get(g) + first - 1}` : String(i) }; };
    } },
  replace: { name: "Find and replace", ask: [["where", "In", "select", textFields(anyText)], ["find", "Find", "text", ""], ["with", "Replace with", "text", ""], ["exact", "Match capitals", "checkbox", false], ["pattern", "Regular expression", "checkbox", false]],
    make(o) {
      if (!o.find) return () => ({});
      let re; try { re = new RegExp(o.pattern ? o.find : literal(o.find), o.exact ? "gu" : "giu"); } catch { throw new Error("This regular expression is not valid."); }
      return f => Object.fromEntries(those(o.where).map(k => [k, o.pattern ? f.tags[k].replace(re, o.with) : f.tags[k].replace(re, () => o.with)]));
    } },
  case: { name: "Capitals and spaces", ask: [["where", "In", "select", textFields(anyText)], ["to", "Capitals", "select", [["", "Leave as they are"], ...Object.entries(CASES).map(([k, [n]]) => [k, n])]], ["spaces", "Remove extra spaces", "checkbox", true], ["under", "Underscores to spaces", "checkbox", false]],
    make: o => f => Object.fromEntries(those(o.where).map(k => { let v = f.tags[k]; if (o.under) v = v.replace(/_/g, " "); if (o.spaces) v = v.replace(/[^\S\n]+/g, " ").trim(); return [k, o.to ? CASES[o.to][1](v) : v]; })) },
  copy: { name: "Copy a field", ask: [["from", "From", "select", FIELDS.map(k => [k, LABEL[k]]), "artist"], ["to", "To", "select", FIELDS.map(k => [k, LABEL[k]]), "albumArtist"], ["empty", "Only where it is empty", "checkbox", true]],
    make: o => f => o.empty && value(f, o.to) ? {} : { [o.to]: f.tags[o.from] } },
  names: { name: "Tags from file names", about: `Say how the files are named; a / stands for a folder. ${NAMES} and {skip}.`, ask: [["pattern", "Names look like", "text", "{track} - {title}", ["{track} {title}", "{track} - {title}", "{artist} - {title}", "{track} - {artist} - {title}", "{artist}/{album}/{track} {title}", "{artist} - {album}/{track} - {title}"]]], make: o => readName(o.pattern) },
  rename: { name: "Rename files", about: `Gives the files new names in their folders, at once. ${NAMES}.`, button: "Rename", ask: [["pattern", "New names", "text", "{track} {title}", ["{track} {title}", "{track} - {title}", "{artist} - {title}", "{disc}-{track} {title}"]]], names: true },
};
let tool = null;
const answers = () => Object.fromEntries(tool.ask.map(([k, , kind]) => [k, kind === "checkbox" ? $("ask-" + k).checked : $("ask-" + k).value]));
function openTool(id) {
  tool = TOOLS[id]; tool.last ??= {};
  $("tool-name").textContent = tool.name; $("tool-about").textContent = tool.about || ""; $("tool-ok").textContent = tool.button || "Change";
  $("tool-ask").replaceChildren(...tool.ask.map(([k, name, kind, given, more]) => {
    const was = tool.last[k], x = kind === "select" ? el("select", { id: "ask-" + k }, ...given.map(([value, textContent]) => el("option", { value, textContent, selected: value === (was ?? more ?? given[0][0]) })))
      : kind === "checkbox" ? el("input", { type: "checkbox", id: "ask-" + k, checked: was ?? given }) : el("input", { type: kind === "number" ? "number" : "text", id: "ask-" + k, value: was ?? given, autocomplete: "off", spellcheck: false });
    x.oninput = preview;
    if (kind !== "text" || !more) return el("label", { className: kind }, el("span", { textContent: name }), x);
    const list = el("select", { ariaLabel: "Usual ones", onchange: e => { if (e.target.value) { x.value = e.target.value; e.target.value = ""; preview(); } } }, el("option", { value: "", textContent: "Usual ones" }), ...more.map(m => el("option", { textContent: m })));
    return el("label", { className: "text" }, el("span", { textContent: name }), el("span", { className: "with" }, x, list));
  }));
  preview(); $("tool-dlg").showModal(); $("tool-ask").querySelector("input,select")?.focus();
}
function plan() {      // [file, { field: new value }], or for new names [file, name]
  const o = answers(), list = ticked();
  if (tool.names) return { skipped: list.filter(f => makeName(o.pattern, f).missing).length, all: list.map(f => [f, makeName(o.pattern, f).name]).filter(([f, n]) => n && n !== baseName(f)) };
  const make = tool.make(o); return { all: list.map(f => [f, make(f)]).map(([f, c]) => [f, Object.fromEntries(Object.entries(c).filter(([k, v]) => v !== f.tags[k]))]).filter(([, c]) => Object.keys(c).length) };
}
function preview() {
  let p; const box = $("tool-preview");
  try { p = plan(); } catch (e) { box.replaceChildren(el("p", { className: "error", textContent: e.message })); $("tool-ok").disabled = true; return; }
  const lines = p.all.slice(0, 50).flatMap(([f, c]) => tool.names ? [[baseName(f), c]] : Object.entries(c).map(([k, v]) => [f.tags[k] || `(no ${LABEL[k].toLowerCase()})`, v || "(empty)", `${LABEL[k]}, ${f.file}`]));
  box.replaceChildren(el("p", { className: "dim", textContent: (p.all.length ? `Changes ${p.all.length} of ${files(ticked().length)}:` : "This changes nothing.") + (p.skipped ? ` ${files(p.skipped)} left out, as a tag in the name is empty.` : "") }),
    ...lines.map(([was, now, about]) => el("div", { className: "line", title: about || "" }, el("span", { className: "cut dim", textContent: was }), el("span", { textContent: "→" }), el("span", { className: "cut", textContent: now }))), ...(p.all.length > 50 ? [el("p", { className: "dim", textContent: "and more" })] : []));
  $("tool-ok").disabled = !p.all.length;
}
$("tool-form").onsubmit = e => {
  e.preventDefault(); if ($("tool-ok").disabled) return;
  const p = plan(); tool.last = answers(); $("tool-dlg").close();
  if (tool.names) return renameFiles(p.all.map(([f, name]) => ({ id: f.id, name })), n => `${files(n)} renamed.`, true);
  const by = new Map(p.all); tagNote(`${tool.name}: ${files(edit([...by.keys()], f => by.get(f)))} changed. Nothing is written yet.`);
};
$("tag-tools").append(...Object.entries(TOOLS).map(([id, t]) => el("button", { textContent: t.name + "…", onclick: () => openTool(id) })));
async function renameFiles(list, say, back) {
  const mine = T, was = new Map(T.files.map(f => [f.id, baseName(f)])); lockTags(true);
  try {
    const j = await tagApi("rename", { files: list }); if (T !== mine) return;
    const undo = [];
    for (const x of j.files) { const f = T.files.find(f => f.id === x.id); undo.push({ id: x.now, name: was.get(x.id) }); T.match[x.now] = T.match[x.id]; f.id = x.now; f.file = x.file; }
    refreshRows(T.files); tagNote([say(j.files.length), ...j.problems].join(" "), j.problems.length > 0);
    if (back && undo.length) $("tags-msg").append(" ", el("button", { textContent: "Put the earlier names back", onclick: () => renameFiles(undo, () => "The earlier names are back.") }));
  } catch (e) { if (T === mine) tagNote(e.message, true); }
  finally { if (T === mine) lockTags(false); refresh(); }
}

// MARK: MusicBrainz

function fromRelease(f) {
  const r = T.release, t = r.tracks[T.match[f.id]], w = f.was;
  // Without a track, back to the file's own tags.
  const genre = t ? f.tags.genre || r.genre : f.tags.genre === r.genre ? w.genre : f.tags.genre;
  return { genre, ...(t ? { title: t.title, artist: t.artist, album: r.album, albumArtist: r.artist, year: r.year || f.tags.year, track: `${t.number}/${r.tracks.length}` } : { title: w.title, artist: w.artist, album: w.album, albumArtist: w.albumArtist, year: w.year, track: w.track }) };
}
async function tagWork(what, body, busy) {
  const mine = T, job = ++tagJob;
  let j = await tagApi(what, body);
  for (;;) {
    if (T !== mine || job !== tagJob) return null;
    if (j.error) throw Object.assign(new Error(j.error), { need: j.need });
    if (!["reading", "searching", "looking", "listening", "fetching", "saving"].includes(j.step)) return j;
    busy(j); await wait(j.step === "reading" ? 80 : 250); if (T !== mine || job !== tagJob) return null; j = await tagApi("status");
  }
}
const lockTags = on => { if (!T) return; T.busy = on; $("tag-rows").inert = $("tag-panel").inert = on; $("tags-back").disabled = on; drawPanel(); };
$("tags-record").onclick = () => openRecord({
  about: "titles, artist, album, year, genre, track numbers and cover", record: $("tag-album").value, artist: $("tag-albumArtist").value || $("tag-artist").value,
  search: (names, busy) => tagWork("search", names, busy), stop: () => { tagJob++; return tagApi("stop"); },
  pick: async edition => {
    const mine = T, on = ticked(); lockTags(true);
    try {
      const some = on.map(f => ({ id: f.id, title: f.tags.title || baseName(f).replace(/^\d+[\s.\-]+/, ""), track: f.tags.track, duration: f.duration }));
      const r = (await tagWork("edition", { edition, files: some }, () => tagNote("Getting the track list…")))?.release;
      if (!r) return;
      T.release = r; T.match = r.match; edit(on.filter(f => r.match[f.id] !== undefined), fromRelease); drawTags();
      const n = Object.keys(r.match).length, bare = on.filter(f => r.match[f.id] !== undefined && !f.tags.cover), about = n < on.length;
      const c = bare.length ? await getCovers([[bare, edition, r.group]]) : null; if (T !== mine) return;
      tagNote(`${n} of ${files(on.length)} matched${coverNote(c)}. Check them, then save: nothing is written yet.`, about);
    } catch (e) { if (T === mine) tagNote(e.message, true); }
    finally { if (T === mine) lockTags(false); }
  } });

// MARK: covers from the Cover Art Archive

/// `wanted`: [files, release, its group]. Gives { got: files with a new cover, error }; a failure never spoils the rest.
async function getCovers(wanted) {
  tagNote("Getting the cover…");
  try {
    const by = new Map(wanted.map(([, release, group]) => [release, { release, group: group || "" }])), j = await tagWork("cover/find", { releases: [...by.values()] }, () => {});
    if (!j) return null;
    let got = 0; const all = new Map(); for (const [list, release] of wanted) if (j.covers[release]) for (const f of list) all.set(f, j.covers[release]);
    got = edit([...all.keys()], f => ({ cover: all.get(f) })); return { got, error: "" };
  } catch (e) { return { got: 0, error: e.message }; }
}
const coverNote = c => !c ? "" : c.got ? `, cover found for ${files(c.got)}` : c.error ? `, but no cover: ${c.error.replace(/\.$/, "")}` : ", no cover found";
$("cover-find").onclick = () => openRecord({
  about: "cover, which comes from coverartarchive.org", record: $("tag-album").value, artist: $("tag-albumArtist").value || $("tag-artist").value,
  search: (names, busy) => tagWork("search", names, busy), stop: () => { tagJob++; return tagApi("stop"); },
  pick: async (edition, x) => {
    const mine = T, on = ticked(); lockTags(true);
    try { const c = await getCovers([[on, edition, x.group]]); if (T === mine && c) tagNote(c.error || (c.got ? `New cover for ${files(c.got)}. Nothing is written yet.` : "This edition has no cover there, or the files already have it. Try another edition."), !c.got); }
    finally { if (T === mine) lockTags(false); }
  } });

// MARK: recognising by sound (AcoustID)

let hear = null;      // { list: the files, found: [{ f, all, at, on }] once heard, busy }
const hearNote = (t, bad) => { $("hear-msg").textContent = t; $("hear-msg").classList.toggle("error", !!bad); };
async function askHear(need) {
  const k = await tagApi("keys");
  $("key-app-row").hidden = k.builtIn || k.app && need !== "app"; $("key-user-row").hidden = k.user && need !== "user";
  $("hear-ask").hidden = false; $("hear-found").hidden = true; $("hear-ok").disabled = false; $("hear-ok").textContent = `Recognise ${files(hear.list.length)}`;
}
$("tags-hear").onclick = async () => {
  hear = { list: ticked(), found: null, busy: false }; $("key-app").value = $("key-user").value = ""; hearNote("");
  try { await askHear(); $("hear-dlg").showModal(); } catch (e) { tagNote(e.message, true); }
};
$("hear-dlg").addEventListener("close", () => { if (hear?.busy) { tagJob++; tagApi("stop").catch(() => {}); } hear = null; });
$("hear-form").onsubmit = async e => {
  e.preventDefault(); if ($("hear-ok").disabled) return;
  if (hear.found) return useHeard();
  const mine = hear, app = $("key-app").value.trim(), user = $("key-user").value.trim(); $("hear-ok").disabled = true; hearNote("");
  try {
    const k = await tagApi("keys", { ...(app ? { app } : {}), ...(user ? { user } : {}) });
    if (!k.app) { hearNote("Type the application key first.", true); $("hear-ok").disabled = false; return $("key-app").focus(); }
    if (hear !== mine) return;
    mine.busy = true; const j = await tagWork("recognise", { ids: mine.list.map(f => f.id) }, s => hearNote(`Listening… ${s.done} of ${mine.list.length}`));
    if (!j || hear !== mine) return;
    mine.found = mine.list.filter(f => j.heard[f.id]?.length).map(f => ({ f, all: j.heard[f.id], at: 0, on: j.heard[f.id][0].score >= .8 }));
    drawHeard(j.problems);
  } catch (x) { if (hear === mine) { hearNote(x.message, true); await askHear(x.need).catch(() => {}); if (x.need) $("key-" + x.need).focus(); } }
  finally { mine.busy = false; }
};
function drawHeard(problems) {
  const n = hear.found.length, left = hear.list.length - n, sure = () => { const k = hear.found.filter(x => x.on).length; $("hear-ok").textContent = k ? `Use for ${files(k)}` : "Use"; $("hear-ok").disabled = !k; };
  $("hear-ask").hidden = true; $("hear-found").hidden = !n;
  hearNote([n ? `${n} of ${files(hear.list.length)} recognised.` : "None of these recordings is known.", n && left ? `${left} not known.` : "", ...problems].filter(Boolean).join(" "), !n);
  $("hear-rows").replaceChildren(...hear.found.map(x => el("div", { className: "heard" }, el("input", { type: "checkbox", checked: x.on, ariaLabel: `Use for ${x.f.file}`, onchange: e => { x.on = e.target.checked; sure(); } }),
    el("span", { className: "cut dim", textContent: x.f.file, title: `${x.f.place}/${x.f.file}` }),
    el("select", { ariaLabel: `What ${x.f.file} is`, onchange: e => { x.at = +e.target.value; } }, ...x.all.map((c, i) => el("option", { value: i, textContent: [`${c.title} – ${c.artist}`, c.album, c.about].filter(Boolean).join(" · ") }))),
    el("span", { className: "num dim", textContent: `${Math.round(x.all[0].score * 100)}%`, title: "How well the sound fits" }))));
  sure();
}
async function useHeard() {
  const mine = T, used = hear.found.filter(x => x.on).map(x => [x.f, x.all[x.at]]), by = new Map(used), album = $("hear-album").checked, covers = $("hear-cover").checked; $("hear-dlg").close(); lockTags(true);
  try {
    // Only what is known: an empty field never clears one.
    edit([...by.keys()], f => { const c = by.get(f); return Object.fromEntries(["title", "artist", ...(album ? ["album", "albumArtist", "year", "track", "disc"] : [])].filter(k => c[k]).map(k => [k, c[k]])); });
    const bare = covers ? used.filter(([f, c]) => !f.tags.cover && c.release).map(([f, c]) => [[f], c.release, c.group]) : [], c = bare.length ? await getCovers(bare) : null;
    if (T === mine) tagNote(`${files(used.length)} filled in${coverNote(c)}. Check them, then save: nothing is written yet.`);
  } finally { if (T === mine) lockTags(false); }
}

// MARK: saving

async function writeTags(list, say) {
  const mine = T; lockTags(true);
  try {
    const j = await tagWork("save", { files: list }, s => tagNote(`Saving… ${s.done} of ${list.length}`));
    if (!j) return;
    const undo = list.map(c => { const was = T.files.find(f => f.id === c.id).was; return { id: c.id, tags: Object.fromEntries(Object.keys(c.tags).map(k => [k, was[k]])), ...(c.cover === undefined ? {} : { cover: was.cover }) }; });
    // Read again: what counts is what is in the files.
    const now = await tagWork("open", { ids: list.map(c => c.id) }, () => {}); if (!now) return;
    for (const x of now.files) {
      const f = T.files.find(f => f.id === x.id), typed = { ...f.tags }; f.was = tagsOf(x);
      f.tags = j.problems.some(p => p.startsWith(f.file + ":")) ? typed : { ...f.was };
    }
    drawTags(); tagNote(j.problems.length ? `${j.done} saved. ${j.problems.join(" ")}` : say(j.done), j.problems.length > 0);
    return undo;
  } catch (e) { if (T === mine) tagNote(e.message, true); }
  finally { if (T === mine) lockTags(false); refresh(); }
}
$("tags-save").onclick = async () => {
  const undo = await writeTags(changedFiles().map(change), n => `Tags saved in ${files(n)}. The sound is unchanged.`);
  if (undo) $("tags-msg").append(" ", el("button", { textContent: "Put the earlier tags back", onclick: () => writeTags(undo, () => "The earlier tags are back.") }));
};
function closeTags() {
  if (changedFiles().length && !confirm(`Leave the tags of “${$("tags-name").textContent}” without saving the changes?`)) return false;
  tagJob++; tagApi("close").catch(() => {}); $("tags-edit").hidden = true; $("tags-pick").hidden = false; T = null; drawPickers(); return true;
}
$("tags-back").onclick = closeTags;
document.addEventListener("keydown", e => {      // undo and redo, unless in a text field, which has its own
  if (mode !== "tags" || !T || T.busy || !(e.metaKey || e.ctrlKey) || e.key.toLowerCase() !== "z" || e.target.closest("input:not([type=checkbox]),textarea,dialog")) return;
  e.preventDefault(); $(e.shiftKey ? "tag-redo" : "tag-undo").click();
});
