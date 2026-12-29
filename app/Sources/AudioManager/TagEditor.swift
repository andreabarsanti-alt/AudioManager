import CryptoKit
import Foundation

/// The tag editor: the tags and covers of any files of the library, a record's track list for them, saving, and renaming.
/// One job at a time.
final class TagEditor: @unchecked Sendable {
    struct File: Encodable { var id: String; var file: String; var place: String; var folderId: String; var duration: Double; var tags: TagFields; var cover: String; var quality: Quality; var problem: String? }
    struct Release: Encodable {
        struct Track: Encodable { var title: String; var artist: String; var number: Int; var label: String; var seconds: Double? }
        var artist: String, album: String, year: String, genre: String, group: String, tracks: [Track]
        var match: [String: Int]        // file → place in `tracks`
    }
    struct Status: Encodable { var step = ""; var error: String?; var editions: [Edition]?; var release: Release?; var files: [File]?; var done = 0; var problems: [String] = []; var need: String?; var heard: [String: [AcoustID.Candidate]]?; var covers: [String: String]? }

    private let library: Library, splitter: Splitter
    private let lock = NSLock()
    private var now = Status(), job = 0
    init(library: Library, splitter: Splitter) { self.library = library; self.splitter = splitter }
    private func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }
    var status: Status { locked { now } }
    /// Writing files, or recognising songs.
    var active: Bool { locked { ["saving", "renaming", "listening"].contains(now.step) && now.error == nil } }

    /// Reads the tags of these files, from anywhere in the library. The status has the result.
    func open(_ ids: [String]) throws -> Status {
        guard !ids.isEmpty else { throw AppError("There is nothing to open.") }
        guard ids.count <= 5000 else { throw AppError("These are \(ids.count) files. Open at most 5000 at a time.") }
        let mine = try start("reading"), known = Dictionary(library.all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var files: [File] = []
            for id in ids {
                guard locked({ job == mine }) else { return }
                guard let url = library.url(id), let t = known[id] ?? library.track(id) else { continue }
                files.append(autoreleasepool { read(t, url) })
                if files.count % 50 == 0 { finish(mine, Status(step: "reading", done: files.count)) }
            }
            finish(mine, Status(step: "read", files: files, done: files.count))
        }
        return status
    }
    private func read(_ t: Track, _ url: URL) -> File {
        var out = File(id: t.id, file: t.file, place: t.place, folderId: t.folderId, duration: t.duration, tags: TagFields(title: t.title, artist: t.artist, album: t.album), cover: "", quality: t.quality)
        do {
            let l = try TagFile.look(url); var f = l.tags
            // Known by the player in some other way (an old-style tag).
            if f.title == nil, t.title != (t.file as NSString).deletingPathExtension { f.title = t.title }
            if f.artist == nil, !t.artist.isEmpty { f.artist = t.artist }
            if f.album == nil, !t.album.isEmpty { f.album = t.album }
            out.tags = f
            if let c = l.cover { out.cover = Self.name(c); locked { coverFiles[out.cover] = t.id } }
        } catch { out.problem = error.localizedDescription }
        return out
    }

    // MARK: covers

    /// Pictures go by a name made from their content, so the page can compare them and put an earlier one back.
    private var pictures: [String: Data] = [:]      // chosen by the user, or replaced since the editor was opened
    private var coverFiles: [String: String] = [:]  // a file that has it
    private static func name(_ d: Data) -> String { SHA256.hash(data: d).prefix(12).map { String(format: "%02x", $0) }.joined() }

    func addCover(_ url: URL) throws -> String {
        try addCover(Data(contentsOf: url))
    }
    private func addCover(_ d: Data) throws -> String {
        guard TagFile.kind(d) != nil else { throw AppError("Choose a JPEG or PNG picture.") }
        guard d.count <= 10 << 20 else { throw AppError("This picture is larger than 10 MB.") }
        let n = Self.name(d); locked { pictures[n] = d }
        return n
    }
    func cover(_ name: String) -> Data? {
        if let d = locked({ pictures[name] }) { return d }
        guard let url = locked({ coverFiles[name] }).flatMap(library.url), let d = try? TagFile.look(url).cover, Self.name(d) == name else { return nil }
        return d
    }
    /// The page left the editor: nothing can be put back any more.
    func close() { stop(); locked { if now.step != "saving" { pictures = [:]; coverFiles = [:] } } }

    private func start(_ step: String) throws -> Int {
        try locked {
            guard now.step != "saving" else { throw AppError("Tags are still being saved.") }
            job += 1; now = Status(step: step); return job
        }
    }
    private func finish(_ mine: Int, _ s: Status) { locked { if job == mine { now = s } } }
    func stop() { locked { if now.step != "saving" { job += 1; now = Status() } } }

    private func lookUp(_ step: String, _ work: @escaping (_ cancelled: () -> Bool) async throws -> Status) throws -> Status {
        let mine = try start(step)
        Task.detached(priority: .userInitiated) { [self] in
            do { finish(mine, try await work { self.locked { self.job != mine } }) }
            catch { finish(mine, Status(step: step, error: error.localizedDescription, need: (error as? KeyNeeded)?.which)) }
        }
        return status
    }

    func search(artist: String, record: String) throws -> Status {
        try lookUp("searching") { Status(step: "found", editions: try await Records.search(artist: artist, record: record, cancelled: $0)) }
    }

    struct Wanted: Decodable { struct File: Decodable { var id: String; var title: String; var track: String; var duration: Double }; var edition: String; var files: [File] }
    func edition(_ raw: Data) throws -> Status {
        let w = try JSONDecoder().decode(Wanted.self, from: raw)
        guard w.files.count <= 300 else { throw AppError("Tick only the files of this record: these are \(w.files.count).") }
        return try lookUp("looking") {
            let r = try await Records.tracks(w.edition, cancelled: $0)
            let list = r.tracks.map { t in Release.Track(title: t.title, artist: t.artist, number: t.number, label: t.label, seconds: t.seconds) }
            return Status(step: "looked", release: Release(artist: r.artist, album: r.album, year: r.year, genre: r.genre, group: r.group, tracks: list, match: Self.match(w.files, r.tracks)))
        }
    }

    /// Recognises these files by their sound. The status has what each may be, best first; nothing for unknown ones.
    func recognise(_ ids: [String]) throws -> Status {
        guard !ids.isEmpty else { throw AppError("Tick the files to recognise.") }
        guard ids.count <= 300 else { throw AppError("Tick at most 300 files at a time: these are \(ids.count).") }
        guard !AcoustID.appKey.isEmpty else { throw AppError("AcoustID needs an application key.") }
        let mine = try start("listening")
        Task.detached(priority: .userInitiated) { [self] in
            let gone = { self.locked { self.job != mine } }
            do {
                var found: [String: [AcoustID.Candidate]] = [:], together: [String: String] = [:], album = together, problems: [String] = []
                for (n, id) in ids.enumerated() {
                    if gone() { return }
                    finish(mine, Status(step: "listening", done: n))
                    guard let url = library.url(id), let t = library.track(id) else { continue }
                    together[id] = t.folderId + "\0" + t.album; album[id] = t.album
                    guard let p = try AcoustID.fingerprint(url) else { problems.append("\(t.file): this Mac could not make a fingerprint."); continue }
                    found[id] = try await AcoustID.lookup(t.duration > 0 ? t.duration : p.seconds, p.print, cancelled: gone)
                }
                finish(mine, Status(step: "heard", done: ids.count, problems: problems, heard: AcoustID.rank(found, together: together, album: album)))
            } catch { finish(mine, Status(step: "listening", error: error.localizedDescription, need: (error as? KeyNeeded)?.which)) }
        }
        return status
    }

    /// Front covers of these releases. The status has their names; releases without one are left out.
    func findCovers(_ raw: Data) throws -> Status {
        struct In: Decodable { struct One: Decodable { var release: String; var group: String? }; var releases: [One] }
        let list = try JSONDecoder().decode(In.self, from: raw).releases
        guard list.count <= 300 else { throw AppError("These are too many records at once.") }
        return try lookUp("fetching") { cancelled in
            var out: [String: String] = [:]
            for x in list {
                if cancelled() { throw CancellationError() }
                if let d = try await CoverArt.front(release: x.release, group: x.group ?? "") { out[x.release] = try self.addCover(d) }
            }
            return Status(step: "fetched", covers: out)
        }
    }

    /// Pairs files and tracks so that titles, lengths and numbers fit best overall. A file that fits nothing stays out.
    static func match(_ files: [Wanted.File], _ tracks: [RecordTrack]) -> [String: Int] {
        guard !files.isEmpty, !tracks.isEmpty else { return [:] }
        let names = tracks.map { Set(Titles.words(Titles.plain($0.title))) }
        let fit = files.enumerated().map { i, f -> [Double] in
            let mine = Set(Titles.words(Titles.plain(f.title))), number = Int(f.track.split(separator: "/").first ?? "")
            return tracks.enumerated().map { j, t in
                let same = mine.intersection(names[j]).count, title = same == 0 ? 0 : 2 * Double(same) / Double(mine.count + names[j].count)
                // Up to 5% (turntable speed) and some seconds of air are normal.
                let length = t.seconds.map { s in max(-1, 1 - abs(f.duration - s) / (6 + s * 0.05)) } ?? 0
                return 3 * title + 1.5 * length + (number == t.number ? 0.6 : 0) + (i == j ? 0.2 : 0)
            }
        }
        var out: [String: Int] = [:]
        for (i, j) in pairs(fit) where fit[i][j] >= 0.6 { out[files[i].id] = j }
        return out
    }

    /// The assignment with the highest total (Hungarian method). Places beyond the list count as 0.
    private static func pairs(_ fit: [[Double]]) -> [(Int, Int)] {
        let rows = fit.count, cols = fit[0].count, n = max(rows, cols)
        func cost(_ i: Int, _ j: Int) -> Double { i <= rows && j <= cols ? -max(0, fit[i - 1][j - 1]) : 0 }
        var u = [Double](repeating: 0, count: n + 1), v = u, row = [Int](repeating: 0, count: n + 1), way = row
        for i in 1...n {
            row[0] = i
            var j = 0, low = [Double](repeating: .infinity, count: n + 1), used = [Bool](repeating: false, count: n + 1)
            repeat {
                used[j] = true
                let r = row[j]; var step = Double.infinity, next = 0
                for k in 1...n where !used[k] {
                    let x = cost(r, k) - u[r] - v[k]
                    if x < low[k] { low[k] = x; way[k] = j }
                    if low[k] < step { step = low[k]; next = k }
                }
                for k in 0...n { if used[k] { u[row[k]] += step; v[k] -= step } else { low[k] -= step } }
                j = next
            } while row[j] != 0
            repeat { let k = way[j]; row[j] = row[k]; j = k } while j != 0
        }
        return (1...n).filter { $0 <= cols && row[$0] <= rows }.map { (row[$0] - 1, $0 - 1) }
    }

    /// `cover`: a picture's name, "" to remove it, nil to leave it.
    struct Change: Decodable { var id: String; var tags: TagFields; var cover: String? }
    func save(_ raw: Data) throws -> Status {
        struct In: Decodable { var files: [Change] }
        let changes = try JSONDecoder().decode(In.self, from: raw).files
        let work = try changes.map { c -> (Change, URL) in
            guard let url = library.url(c.id) else { throw AppError("A file is no longer in the library.") }
            _ = try c.tags.checked()
            return (c, url)
        }
        guard !work.isEmpty else { throw AppError("There is nothing to save.") }
        // Read now: the file they come from may be the first to change.
        for n in Set(changes.compactMap(\.cover)) where !n.isEmpty {
            guard let d = cover(n) else { throw AppError("The cover is no longer there. Choose it again.") }
            locked { pictures[n] = d }
        }
        let mine = try start("saving")
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var s = Status(step: "saving")
            for (c, url) in work {
                autoreleasepool {
                    do {
                        guard !splitter.working(c.id) else { throw AppError("This recording is being split or listened to. Try again when that is done.") }
                        var picture: TagFile.Cover?
                        if let n = c.cover {
                            if let old = try TagFile.look(url).cover { locked { pictures[Self.name(old)] = old } }
                            picture = n.isEmpty ? .remove : .set(locked { pictures[n]! })
                        }
                        try splitter.store.keepingCuts(c.id, url) { try TagFile.write(c.tags, cover: picture, to: url) }
                        s.done += 1
                    } catch { s.problems.append("\(url.lastPathComponent): \(error.localizedDescription)") }
                }
                finish(mine, s)
            }
            s.step = "saved"
            finish(mine, s)
            library.rescan(); splitter.store.taskEnded?()
        }
        return status
    }

    // MARK: names of the files

    /// Which file this is, whatever its name; nil when there is none.
    private static func number(_ url: URL) -> [UInt64]? {
        var s = stat()
        return lstat(url.path, &s) == 0 ? [UInt64(bitPattern: Int64(s.st_dev)), UInt64(s.st_ino)] : nil
    }
    struct Renamed: Encodable { struct File: Encodable { var id: String; var now: String; var file: String }; var files: [File] = []; var problems: [String] = [] }
    /// New names (without the extension) in the same folder. Another file is never replaced.
    func rename(_ raw: Data) throws -> Renamed {
        struct In: Decodable { struct File: Decodable { var id: String; var name: String }; var files: [File] }
        var out = Renamed(), left: [(id: String, from: URL, to: URL)] = []
        for f in try JSONDecoder().decode(In.self, from: raw).files {
            guard let from = library.url(f.id) else { throw AppError("A file is no longer in the library.") }
            var name = String(f.name.map { "/:\\\n\r\0".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
            while name.hasPrefix(".") { name.removeFirst() }
            while name.utf8.count > 200 { name.removeLast() }
            guard !name.isEmpty else { out.problems.append("\(from.lastPathComponent): the new name would be empty."); continue }
            guard !splitter.working(f.id) else { out.problems.append("\(from.lastPathComponent): it is being split. Try again later."); continue }
            let to = from.deletingLastPathComponent().appendingPathComponent(name + (from.pathExtension.isEmpty ? "" : "." + from.pathExtension))
            if to.lastPathComponent != from.lastPathComponent { left.append((f.id, from, to)) }
        }
        _ = try start("renaming"); defer { stop() }
        // A name in use may become free when its file is renamed first.
        var moving = true
        while moving {
            moving = false
            for x in left {
                // RENAME_EXCL never replaces a file; only a change of capitals is one and the same file.
                let there = Self.number(x.to), same = there != nil && there == Self.number(x.from)
                var failed = renamex_np(x.from.path, x.to.path, same ? 0 : UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                // Some network disks don't know RENAME_EXCL: then looking first has to do.
                if failed == ENOTSUP { failed = there != nil ? EEXIST : renamex_np(x.from.path, x.to.path, 0) == 0 ? 0 : errno }
                guard failed == 0 else {
                    if failed != EEXIST { out.problems.append("\(x.from.lastPathComponent): \(String(cString: strerror(failed)))"); left.removeAll { $0.id == x.id } }
                    continue
                }
                let id = library.renamed(x.from, x.to)
                locked { for (k, v) in coverFiles where v == x.id { coverFiles[k] = id } }
                out.files.append(.init(id: x.id, now: id, file: x.to.lastPathComponent)); left.removeAll { $0.id == x.id }; moving = true
            }
        }
        out.problems += left.map { "\($0.from.lastPathComponent): there already is a file called \($0.to.lastPathComponent)." }
        if !out.files.isEmpty { library.rescan() }
        return out
    }
}
