"use strict";
// The tabs of the Mac window: Play, Split and Tags. Each keeps what is open in it. Loaded last.
let mode = "play";
const MODES = { play: "Play", split: "Split", tags: "Tags" };
function setMode(m) {
  mode = m; closeMenu();
  $("play-tab").hidden = m !== "play"; $("split").hidden = m !== "split"; $("tags").hidden = m !== "tags";
  for (const b of $("modes").children) { b.classList.toggle("on", b.dataset.mode === m); b.setAttribute("aria-pressed", b.dataset.mode === m); }
  drawPickers(); draw();      // the waveforms have no size while hidden
}
$("modes").append(...Object.entries(MODES).map(([m, name]) => { const b = el("button", { className: "plain", textContent: name, onclick: () => setMode(m) }); b.dataset.mode = m; return b; }));
function drawPickers() { if (mode === "split" && !S) listRecordings(); if (mode === "tags" && !T) drawTagPicker(); }
const wordsOf = id => $(id).value.toLowerCase().split(/\s+/).filter(Boolean);

// Split: only the recordings added here. They need not be in the library, and nothing in the library gets here by itself.
let recordings = [];
async function listRecordings(what = "list", body = {}) {
  try { recordings = await api("split/" + what, body); $("split-note").textContent = ""; } catch (e) { $("split-note").textContent = e.message; }
  drawRecordings();
}
function drawRecordings() {
  const words = wordsOf("split-search"), name = r => r.track?.title || r.path.split("/").pop(), list = recordings.filter(r => words.every(w => `${name(r)} ${r.track?.artist || ""} ${r.path}`.toLowerCase().includes(w)));
  $("split-search").hidden = recordings.length < 8;
  $("split-list").replaceChildren(...list.map(r => {
    const open = entry(name(r), [r.track ? clock(r.track.duration) : "Not found: is its disk connected?", quality(r.track?.quality), r.track?.artist, r.path.split("/").slice(0, -1).join("/")].filter(Boolean).join(" · "), r.id, () => openSplit(r.track));
    open.disabled = !r.track; return el("div", { className: "pick" }, open, el("button", { textContent: "Remove", ariaLabel: `Remove ${name(r)} from the list`, title: "Takes it off this list. The file and its cuts stay.", onclick: () => listRecordings("remove", { id: r.id }) }));
  }), ...(list.length ? [] : [el("div", { className: "empty dim" }, recordings.length ? "Nothing matches the search." : "Add the recordings you want to split into songs, such as a concert or one side of a record.")]));
}
$("split-add").onclick = () => listRecordings("add");
$("split-search").oninput = drawRecordings;

// Tags: any albums, artists, folders or songs, one or many.
let chosen = new Set();
const PICK = { albums: "Albums", artists: "Artists", folders: "Folders", songs: "Songs" };
$("tags-by").append(...Object.entries(PICK).map(([value, textContent]) => el("option", { value, textContent })));
$("tags-lack").append(el("option", { value: "", textContent: "All songs" }), ...Object.entries({ title: "title", artist: "artist", album: "album", albumArtist: "album artist", year: "year", track: "number" }).map(([value, n]) => el("option", { value, textContent: `Without ${/^[ay]/.test(n) && n[0] === "a" ? "an" : "a"} ${n}` })));
function tagGroups() {
  const by = $("tags-by").value, lack = $("tags-lack").value, words = wordsOf("tags-search");
  const lacks = t => !lack || (lack === "title" ? t.title === t.file.replace(/\.[^.]*$/, "") : !t[lack]);
  const all = by === "songs" ? tracks.map(t => ({ key: t.id, name: t.title, about: [t.artist, t.album, t.year, t.place].filter(Boolean).join(" · "), tracks: [t] }))
    : by === "albums" ? [...[...groups.albums.values()].map(a => ({ key: a.key, name: a.name, about: albumAbout(a), tracks: a.tracks })), { key: "", name: "Songs without an album", about: "", tracks: tracks.filter(t => !t.of) }]
    : [...groups[by].values()].map(g => ({ key: g.key, name: g.name || "Unknown artist", about: by === "folders" ? g.place : "", tracks: g.tracks }));
  // The search picks groups; what is missing picks the songs in them.
  return all.filter(g => g.tracks.some(t => words.every(w => t.words.includes(w)))).map(g => ({ ...g, tracks: g.tracks.filter(lacks) })).filter(g => g.tracks.length);
}
function drawTagPicker() {
  const list = tagGroups(), by = $("tags-by").value, on = list.filter(g => chosen.has(g.key)), songs = [...new Set((on.length ? on : list).flatMap(g => g.tracks))];
  $("tags-open").textContent = on.length ? `Edit ${count(songs.length, "song")}` : `Edit all ${count(songs.length, "song")}`; $("tags-open").disabled = !songs.length;
  $("tags-open").onclick = () => { chosen.clear(); openTagFiles(songs, on.length === 1 ? on[0].name : `${count(on.length || list.length, PICK[by].slice(0, -1).toLowerCase())}`); };
  $("tags-list").replaceChildren(...list.slice(0, LIMIT).map(g => {
    const box = el("input", { type: "checkbox", checked: chosen.has(g.key), ariaLabel: `Tick ${g.name}`, onchange: e => { if (e.target.checked) chosen.add(g.key); else chosen.delete(g.key); drawTagPicker(); [...$("tags-list").querySelectorAll("input")].find(x => x.ariaLabel === `Tick ${g.name}`)?.focus({ preventScroll: true }); } });
    return el("div", { className: "pick" }, box, entry(g.name, [g.about, by === "songs" ? "" : count(g.tracks.length, "song")].filter(Boolean).join(" · "), g.tracks[0].id, () => openTagFiles(g.tracks, g.name)));
  }), ...(list.length > LIMIT ? [el("p", { className: "dim empty", textContent: `${list.length - LIMIT} more: search to narrow the list.` })] : []),
    ...(list.length ? [] : [el("p", { className: "dim empty", textContent: tracks.length ? "Nothing matches." : "The library is empty. Add a folder with Folders… first." })]));
}
$("tags-by").onchange = () => { chosen.clear(); drawTagPicker(); };
$("tags-lack").onchange = $("tags-search").oninput = drawTagPicker;
setMode("play");
