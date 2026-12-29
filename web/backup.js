"use strict";
// Folders… > From Backup Manager…: folders with audio on the drives that app has scanned. Loaded last.
{
  const number = n => n.toLocaleString("en"), songs = n => `${number(n)} ${n === 1 ? "song" : "songs"}`;
  const size = b => b >= 1e9 ? `${(b / 1e9).toFixed(b >= 1e10 ? 0 : 1)} GB` : `${Math.max(1, Math.round(b / 1e6))} MB`;
  const unplayable = n => n ? `, and ${number(n)} the app can't play` : "";
  let library = [], picked = new Map(), all = new Map(), known = false;       // picked: path → ticked or not; what isn't in it follows the folder above
  const collate = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });

  /// In the library already, unless left out there.
  const has = path => library.some(f => (path === f.path || path.startsWith(f.path + "/")) && !f.skipped.some(s => path === s || path.startsWith(s + "/")));
  const wanted = n => { for (; n; n = n.up) if (picked.has(n.at)) return picked.get(n.at); return false; };
  function pick(n, on) {
    for (const p of [...picked.keys()]) if (p === n.at || p.startsWith(n.at + "/")) picked.delete(p);
    if (wanted(n) !== on) picked.set(n.at, on);
    refreshTicks();
  }
  function tree(drive) {
    const nodes = new Map(), base = drive.root === "/" ? "" : drive.root;
    for (const f of drive.folders) nodes.set(f.path, { ...f, at: f.path ? `${base}/${f.path}` : drive.root, name: f.path.split("/").pop(), kids: [] });
    for (const n of nodes.values()) if (n.path) { n.up = nodes.get(n.path.includes("/") ? n.path.slice(0, n.path.lastIndexOf("/")) : ""); n.up.kids.push(n); all.set(n.at, n); }
    for (const n of nodes.values()) n.kids.sort((a, b) => collate.compare(a.name, b.name));
    // Start where the audio branches out, not at folders with nothing else in them.
    let top = nodes.get("");
    while (top.kids.length === 1 && top.kids[0].files === top.files) top = top.kids[0];
    return { tops: top.path ? [top] : top.kids.filter(k => k.files), loose: top.path ? 0 : top.files - top.kids.reduce((s, k) => s + k.files, 0) };
  }
  function row(n, whole) {
    const box = el("input", { type: "checkbox", onchange: () => pick(n, box.checked) }), kids = n.kids.filter(k => k.files);
    const name = whole ? n.path : n.name, inside = el("div", { className: "kids", hidden: true });
    const more = kids.length ? el("button", { className: "plain", textContent: "▸", ariaLabel: `Folders in ${name}`, ariaExpanded: "false", onclick: () => {
      if (!inside.childElementCount) { inside.append(...kids.map(k => row(k))); refreshTicks(); }
      inside.hidden = !inside.hidden; more.textContent = inside.hidden ? "▸" : "▾"; more.ariaExpanded = String(!inside.hidden);
    } }) : el("span");
    n.box = box; n.about = el("small", { className: "dim num" });
    return el("div", {}, el("div", { className: "found" }, more, el("label", {}, box, el("span", { className: "cut", textContent: name, title: n.at })), n.about), inside);
  }
  function refreshTicks() {
    const changes = [...picked.keys()];
    for (const n of all.values()) if (n.box) {
      const there = has(n.at);
      n.box.disabled = there; n.box.checked = there || wanted(n);
      n.box.indeterminate = !there && changes.some(p => p.startsWith(n.at + "/") && picked.get(p) !== wanted(n));
      n.about.textContent = there ? "in the library" : `${songs(n.files)} · ${size(n.bytes)}`;
    }
    let files = 0, bytes = 0, other = 0;
    for (const [p, on] of picked) { const n = all.get(p), s = on ? 1 : -1; files += s * n.files; bytes += s * n.bytes; other += s * n.other; }
    $("backup-ok").textContent = files ? `Add ${songs(files)}` : "Add"; $("backup-ok").disabled = !files;
    if (known) $("backup-msg").textContent = files ? `${size(bytes)}${unplayable(other)}.${files > 1000 ? " The first scan reads every file, so it can take a while. You can use the library meanwhile." : ""}` : "";
  }
  function draw(drives) {
    const out = [];
    for (const d of drives) {
      const when = d.scanned ? `scanned ${new Date(d.scanned).toLocaleDateString("en", { day: "numeric", month: "short", year: "numeric" })}` : "";
      out.push(el("h3", {}, d.name + " ", el("small", { className: "dim", textContent: [d.copyOf ? `copy of ${d.copyOf}` : "", d.root ? "" : d.place ? `on ${d.place}` : "not connected", when].filter(Boolean).join(" · ") })));
      if (!d.root) { out.push(el("p", { className: "dim", textContent: `${songs(d.files)}. ${d.place ? "Not on this Mac, or no longer there." : "Connect the drive to add them."}` })); continue; }
      const { tops, loose } = tree(d);
      out.push(...tops.map(n => row(n, true)));
      if (loose) out.push(el("p", { className: "dim", textContent: `${songs(loose)} outside any folder can't be added from here.` }));
    }
    $("backup-list").replaceChildren(...(out.length ? out : [el("p", { className: "dim", textContent: "Backup Manager hasn't found any audio yet. Scan a drive there first." })]));
  }
  $("add-backup").onclick = async () => {
    picked = new Map(); all = new Map(); known = false; $("backup-list").replaceChildren(); refreshTicks();
    $("backup-msg").textContent = "Reading Backup Manager's lists…"; $("backup-dlg").showModal();
    try { library = await api("folders"); draw(await api("backup")); known = true; refreshTicks(); } catch (e) { $("backup-msg").textContent = e.message; }
  };
  $("backup-ok").onclick = async () => {
    $("backup-ok").disabled = true;
    try {
      const paths = on => [...picked].filter(([, v]) => v === on).map(([p]) => p);
      drawFolders(await api("backup/add", { add: paths(true), skip: paths(false) }));
      $("backup-dlg").close(); refresh();
    } catch (e) { refreshTicks(); $("backup-msg").textContent = e.message; }
  };
}
