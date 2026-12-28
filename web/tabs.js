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

// What to open, when nothing is.
function picker(box, find, groupsOf, text, about, open) {
  const words = $(find).value.toLowerCase().split(/\s+/).filter(Boolean), list = groupsOf().filter(g => g.tracks.some(t => words.every(w => t.words.includes(w))));
  const rows = list.slice(0, LIMIT).map(g => { const [name, small] = text(g); return entry(name, small, g.tracks[0].id, () => open(g.tracks[0])); });
  if (!rows.length) rows.push(el("p", { className: "dim empty", textContent: tracks.length ? "Nothing matches the search." : "The library is empty. Add a folder with Folders… first." }));
  else rows.unshift(el("p", { className: "dim about", textContent: about }));
  if (list.length > LIMIT) rows.push(el("p", { className: "dim empty", textContent: `${list.length - LIMIT} more: search to narrow the list.` }));
  $(box).replaceChildren(...rows);
}
// The tag editor works on one folder at a time, so an album in two folders is listed twice.
function tagSets() {
  const sets = new Map();
  for (const t of tracks) { const k = t.folderId + "\0" + plain(t.album); if (!sets.has(k)) sets.set(k, { tracks: [] }); sets.get(k).tracks.push(t); }
  return [...sets.values()].sort((a, b) => byName(a.tracks[0].album.trim(), b.tracks[0].album.trim()) || collator.compare(a.tracks[0].place, b.tracks[0].place));
}
function drawPickers() {
  if (mode === "split" && !S) picker("split-list", "split-search", () => tracks.map(t => ({ tracks: [t] })).sort((a, b) => b.tracks[0].duration - a.tracks[0].duration),
    ({ tracks: [t] }) => [t.title, [clock(t.duration), t.artist, t.place].filter(Boolean).join(" · ")], "Choose a recording to split into songs. The longest come first.", openSplit);
  if (mode === "tags" && !T) picker("tags-list", "tags-search", tagSets,
    ({ tracks: list }) => [list[0].album.trim() || "Songs without an album", [list[0].of ? albumAbout(list[0].of) : "", count(list.length, "song"), list[0].place].filter(Boolean).join(" · ")], "Choose an album to change its tags.", openTags);
}
$("split-search").oninput = $("tags-search").oninput = drawPickers;
setMode("play");
