import Foundation

/// One edition of a record, as listed by MusicBrainz.
struct Edition: Codable { var id: String; var title: String; var artist: String; var about: String; var group: String? }

struct RecordTrack { var title: String; var artist: String; var number: Int; var label: String; var side: String; var seconds: Double? }

/// A record's tracks placed on a recording.
struct Placed: Codable {
    struct Choice: Codable { var key: String; var label: String }
    var artist: String, album: String
    var choices: [Choice], side: String     // the sides it can hold, and the ones chosen
    var songs: [Song]                       // without times (0) when the edition has no track lengths
    var timed: Bool, fits: Bool
    var listed: Bool                        // the edition has all its track lengths
}

/// Track lists from MusicBrainz, a free music database. Only the names typed by the user are sent.
enum Records {
    /// One question a second at most, as the service asks. It is often busy: then ask again, calmly.
    private actor Service {
        private var answers: [String: Data] = [:]
        private var next = Date.distantPast

        func get(_ path: String, _ query: [String: String], cancelled: () -> Bool) async throws -> Data {
            let base = Settings.shared.testing ? Settings.shared.arg("--records") : nil
            var c = URLComponents(string: (base ?? "https://musicbrainz.org") + "/ws/2/" + path)!
            c.queryItems = (query.merging(["fmt": "json"]) { a, _ in a }).sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            let url = c.url!
            if let a = answers[url.absoluteString] { return a }
            var r = URLRequest(url: url, timeoutInterval: 15)
            r.setValue("AudioManager", forHTTPHeaderField: "User-Agent")
            for attempt in 0..<10 {
                // The turn is taken before waiting, so that two questions never go out together.
                let turn = max(Date(), next)
                next = turn.addingTimeInterval(attempt < 4 ? 1.2 : 3)
                repeat {
                    if cancelled() { throw CancellationError() }
                    try await Task.sleep(nanoseconds: UInt64(min(0.2, max(0, turn.timeIntervalSinceNow)) * 1e9))
                } while turn.timeIntervalSinceNow > 0
                let (d, resp) = try await URLSession.shared.data(for: r)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 { answers[url.absoluteString] = d; return d }
                guard code == 429 || code >= 500 else { throw AppError("MusicBrainz answered with error \(code).") }
                if let s = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) {
                    next = max(next, Date().addingTimeInterval(min(s, 15)))
                }
            }
            throw AppError("MusicBrainz is busy. Try again in a few minutes.")
        }
    }
    private static let service = Service()

    private struct Credit: Decodable { var name: String; var joinphrase: String? }
    private struct Label: Decodable { struct Name: Decodable { var name: String? }; var label: Name? }
    private struct Track: Decodable { struct Recording: Decodable { var length: Double? }; var title: String; var number: String?; var length: Double?; var recording: Recording?; var credit: [Credit]?
        enum CodingKeys: String, CodingKey { case title, number, length, recording, credit = "artist-credit" } }
    private struct Medium: Decodable { var position: Int?; var format: String?; var tracks: [Track]?; var count: Int?
        enum CodingKeys: String, CodingKey { case position, format, tracks, count = "track-count" } }
    private struct Release: Decodable { var id: String; var title: String; var date: String?; var country: String?; var disambiguation: String?
        var credit: [Credit]?; var labels: [Label]?; var media: [Medium]?; var group: Group?
        struct Group: Decodable { struct Genre: Decodable { var name: String; var count: Int }; var id: String?; var genres: [Genre]? }
        enum CodingKeys: String, CodingKey { case id, title, date, country, disambiguation, media, group = "release-group", credit = "artist-credit", labels = "label-info" }
        var artist: String { Records.names(credit) } }
    private static func names(_ c: [Credit]?) -> String { (c ?? []).map { $0.name + ($0.joinphrase ?? "") }.joined() }
    private struct Found: Decodable { var releases: [Release] }

    /// Vinyl editions first; any edition when there is none on vinyl.
    static func search(artist: String, record: String, cancelled: () -> Bool) async throws -> [Edition] {
        func all(_ field: String, _ s: String) -> String? {
            // Letters, digits and apostrophes only, in lower case: nothing the search would read as a command.
            let w = s.lowercased().replacingOccurrences(of: "’", with: "'").components(separatedBy: CharacterSet.alphanumerics.union(["'"]).inverted).filter { $0.contains { $0 != "'" } }
            return w.isEmpty ? nil : "\(field):(" + w.map { "+" + $0 }.joined(separator: " ") + ")"
        }
        let parts = [all("release", record), all("artist", artist)].compactMap { $0 }
        guard !parts.isEmpty else { throw AppError("Type the name of the record.") }
        for only in [["format:*vinyl*"], []] {
            let d = try await service.get("release/", ["query": (parts + only).joined(separator: " AND "), "limit": "40"], cancelled: cancelled)
            let list = try JSONDecoder().decode(Found.self, from: d).releases
            if list.isEmpty { continue }
            return list.map { r in
                let media = r.media ?? [], formats = media.compactMap(\.format), n = media.compactMap(\.count).reduce(0, +)
                let format = formats.first.map { (formats.count > 1 ? "\(formats.count) × " : "") + $0 }
                let label = r.labels?.compactMap { $0.label?.name }.first
                let about = [r.date.map { String($0.prefix(4)) }, r.country, label, format, n > 0 ? "\(n) tracks" : nil, r.disambiguation]
                return Edition(id: r.id, title: r.title, artist: r.artist, about: about.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), group: r.group?.id)
            }
        }
        return []
    }

    static func tracks(_ id: String, cancelled: () -> Bool) async throws -> (artist: String, album: String, year: String, genre: String, group: String, tracks: [RecordTrack]) {
        guard UUID(uuidString: id) != nil else { throw AppError("Unknown record.") }
        let d = try await service.get("release/" + id, ["inc": "recordings artist-credits release-groups genres"], cancelled: cancelled)
        let r = try JSONDecoder().decode(Release.self, from: d)
        var out: [RecordTrack] = []
        for (i, m) in (r.media ?? []).enumerated() {
            for t in m.tracks ?? [] {
                // "A1", "ONE 1" or "AA": the side is what comes before the last digits. Plain numbers don't tell it.
                let side = (t.number ?? "").replacingOccurrences(of: #"[\s.\-]*\d*[a-z]?$"#, with: "", options: .regularExpression)
                out.append(RecordTrack(title: t.title, artist: t.credit?.isEmpty == false ? names(t.credit) : r.artist, number: out.count + 1, label: t.number ?? "\(out.count + 1)", side: "\(i + 1)/\(side)",
                                       seconds: (t.length ?? t.recording?.length).flatMap { $0 > 5000 ? $0 / 1000 : nil }))
            }
        }
        guard !out.isEmpty else { throw AppError("This edition has no track list. Choose another one.") }
        // The genre most people chose, in capitals: "Trip Hop".
        let genre = r.group?.genres?.max { ($0.count, $1.name) < ($1.count, $0.name) }?.name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return (r.artist, r.title, String((r.date ?? "").prefix(4)), genre ?? "", r.group?.id ?? "", out)
    }

    // MARK: placing the tracks

    /// `side`: a key from `choices`, or empty to find which sides were recorded. `cuts`: songs ticked now.
    static func place(_ tracks: [RecordTrack], artist: String, album: String, side: String, cuts: Int, on f: Features) -> Placed {
        var sides: [[RecordTrack]] = []
        for t in tracks { if sides.last?.first?.side == t.side { sides[sides.count - 1].append(t) } else { sides.append([t]) } }
        let names = sides.enumerated().map { i, s -> String in
            let n = s[0].side.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            return n.isEmpty ? "\(i + 1)" : n
        }
        var runs: [(key: String, label: String, tracks: [RecordTrack])] = []
        for a in sides.indices { for b in a..<sides.count {
            let label = a == 0 && b == sides.count - 1 ? "Whole record" : a == b ? "Side \(names[a])" : "Sides \(names[a])–\(names[b])"
            runs.append(("\(a)-\(b)", label, Array(sides[a...b].joined())))
        } }
        let choices = runs.map { Placed.Choice(key: $0.key, label: $0.label) }
        let wanted = runs.filter { $0.key == side }, timed = tracks.allSatisfy { $0.seconds != nil }
        func result(_ r: (key: String, label: String, tracks: [RecordTrack]), _ songs: [Song], timed: Bool, fits: Bool) -> Placed {
            Placed(artist: artist, album: album, choices: choices, side: r.key, songs: songs, timed: timed, fits: fits, listed: tracks.allSatisfy { $0.seconds != nil })
        }
        if timed {
            var best: (run: Int, fit: Fit)?
            let open = wanted.isEmpty ? runs : wanted
            for (i, r) in open.enumerated() {
                // Sides that can't fit in the recording are left out, unless asked for.
                if wanted.isEmpty, r.tracks.compactMap(\.seconds).reduce(0, +) * 0.95 > f.duration + 15 { continue }
                if let x = fit(r.tracks, f), x.score > best?.fit.score ?? -.infinity { best = (i, x) }
            }
            if let best { return result(open[best.run], best.fit.songs, timed: true, fits: best.fit.good) }
        }
        let r = wanted.first ?? runs.first { $0.tracks.count == cuts } ?? runs.first { $0.label == "Whole record" }!
        return result(r, r.tracks.map { Song(start: 0, end: 0, title: $0.title, track: $0.number) }, timed: false, fits: r.tracks.count == cuts)
    }

    struct Fit { var songs: [Song]; var score: Double; var good: Bool }

    /// Finds the most likely start and end of every track: lengths near the listed ones, changes where it is quiet,
    /// little music left out, one speed for the whole recording (turntables run a little fast or slow).
    static func fit(_ tracks: [RecordTrack], _ f: Features) -> Fit? {
        let n = f.level.count, hop = Features.hop, count = tracks.count
        guard n > 40, count > 0 else { return nil }
        let level = f.level.map(Double.init), sorted = level.filter { $0 > -85 }.sorted()
        guard sorted.count > 40 else { return nil }
        // Quiet: 1 at the level of the groove noise, 0 at the level of the music.
        let floor = sorted[sorted.count / 50], loud = sorted[sorted.count * 3 / 4]
        let quiet = level.map { 1 - min(1, max(0, ($0 - floor - 3) / max(12, loud - floor - 6))) }
        var sum = [0.0], music = [0.0]          // music: seconds of it so far, as the price of leaving it out
        for q in quiet { sum.append(sum.last! + q); music.append(music.last! + (q < 0.6 ? hop * 0.05 : 0)) }
        func mean(_ a: Int, _ b: Int) -> Double { let a = max(0, a), b = min(n, b); return a < b ? (sum[b] - sum[a]) / Double(b - a) : 1 }
        // A place `t` is the moment before piece t; there are n + 1 of them.
        let change = (0...n).map { 3 * mean($0 - 1, $0 + 1) }
        let onset = (0...n).map { 1.5 * max(0, mean($0 - 3, $0) - ($0 == n ? 1 : mean($0, $0 + 8))) }
        let finish = (0...n).map { 1.5 * max(0, mean($0, $0 + 3) - ($0 == 0 ? 1 : mean($0 - 8, $0))) }
        let drift = hop / 4                     // price of a length 1 s off: 1/4

        var best: (score: Double, starts: [Int], ends: [Int], joined: [Bool])?
        for step in -20...20 {
            let speed = 1 + Double(step) * 0.0025
            var start = (0...n).map { onset[$0] - music[$0] }
            var endFrom: [[Int32]] = [], startFrom: [[Int32]] = []      // for each place: where it came from (joined: -1)
            var end = [Double]()
            for i in 0..<count {
                let long = Int((tracks[i].seconds! / speed / hop).rounded())
                // The track's end: its start plus its length, or somewhat off at a price.
                end = [Double](repeating: -1e9, count: n + 1)
                var from = [Int32](repeating: 0, count: n + 1)
                for t in 0...n {
                    if t >= long { end[t] = start[t - long]; from[t] = Int32(t - long) }
                    if t > 0, end[t - 1] - drift > end[t] { end[t] = end[t - 1] - drift; from[t] = from[t - 1] }
                }
                // Coming back from beyond the end of the recording, when it stops early.
                var over = -1e9, overFrom: Int32 = 0
                for s in max(0, n - long + 1)...n {
                    let x = start[s] - drift * Double(s + long - n)
                    if x > over { over = x; overFrom = Int32(s) }
                }
                for t in stride(from: n, through: 0, by: -1) {
                    if over > end[t] { end[t] = over; from[t] = overFrom } else { over = end[t]; overFrom = from[t] }
                    over -= drift
                    if Int(from[t]) >= t { end[t] = -1e9 }
                }
                endFrom.append(from)
                if i == count - 1 { break }
                // The next one starts right there, or after a break (turning the record over).
                let newSide = tracks[i + 1].side != tracks[i].side
                var after = -1e9, afterFrom: Int32 = 0
                var next = [Double](repeating: -1e9, count: n + 1), came = [Int32](repeating: -1, count: n + 1)
                for t in 0...n {
                    let x = end[t] + finish[t] + music[t]
                    if x > after { after = x; afterFrom = Int32(t) }
                    let joined = end[t] + change[t], broken = after - music[t] + onset[t] - (newSide ? 0 : 3)
                    if broken > joined, Int(afterFrom) < t { next[t] = broken; came[t] = afterFrom } else { next[t] = joined }
                }
                startFrom.append(came); start = next
            }
            var last = 0, top = -Double.infinity
            for t in 0...n { let x = end[t] + finish[t] - (music[n] - music[t]); if x > top { top = x; last = t } }
            top -= abs(speed - 1) * 30
            guard top > -1e8, top > best?.score ?? -.infinity else { continue }
            var starts = [Int](repeating: 0, count: count), ends = starts, joined = [Bool](repeating: false, count: count)
            var t = last
            for i in stride(from: count - 1, through: 0, by: -1) {
                ends[i] = t; starts[i] = Int(endFrom[i][t])
                if i > 0 { let c = startFrom[i - 1][starts[i]]; joined[i] = c < 0; t = c < 0 ? starts[i] : Int(c) }
            }
            best = (top, starts, ends, joined)
        }
        guard let best else { return nil }

        // From the places to exact cuts: whole fade-outs, a little air before the first note, nothing in common.
        func pause(_ t: Int) -> (Int, Int)? {
            guard let m = (max(0, t - 4)..<min(n, t + 4)).max(by: { quiet[$0] < quiet[$1] }), quiet[m] > 0.7 else { return nil }
            var a = m, b = m + 1
            while a > 0, quiet[a - 1] > 0.7 { a -= 1 }
            while b < n, quiet[b] > 0.7 { b += 1 }
            return (a, b)
        }
        var songs = tracks.indices.map { i in Song(start: Double(best.starts[i]) * hop, end: Double(best.ends[i]) * hop, title: tracks[i].title, track: tracks[i].number) }
        for i in songs.indices {
            if let (a, b) = pause(best.starts[i]), b < best.ends[i] { songs[i].start = max(Double(b) * hop - 0.5, Double(a + b) / 2 * hop) }
            if let (a, _) = pause(best.ends[i]), a > best.starts[i] { songs[i].end = Double(a) * hop + 2 }
        }
        for i in songs.indices {
            songs[i].end = min(songs[i].end, i + 1 < songs.count ? songs[i + 1].start : f.duration)
            if songs[i].end - songs[i].start < 1 { return nil }
        }
        let off = zip(tracks, zip(best.starts, best.ends)).map { abs(Double($1.1 - $1.0) * hop - $0.seconds!) - $0.seconds! * 0.05 }
        let covered = zip(best.starts, best.ends).map { music[$1] - music[$0] }.reduce(0, +), missed = (music[n] - covered) / 0.05
        return Fit(songs: songs, score: best.score, good: off.allSatisfy { $0 < 12 } && missed < 60)
    }
}
