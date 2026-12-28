import Foundation

/// The tag editor: the files of one folder, a record's track list for them, and saving. One job at a time.
final class TagEditor: @unchecked Sendable {
    struct File: Encodable { var id: String; var file: String; var duration: Double; var tags: TagFields; var problem: String? }
    struct Release: Encodable {
        struct Track: Encodable { var title: String; var artist: String; var number: Int; var label: String; var seconds: Double? }
        var artist: String, album: String, year: String, tracks: [Track]
        var match: [String: Int]        // file → place in `tracks`
    }
    struct Status: Encodable { var step = ""; var error: String?; var editions: [Edition]?; var release: Release?; var done = 0; var problems: [String] = [] }

    private let library: Library, splitter: Splitter
    private let lock = NSLock()
    private var now = Status(), job = 0
    init(library: Library, splitter: Splitter) { self.library = library; self.splitter = splitter }
    private func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }
    var status: Status { locked { now } }
    var saving: Bool { locked { now.step == "saving" } }

    /// All the files next to this one.
    func open(_ id: String) throws -> [File] {
        guard let url = library.url(id) else { throw AppError("This file is no longer in the library.") }
        let folder = url.deletingLastPathComponent().path
        let near = library.all.filter { library.url($0.id)?.deletingLastPathComponent().path == folder }
        guard near.count <= 500 else { throw AppError("This folder has more than 500 files. Move the ones to edit to their own folder.") }
        return near.map { t in
            do {
                var f = try TagFile.read(library.url(t.id)!)
                // Known by the player in some other way (an old-style tag).
                if f.title == nil, t.title != (t.file as NSString).deletingPathExtension { f.title = t.title }
                if f.artist == nil, !t.artist.isEmpty { f.artist = t.artist }
                if f.album == nil, !t.album.isEmpty { f.album = t.album }
                return File(id: t.id, file: t.file, duration: t.duration, tags: f)
            } catch { return File(id: t.id, file: t.file, duration: t.duration, tags: TagFields(title: t.title, artist: t.artist, album: t.album), problem: error.localizedDescription) }
        }
    }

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
            catch { finish(mine, Status(step: step, error: error.localizedDescription)) }
        }
        return status
    }

    func search(artist: String, record: String) throws -> Status {
        try lookUp("searching") { Status(step: "found", editions: try await Records.search(artist: artist, record: record, cancelled: $0)) }
    }

    struct Wanted: Decodable { struct File: Decodable { var id: String; var title: String; var track: String; var duration: Double }; var edition: String; var files: [File] }
    func edition(_ raw: Data) throws -> Status {
        let w = try JSONDecoder().decode(Wanted.self, from: raw)
        return try lookUp("looking") {
            let r = try await Records.tracks(w.edition, cancelled: $0)
            let list = r.tracks.map { t in Release.Track(title: t.title, artist: t.artist, number: t.number, label: t.label, seconds: t.seconds) }
            return Status(step: "looked", release: Release(artist: r.artist, album: r.album, year: r.year, tracks: list, match: Self.match(w.files, r.tracks)))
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

    struct Change: Decodable { var id: String; var tags: TagFields }
    func save(_ raw: Data) throws -> Status {
        struct In: Decodable { var files: [Change] }
        let changes = try JSONDecoder().decode(In.self, from: raw).files
        let work = try changes.map { c -> (Change, URL) in
            guard let url = library.url(c.id) else { throw AppError("A file is no longer in the library.") }
            _ = try c.tags.checked()
            return (c, url)
        }
        guard !work.isEmpty else { throw AppError("There is nothing to save.") }
        let mine = try start("saving")
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var s = Status(step: "saving")
            for (c, url) in work {
                do {
                    guard !splitter.working(c.id) else { throw AppError("This recording is being split or listened to. Try again when that is done.") }
                    try splitter.store.keepingCuts(c.id, url) { try TagFile.write(c.tags, to: url) }
                    s.done += 1
                } catch { s.problems.append("\(url.lastPathComponent): \(error.localizedDescription)") }
                finish(mine, s)
            }
            s.step = "saved"
            finish(mine, s)
            library.rescan()
        }
        return status
    }
}
