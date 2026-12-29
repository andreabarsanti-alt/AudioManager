"use strict";
// The library: songs, albums, artists and folders. Loaded after app.js, whose act, api, el, clock and tracks it uses.
const VIEWS = { songs: "Songs", albums: "Albums", artists: "Artists", folders: "Folders" };
const recall = (k, or) => { try { return JSON.parse(localStorage.getItem(k)) ?? or; } catch { return or; } }, keep = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch {} };
let view = recall("view", "albums"), sort = recall("sort", null);      // sort: { by, down }, or null for the order of the folders
let albumSort = recall("albumSort", "name");
if (!VIEWS[view]) view = "albums";
let nav = [];                                                         // what is open on top of the view: { kind, key, scroll }
let groups = { albums: new Map(), artists: new Map(), folders: new Map() }, summary = "";

const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });
const plain = s => s.normalize("NFC").trim().toLowerCase(), sortName = s => s.replace(/^the\s+/i, "");
const byName = (a, b) => !a - !b || collator.compare(sortName(a), sortName(b));      // without a name: last
const count = (n, one, many = one + "s") => `${n} ${n === 1 ? one : many}`;
const total = list => { const m = Math.round(list.reduce((s, t) => s + t.duration, 0) / 60); return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${m % 60} min`; };
const inAlbum = (a, b) => a.disc - b.disc || (a.disc ? 0 : collator.compare(a.place, b.place)) || (a.track || 1e9) - (b.track || 1e9) || collator.compare(a.file, b.file);
const COLLECTION = /^(various( artists)?|va)$/i;                      // names that stand for "several artists"

/// Groups the files; run when the library changed.
function buildLibrary() {
  const add = (map, key, t, make) => { let g = map.get(key); if (!g) map.set(key, g = { key, tracks: [], ...make() }); g.tracks.push(t); return g; };
  const sets = new Map(), albums = new Map(), artists = new Map(), folders = new Map();
  for (const t of tracks) {
    t.words = `${t.title} ${t.artist} ${t.album} ${t.albumArtist} ${t.year} ${t.place} ${t.file} ${t.quality.format}`.toLowerCase();
    t.of = null;
    add(folders, t.folderId, t, () => ({ name: t.folder, place: t.place }));
    if (plain(t.album)) add(sets, t.folderId + "\0" + plain(t.album), t, () => ({}));
  }
  // Whose album it is: the album artist, or else the artist of most of its songs in that folder. Without one, only files of
  // the same folder belong together, so that two records called "Greatest Hits" stay apart.
  for (const { tracks: list } of sets.values()) {
    const named = new Map(), sung = new Map();
    for (const t of list) { if (plain(t.albumArtist)) named.set(plain(t.albumArtist), t.albumArtist); if (plain(t.artist)) sung.set(plain(t.artist), [t.artist, (sung.get(plain(t.artist))?.[1] || 0) + 1]); }
    const most = [...sung.values()].find(([, n]) => n > list.length / 2)?.[0] || "", usual = named.size === 1 ? [...named.values()][0] : most;
    for (const t of list) {
      const by = plain(t.albumArtist) ? t.albumArtist : usual;
      t.of = add(albums, plain(t.album) + "\0" + (by ? plain(by) : "\0" + t.folderId), t, () => ({ name: t.album, artist: by || (sung.size ? "Various artists" : ""), single: !!by && !COLLECTION.test(by.trim()) }));
    }
  }
  for (const a of albums.values()) { a.tracks.sort(inAlbum); a.year = a.tracks.find(t => t.year)?.year || ""; }
  for (const t of tracks) { const name = t.of?.single ? t.of.artist : t.artist; t.owner = add(artists, plain(name), t, () => ({ name })); }
  const sorted = (map, f) => new Map([...map.values()].sort(f).map(g => [g.key, g]));
  groups = {
    albums: sorted(albums, (a, b) => byName(a.name, b.name) || byName(a.artist, b.artist)),
    artists: sorted(artists, (a, b) => byName(a.name, b.name)),
    folders: sorted(folders, (a, b) => collator.compare(a.place, b.place)),
  };
  for (const a of groups.artists.values()) {
    a.albums = [...new Set(a.tracks.map(t => t.of).filter(Boolean))].sort((x, y) => byName(x.year, y.year) || byName(x.name, y.name));
    const place = new Map(a.albums.map((x, i) => [x, i]));
    a.tracks.sort((x, y) => (place.get(x.of) ?? 1e9) - (place.get(y.of) ?? 1e9) || inAlbum(x, y));
  }
}

const ORDER = {      // by its value, and then for equal ones, which always stay in the order of their albums
  title: [t => t.title, byName, () => 0], artist: [t => t.artist, byName, (a, b) => byName(a.album, b.album) || inAlbum(a, b)],
  album: [t => t.album, byName, (a, b) => byName(a.of?.artist || "", b.of?.artist || "") || inAlbum(a, b)],
  year: [t => t.year, (a, b) => a - b, (a, b) => byName(a.album, b.album) || byName(a.of?.artist || "", b.of?.artist || "") || inAlbum(a, b)],
  format: [t => t.quality.format, byName, (a, b) => b.quality.kbps - a.quality.kbps], kbps: [t => t.quality.kbps, (a, b) => a - b, () => 0],
  time: [t => t.duration, (a, b) => a - b, () => 0],
};
// Without the value (such as a year): last, in both directions.
const bySort = ({ by, down }) => { const [v, order, then] = ORDER[by]; return (a, b) => !v(a) - !v(b) || order(v(a), v(b)) * (down ? -1 : 1) || then(a, b); };
const ALBUM_ORDER = {      // the albums are in order of name already, and sorting keeps that for equal ones
  name: ["Name", null], artist: ["Artist", (a, b) => byName(a.artist, b.artist) || byName(a.year, b.year)],
  newest: ["Year, newest first", (a, b) => !a.year - !b.year || b.year - a.year], oldest: ["Year, oldest first", (a, b) => !a.year - !b.year || a.year - b.year],
};
if (!ALBUM_ORDER[albumSort]) albumSort = "name";
const SONG_ORDER = { "": ["Folder", null], title: ["Title", { by: "title", down: false }], artist: ["Artist", { by: "artist", down: false }], album: ["Album", { by: "album", down: false }],
  newest: ["Year, newest first", { by: "year", down: true }], oldest: ["Year, oldest first", { by: "year", down: false }] };
function sortMenu(choices, now, pick) {
  return el("label", { className: "sorting dim" }, "Sort by ", el("select", { id: "sort-by", onchange: e => { pick(e.target.value); drawTracks(); $("sort-by")?.focus({ preventScroll: true }); } },
    ...Object.entries(choices).map(([value, [name]]) => el("option", { value, textContent: name, selected: value === now }))));
}

// MARK: covers

const covers = new Map(), waiting = []; let loading = 0;
const nearScreen = typeof IntersectionObserver === "undefined" ? null : new IntersectionObserver(list => {
  for (const x of list) if (x.isIntersecting) { nearScreen.unobserve(x.target); waiting.push(x.target); }
  loadCovers();
}, { rootMargin: "200px" });
const albumCover = a => cover(a.name, a.tracks[0].id), songCover = t => t.of ? albumCover(t.of) : cover(t.title, t.id);
function forgetCovers() { for (const c of covers.values()) c.then(u => u && URL.revokeObjectURL(u)); covers.clear(); }
function loadCovers() {
  while (loading < 3 && waiting.length) {
    const box = waiting.shift(), id = box.dataset.art; if (!box.isConnected) continue;
    if (!covers.has(id)) covers.set(id, fetch("/api/" + id, { headers: { "X-Key": key } }).then(async r => r.ok ? URL.createObjectURL(await r.blob()) : null).catch(() => null));
    loading++;
    covers.get(id).then(u => { loading--; if (u) box.replaceChildren(el("img", { src: u, alt: "" })); loadCovers(); });
  }
}
const cover = (name, id) => picture(name, "art/" + id);
function picture(name, path) {
  const box = el("span", { className: "cover", ariaHidden: "true" });
  box.dataset.letter = [...(name.trim() || "?")][0].toUpperCase(); box.dataset.art = path; nearScreen?.observe(box); return box;
}

// MARK: getting around

const scroller = () => phone ? document.scrollingElement : $("tracks");
function openGroup(kind, group) {
  nav.push({ kind, key: group.key, scroll: scroller().scrollTop });
  drawTracks(); if (!phone) scroller().scrollTop = 0; else if ($("library-pane").getBoundingClientRect().top < 0) $("library-pane").scrollIntoView();
  $("back").focus({ preventScroll: true });
}
function goBack() { const was = nav.pop(); drawTracks(); if (was) scroller().scrollTop = was.scroll; }
function setView(v) { view = v; nav = []; keep("view", v); drawTracks(); if (!phone) scroller().scrollTop = 0; }
$("back").onclick = goBack;
$("views").append(...Object.entries(VIEWS).map(([v, name]) => { const b = el("button", { className: "plain", textContent: name, onclick: () => setView(v) }); b.dataset.view = v; return b; }));

let closeMenu = () => {};
function openMenu(from, x, y, items) {
  closeMenu();
  const m = el("div", { className: "menu", role: "menu" }, ...items.map(([name, run]) => el("button", { className: "plain", role: "menuitem", textContent: name, onclick: () => { closeMenu(); run(); } })));
  const outside = e => { if (!m.contains(e.target)) closeMenu(); };
  closeMenu = () => { m.remove(); document.removeEventListener("pointerdown", outside, true); document.removeEventListener("scroll", outside, true); window.removeEventListener("blur", closeMenu); closeMenu = () => {}; };
  m.onkeydown = e => {
    const all = [...m.children], i = all.indexOf(document.activeElement), to = { ArrowDown: i + 1, ArrowUp: i - 1, Home: 0, End: -1 }[e.key];
    if (e.key === "Escape" || e.key === "Tab") { e.preventDefault(); closeMenu(); from.focus(); }
    else if (to !== undefined) { e.preventDefault(); all.at(to % all.length).focus(); }
  };
  document.body.append(m);
  m.style.left = Math.max(8, Math.min(x, innerWidth - m.offsetWidth - 8)) + "px"; m.style.top = Math.max(8, Math.min(y, innerHeight - m.offsetHeight - 8)) + "px";
  document.addEventListener("pointerdown", outside, true); document.addEventListener("scroll", outside, true); window.addEventListener("blur", closeMenu);
  m.firstChild.focus({ preventScroll: true });
}
const songMenu = t => [
  ["Play next", () => act("enqueue", { ids: [t.id], next: true })], ["Add to queue", () => act("enqueue", { ids: [t.id] })],
  ...(t.of ? [["Go to album", () => openGroup("albums", t.of)]] : []), ...(t.owner.name ? [["Go to artist", () => openGroup("artists", t.owner)]] : []),
  ["Open in Tags", () => openTags(t)], ["Show in Finder", () => api("reveal", { id: t.id }).catch(fail)]];

// MARK: drawing

/// `list`: what playing goes on with. `numbered`: an album, with track numbers in place of the album's name.
function songRow(t, list, numbered) {
  const play = () => act("playList", { ids: list().map(x => x.id), id: t.id }), number = numbered && t.track ? String(t.track) : "";
  let r;
  if (phone) r = el("div", { className: "row" + (numbered ? " numbered" : "") }, ...(numbered ? [] : [songCover(t)]), el("button", { className: "open", onclick: play }, el("div", { className: "cut", textContent: (number ? number + ". " : "") + t.title }),
    ...(numbered ? [] : [el("small", { className: "dim cut", textContent: [t.artist || t.folder, t.album, t.year].filter(Boolean).join(" · ") })]),
    el("small", { className: "dim cut", textContent: [clock(t.duration), quality(t.quality, true), numbered ? t.artist : ""].filter(Boolean).join(" · ") })), el("button", { textContent: "Add", ariaLabel: `Add ${t.title} to the queue`, onclick: () => act("enqueue", { ids: [t.id] }) }));
  else {
    const more = el("button", { className: "plain more", textContent: "More", ariaLabel: `More for ${t.title}`, ariaHasPopup: "menu", onclick: () => { const b = more.getBoundingClientRect(); openMenu(more, b.right - 160, b.bottom + 2, songMenu(t)); } });
    r = el("div", { className: "row" + (numbered ? " numbered" : ""), oncontextmenu: e => { e.preventDefault(); openMenu(more, e.clientX, e.clientY, songMenu(t)); } },
      numbered ? el("span", { className: "num dim", textContent: number }) : songCover(t), el("button", { className: "open cut", textContent: t.title, title: t.file, onclick: play }), el("span", { className: "cut", textContent: t.artist, title: t.artist }),
      ...(numbered ? [] : [el("span", { className: "cut dim", textContent: t.album || t.folder, title: t.album || t.folder }), el("span", { className: "dim num", textContent: t.year })]), el("span", { className: "dim cut wide", textContent: t.quality.format, title: quality(t.quality) }), el("span", { className: "num dim wide", textContent: t.quality.kbps || "", title: quality(t.quality) }), el("span", { className: "num dim", textContent: clock(t.duration) }), more);
  }
  r.dataset.id = t.id; return r;
}
function columns() {
  const head = (by, name, cls = "") => {
    const on = sort?.by === by;
    return el("button", { className: "plain " + cls + (on ? " on" : ""), textContent: name + (on ? (sort.down ? " ↓" : " ↑") : ""), title: on && sort.down ? "Back to the order of the folders" : `Sort by ${by === "kbps" ? "data rate" : name.toLowerCase()}`,
      onclick: () => { sort = !on ? { by, down: false } : sort.down ? null : { by, down: true }; keep("sort", sort); drawTracks(); document.querySelector(`#tracks .columns .${by}`)?.focus({ preventScroll: true }); } });
  };
  return el("div", { className: "columns" }, el("span"), head("title", "Title", "title"), head("artist", "Artist", "artist"), head("album", "Album", "album"), head("year", "Year", "year"), head("format", "Format", "format wide"), head("kbps", "kbps", "kbps wide"), head("time", "Time", "time"));
}
const entry = (name, about, art, open) => el("button", { className: "entry", onclick: open }, cover(name, art), el("span", {}, el("span", { className: "cut", textContent: name }), el("small", { className: "dim cut", textContent: about })));
const albumAbout = a => [a.artist || "Unknown artist", a.year].filter(Boolean).join(" · ");
const artistAbout = a => [a.albums.length ? count(a.albums.length, "album") : "", count(a.tracks.length, "song")].filter(Boolean).join(" · ");
const tile = a => el("button", { className: "tile", title: a.name, onclick: () => openGroup("albums", a) }, albumCover(a), el("span", { className: "cut", textContent: a.name }), el("small", { className: "dim cut", textContent: albumAbout(a) }));

// What the files of a group have in common: one format, or their names.
function groupQuality(list) {
  const all = list.map(t => t.quality).filter(q => q.format), names = [...new Set(all.map(q => q.format))].sort(); if (names.length !== 1) return names.join(", ");
  const same = k => all.every(q => q[k] === all[0][k]) ? all[0][k] : 0, rates = all.map(q => q.kbps).filter(Boolean), low = Math.min(...rates), high = Math.max(...rates);
  return [names[0], !rates.length ? "" : low === high ? `${low} kbps` : `${low}–${high} kbps`, quality({ format: "-", hz: same("hz"), bits: same("bits") }).slice(4)].filter(Boolean).join(" · ");
}
function drawGroup(at, g) {
  const kind = at.kind;
  const about = { albums: () => albumAbout(g), artists: () => g.albums.length ? count(g.albums.length, "album") : "", folders: () => g.place }[kind]();
  const ids = () => g.tracks.map(t => t.id), out = [el("header", { className: "head" }, ...(kind === "albums" ? [albumCover(g)] : []), el("div", {},
    el("h2", { textContent: g.name || "Unknown artist" }),
    kind === "albums" && g.single ? el("button", { className: "plain link", textContent: about, title: "Show this artist", onclick: () => openGroup("artists", g.tracks[0].owner) }) : el("div", { className: "dim", textContent: about }),
    el("div", { className: "dim", textContent: `${count(g.tracks.length, "song")}, ${total(g.tracks)}` }), el("div", { className: "dim", textContent: groupQuality(g.tracks) }),
    el("div", { className: "do" }, el("button", { className: "main", textContent: "Play", onclick: () => act("playList", { ids: ids() }) }), el("button", { textContent: "Add to queue", onclick: () => act("enqueue", { ids: ids() }) }))))];
  let left = LIMIT, disc = 0; const list = () => g.tracks, several = new Set(g.tracks.map(t => t.disc)).size > 1;
  const songs = (some, numbered) => { for (const t of some.slice(0, left)) { if (kind === "albums" && several && t.disc !== disc) out.push(el("h3", { textContent: `Disc ${disc = t.disc}` })); out.push(songRow(t, list, numbered)); } left = Math.max(0, left - some.length); };
  if (kind !== "artists") songs(g.tracks, kind === "albums");
  else {
    for (const a of g.albums) {
      if (!left) break;
      // Of a record by several artists, only this artist's songs.
      // Closed until clicked; what was opened stays so when coming back.
      const mine = g.tracks.filter(t => t.of === a), open = at.open?.has(a.key) || false;
      const part = el("button", { className: "part", ariaExpanded: String(open), onclick: () => { at.open ??= new Set(); if (!at.open.delete(a.key)) at.open.add(a.key); drawTracks(); [...document.querySelectorAll("#tracks .part")].find(b => b.dataset.album === a.key)?.focus({ preventScroll: true }); } },
        albumCover(a), el("span", { className: "cut" }, el("strong", { textContent: a.name }), el("small", { className: "dim", textContent: [a.year, a.single ? "" : a.artist, count(mine.length, "song")].filter(Boolean).join(" · ") })), el("span", { className: "arrow dim", ariaHidden: "true", textContent: open ? "▾" : "▸" }));
      part.dataset.album = a.key; out.push(part);
      if (open) songs(mine, true);
    }
    const rest = g.tracks.filter(t => !t.of);
    if (rest.length && left) { if (g.albums.length) out.push(el("h3", { textContent: "Not in an album" })); songs(rest, false); }
  }
  if (!left && g.tracks.length > LIMIT) out.push(el("p", { className: "dim empty", textContent: `Only the first ${LIMIT} songs are listed. Play includes all of them.` }));
  return out;
}

function drawTracks() {
  while (nav.length && !groups[nav.at(-1).kind].has(nav.at(-1).key)) nav.pop();      // its tags changed, or it is gone
  const at = nav.at(-1), words = $("search").value.toLowerCase().split(/\s+/).filter(Boolean), fits = t => words.every(w => t.words.includes(w));
  let rows;
  $("back").hidden = !at;
  for (const b of $("views").querySelectorAll("[data-view]")) { b.classList.toggle("on", b.dataset.view === view); b.setAttribute("aria-pressed", b.dataset.view === view); }
  if (at) {
    const g = groups[at.kind].get(at.key); shown = g.tracks; rows = drawGroup(at, g); summary = count(shown.length, "song");
  } else if (view === "songs") {
    shown = tracks.filter(fits); if (sort && ORDER[sort.by]) shown.sort(bySort(sort));
    const list = shown; rows = list.slice(0, LIMIT).map(t => songRow(t, () => list)); summary = count(shown.length, "song");
    if (rows.length) rows.unshift(phone ? sortMenu(SONG_ORDER, !sort ? "" : sort.by === "year" ? (sort.down ? "newest" : "oldest") : sort.by, v => { sort = SONG_ORDER[v][1]; keep("sort", sort); }) : columns());
  } else {
    const list = [...groups[view].values()].filter(g => g.tracks.some(fits)); if (view === "albums" && ALBUM_ORDER[albumSort][1]) list.sort(ALBUM_ORDER[albumSort][1]);
    shown = list.flatMap(g => g.tracks); summary = count(list.length, VIEWS[view].slice(0, -1).toLowerCase());
    rows = list.slice(0, LIMIT).map(g => view === "albums" ? tile(g) : entry(g.name || "Unknown artist", view === "artists" ? artistAbout(g) : `${count(g.tracks.length, "song")} · ${g.place}`, g.tracks[0].id, () => openGroup(view, g)));
    if (view === "albums" && rows.length) rows = [sortMenu(ALBUM_ORDER, albumSort, v => keep("albumSort", albumSort = v)), el("div", { className: "tiles" }, ...rows)];
    if (list.length > LIMIT) rows.push(el("p", { className: "dim empty", textContent: `${list.length - LIMIT} more: search to narrow the list.` }));
    const loose = view === "albums" && !words.length ? tracks.filter(t => !t.of).length : 0;
    if (loose) rows.push(el("p", { className: "dim empty", textContent: `${count(loose, "song")} without an album: see Songs or Folders.` }));
  }
  if (!at && view === "songs" && shown.length > LIMIT) rows.push(el("p", { className: "dim empty", textContent: `${shown.length - LIMIT} more: search to narrow the list.` }));
  if (!rows.length) {
    const e = el("div", { className: "empty dim", textContent: tracks.length ? "Nothing matches the search." : phone ? "The library is empty. Add a folder on the Mac." : "Add a folder with your audio files to start." });
    if (!tracks.length && !phone) e.append(el("p", {}, el("button", { className: "main", textContent: "Add folder…", onclick: addFolder })));
    rows.push(e);
  }
  $("tracks").replaceChildren(...rows); mark(); drawCount();
}
function drawCount() { if (!phone) $("count").textContent = (state?.scanning ? (state.toRead > 500 ? `Scanning ${state.read.toLocaleString("en")} of ${state.toRead.toLocaleString("en")}… ` : "Scanning… ") : "") + summary; }
