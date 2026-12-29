import Foundation

/// Splitting sessions: measuring a recording, the songs marked in it (saved as you work) and exporting them.
final class Splitter: @unchecked Sendable {
    struct Saved: Codable { var file: String; var artist = ""; var album = ""; var songs: [Song]; var fadeIn: Double?; var fadeOut: Double? }
    struct Status: Encodable { var step = "measuring"; var progress = 0.0; var error: String?; var folder: String?; var files: [String] = []; var titles: [Song] = []; var editions: [Edition]?; var placed: Placed? }
    struct Opened: Encodable { var duration: Double; var peaksPerSecond: Int; var peaks: String; var saved: Saved?; var folder: String; var format: String; var speechReady: Bool }

    private let lock = NSLock()
    private var features: [String: Features] = [:]
    private var jobs: [String: Status] = [:]
    private var stopping: Set<String> = []
    let store = DataFolder()
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    /// Measures the recording in the background, once.
    func open(_ id: String, _ url: URL) -> Status {
        let begin: Bool = locked {
            if busy(id) { return false }
            if features[id] != nil { jobs[id] = Status(step: "ready", progress: 1); return false }
            if let j = jobs[id], j.error == nil, j.step == "measuring" { return false }
            jobs[id] = Status(); return true
        }
        if begin {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                do {
                    let f = try Analysis.measure(url) { p in locked { jobs[id]?.progress = p } }
                    locked { features = [id: f]; jobs[id] = Status(step: "ready", progress: 1) }
                } catch { locked { jobs[id]?.error = error.localizedDescription } }
            }
        }
        return status(id)
    }
    func status(_ id: String) -> Status { locked { jobs[id] } ?? Status(error: "Open the recording again.") }

    private func measured(_ id: String) throws -> Features {
        guard let f = locked({ features[id] }) else { throw AppError("Open the recording again.") }
        return f
    }
    private func folder(_ url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + " - songs")
    }
    func data(_ id: String, _ url: URL) throws -> Opened {
        let f = try measured(id)
        store.edit(id, url)
        let saved = store.cuts(id, url)
        return Opened(duration: f.duration, peaksPerSecond: Analysis.peaksPerSecond, peaks: Data(f.peaks).base64EncodedString(),
                      saved: saved, folder: folder(url).path, format: Export.sameFormat(url), speechReady: Speech.ready)
    }
    func detect(_ id: String, sensitivity: Double, minSong: Double) throws -> [Song] {
        Analysis.songs(try measured(id), sensitivity: sensitivity, minSong: minSong)
    }

    func save(_ id: String, _ url: URL, _ body: Data) throws -> Saved {
        struct In: Decodable { var artist: String; var album: String; var songs: [Song]; var fadeIn: Double?; var fadeOut: Double? }
        let i = try JSONDecoder().decode(In.self, from: body)
        let s = Saved(file: url.lastPathComponent, artist: i.artist, album: i.album, songs: i.songs, fadeIn: i.fadeIn, fadeOut: i.fadeOut)
        try store.save(s, url)
        return s
    }

    private func busy(_ id: String) -> Bool {
        guard let j = jobs[id], j.error == nil else { return false }
        return ["exporting", "model", "titles", "searching", "placing"].contains(j.step)
    }
    func working(_ id: String) -> Bool { locked { busy(id) } }
    /// A task is running on any recording.
    var active: Bool { locked { jobs.contains { busy($0.key) || ($0.value.step == "measuring" && $0.value.error == nil) } } }
    var listening: Bool { locked { jobs.values.contains { $0.error == nil && ["model", "titles"].contains($0.step) } } }
    func stop(_ id: String) { locked { _ = stopping.insert(id) } }

    // MARK: titles

    /// The words of songs exported with a title help to recognise the same song in later recordings.
    private func remember(_ songs: [Song]) {
        try? store.add(songs.compactMap { s in
            let t = s.title.trimmingCharacters(in: .whitespaces), h = (s.heard ?? []).joined(separator: "\n")
            return t.isEmpty || Titles.words(h).count < 20 ? nil : Known(title: t, heard: h)
        })
    }

    /// Listens to the given songs and looks their words up. Results appear in the status one by one.
    func titles(_ id: String, _ url: URL, _ body: Data) throws -> Status {
        struct In: Decodable { var songs: [Song] }
        let songs = try JSONDecoder().decode(In.self, from: body).songs, duration = try measured(id).duration
        guard !songs.isEmpty, songs.allSatisfy({ $0.start >= 0 && $0.end > $0.start && $0.end <= duration + 1 }) else { throw AppError("There is no song to listen to.") }
        let begin = locked { () -> Bool in
            if busy(id) { return false }
            stopping.remove(id); jobs[id] = Status(step: Speech.ready ? "titles" : "model"); return true
        }
        guard begin else { throw AppError("Something else is still running on this recording.") }
        Task.detached(priority: .userInitiated) { [self] in
            defer { store.taskEnded?() }
            let cancelled = { [self] in locked { stopping.contains(id) } }
            do {
                try Speech.download(cancelled: cancelled) { [self] p in locked { jobs[id]?.progress = p } }
                locked { jobs[id]?.step = "titles"; jobs[id]?.progress = 0 }
                let speech = try Speech(), names = store.known().map { ($0.title, $0.heard) }
                for (i, song) in songs.enumerated() {
                    var s = song
                    var heard = s.heard ?? [], found: [Suggestion] = []
                    if s.heard != nil { found = try await Titles.find(heard, known: names, cancelled: cancelled) }
                    else {
                        for round in Speech.rounds.indices where found.isEmpty {
                            let more = try speech.listen(url, from: s.start, to: s.end, round: round, cancelled: cancelled)
                            if cancelled() { throw CancellationError() }
                            if more.isEmpty { continue }
                            heard += more
                            found = try await Titles.find(heard, known: names, cancelled: cancelled)
                        }
                    }
                    s.heard = heard; s.suggestions = found
                    let done = s
                    locked { jobs[id]?.titles.append(done); jobs[id]?.progress = Double(i + 1) / Double(songs.count) }
                }
                locked { jobs[id]?.step = "titled" }
            } catch {
                locked { if stopping.contains(id) { jobs[id]?.step = "titled" } else { jobs[id]?.error = error.localizedDescription } }
            }
        }
        return status(id)
    }

    // MARK: records

    /// Looks for a record by name, or (`edition`) places one's tracks on the recording. The status has the result.
    func record(_ id: String, _ b: [String: Any]) throws -> Status {
        let f = try measured(id), text = { (k: String) in (b[k] as? String ?? "").trimmingCharacters(in: .whitespaces) }
        let edition = text("edition"), artist = text("artist"), name = text("record"), side = text("side"), cuts = b["cuts"] as? Int ?? 0
        if edition.isEmpty, name.isEmpty { throw AppError("Type the name of the record.") }
        let begin = locked { () -> Bool in
            if busy(id) { return false }
            stopping.remove(id); jobs[id] = Status(step: edition.isEmpty ? "searching" : "placing"); return true
        }
        guard begin else { throw AppError("Something else is still running on this recording.") }
        Task.detached(priority: .userInitiated) { [self] in
            defer { store.taskEnded?() }
            let cancelled = { [self] in locked { stopping.contains(id) } }
            do {
                if edition.isEmpty {
                    let found = try await Records.search(artist: artist, record: name, cancelled: cancelled)
                    locked { jobs[id] = Status(step: "found", editions: found) }
                } else {
                    let r = try await Records.tracks(edition, cancelled: cancelled)
                    let p = Records.place(r.tracks, artist: r.artist, album: r.album, side: side, cuts: cuts, on: f)
                    locked { jobs[id] = Status(step: "placed", placed: p) }
                }
            } catch {
                locked { if stopping.contains(id) { jobs[id] = Status(step: "stopped") } else { jobs[id]?.error = error.localizedDescription } }
            }
        }
        return status(id)
    }

    /// Writes the included songs into `<recording> - songs`, next to the recording. Never overwrites a file.
    func export(_ id: String, _ url: URL, _ saved: Saved, m4a: Bool, done: @escaping () -> Void) throws -> Status {
        let songs = saved.songs.filter(\.include), dir = folder(url), duration = try measured(id).duration
        guard !songs.isEmpty else { throw AppError("No song is ticked.") }
        guard songs.allSatisfy({ $0.start >= 0 && $0.end > $0.start && $0.end <= duration + 1 }) else { throw AppError("A song has impossible times.") }
        let fades = (saved.fadeIn ?? 0, saved.fadeOut ?? 0)
        guard (0...60).contains(fades.0), (0...60).contains(fades.1) else { throw AppError("The fades can be up to 60 seconds.") }
        let begin = locked { () -> Bool in
            if busy(id) { return false }
            jobs[id] = Status(step: "exporting", folder: dir.path); return true
        }
        guard begin else { throw AppError("Something else is still running on this recording.") }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            do {
                let fm = FileManager.default, ext = m4a ? "m4a" : Export.sameFormat(url)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                // Numbers from the record (side B starts at 7, say), as long as every song has its own.
                let known = songs.compactMap(\.track), numbers = Set(known).count == songs.count ? known : Array(1...songs.count)
                for (i, s) in songs.enumerated() {
                    let title = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let safe = String((title.isEmpty ? "Song \(i + 1)" : title).map { "/:\\\n\r".contains($0) ? "-" : $0 }.prefix(120))
                    let base = String(format: "%02d ", numbers[i]) + safe
                    var dest = dir.appendingPathComponent("\(base).\(ext)"), n = 2
                    while fm.fileExists(atPath: dest.path) { dest = dir.appendingPathComponent("\(base) (\(n)).\(ext)"); n += 1 }
                    try Export.write(url, from: s.start, to: s.end, into: dest,
                                     tags: Tags(title: title.isEmpty ? "Song \(i + 1)" : title, artist: saved.artist, album: saved.album, track: numbers[i], of: max(songs.count, numbers.max()!)),
                                     fadeIn: fades.0, fadeOut: fades.1)
                    locked { jobs[id]?.files.append(dest.lastPathComponent.precomposedStringWithCanonicalMapping); jobs[id]?.progress = Double(i + 1) / Double(songs.count) }
                }
                remember(songs)
                locked { jobs[id]?.step = "exported" }
            } catch { locked { jobs[id]?.error = error.localizedDescription } }
            done(); store.taskEnded?()
        }
        return status(id)
    }
}
