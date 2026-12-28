import Foundation

/// A key is missing or was refused: "app" (the application's) or "user" (the person's own).
struct KeyNeeded: LocalizedError { var which: String; var errorDescription: String? }

/// Recognises published songs by their sound. fpcalc (Chromaprint) makes a fingerprint on this Mac;
/// only that and the song's length go to acoustid.org, never the recording. For the tag editor only.
enum AcoustID {
    /// AudioManager's own key, from acoustid.org/new-application. Made to be public. While it is empty, the app asks for one.
    static let builtIn = ""
    static var appKey: String { builtIn.isEmpty ? Settings.shared.get("acoustidApp", "") : builtIn }
    static var userKey: String { Settings.shared.get("acoustidUser", "") }

    /// What a file may be: a recording, on one of its releases.
    struct Candidate: Encodable {
        var title: String, artist: String
        var album = "", albumArtist = "", year = "", track = "", disc = ""
        var release = "", group = "", about = ""
        var score: Double
        fileprivate var plain = false, date = 99999999, tracks = 0
        private enum CodingKeys: String, CodingKey { case title, artist, album, albumArtist, year, track, disc, release, group, about, score }
    }

    static func fingerprint(_ url: URL) throws -> (seconds: Double, print: String)? {
        struct Out: Decodable { var duration: Double; var fingerprint: String }
        let tool = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/fpcalc").path
        guard FileManager.default.isExecutableFile(atPath: tool) else { throw AppError("A part of AudioManager is missing (fpcalc). Install the app again.") }
        let r = try runCommand(tool, ["-json", url.path])
        // Warnings may come before the answer.
        guard let line = r.output.split(separator: "\n").last(where: { $0.hasPrefix("{") }), let o = try? JSONDecoder().decode(Out.self, from: Data(line.utf8)), !o.fingerprint.isEmpty else { return nil }
        return (o.duration, o.fingerprint)
    }

    private struct Answer: Decodable {
        struct Problem: Decodable { var code: Int; var message: String }
        struct Artist: Decodable { var name: String; var joinphrase: String? }
        struct Day: Decodable { var year: Int?; var month: Int?; var day: Int? }
        struct Track: Decodable { var position: Int?; var title: String?; var artists: [Artist]? }
        struct Medium: Decodable { var position: Int?; var format: String?; var track_count: Int?; var tracks: [Track]? }
        struct Release: Decodable { var id: String; var title: String?; var country: String?; var date: Day?; var artists: [Artist]?; var medium_count: Int?; var track_count: Int?; var mediums: [Medium]? }
        struct Group: Decodable { var id: String; var title: String?; var type: String?; var secondarytypes: [String]?; var artists: [Artist]?; var releases: [Release]? }
        struct Recording: Decodable { var title: String?; var artists: [Artist]?; var releasegroups: [Group]? }
        struct Result: Decodable { var score: Double; var recordings: [Recording]? }
        var status: String; var error: Problem?; var results: [Result]?
    }

    /// At most three questions a second, as the service asks; when it is busy, ever longer pauses.
    static func lookup(_ seconds: Double, _ print: String, cancelled: () -> Bool) async throws -> [Candidate] {
        let base = Settings.shared.testing ? Settings.shared.arg("--records") : nil
        var r = URLRequest(url: URL(string: (base ?? "https://api.acoustid.org") + "/v2/lookup")!, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("AudioManager", forHTTPHeaderField: "User-Agent")
        r.setValue(appKey, forHTTPHeaderField: "Acoustid-App-Key")
        if !userKey.isEmpty { r.setValue(userKey, forHTTPHeaderField: "Acoustid-User-Key") }
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // Fingerprints only have letters, digits, - and _.
        r.httpBody = Data("format=json&meta=recordings+releasegroups+releases+tracks&duration=\(Int(seconds.rounded()))&fingerprint=\(print)".utf8)
        var pause = 0.4
        for _ in 0..<7 {
            let until = Date().addingTimeInterval(pause)
            while until.timeIntervalSinceNow > 0 {
                if cancelled() { throw CancellationError() }
                try await Task.sleep(nanoseconds: UInt64(min(0.2, max(0, until.timeIntervalSinceNow)) * 1e9))
            }
            let (d, resp) = try await URLSession.shared.data(for: r), code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let a = try? JSONDecoder().decode(Answer.self, from: d)
            if let a, a.status == "ok" { return candidates(a) }
            switch a?.error?.code {
            case 4: throw KeyNeeded(which: "app", errorDescription: "AcoustID doesn't know this application key.")
            case 6: throw KeyNeeded(which: "user", errorDescription: "AcoustID doesn't know your personal key.")
            case 21: throw KeyNeeded(which: "user", errorDescription: "AcoustID asks for your personal key.")
            default: break
            }
            guard code == 429 || code >= 500 else { throw AppError("AcoustID answered with error \(code)" + (a?.error.map { ": \($0.message)" } ?? "") + ".") }
            pause = max(1, pause * 2)
        }
        throw AppError("AcoustID is busy. Try again in a few minutes.")
    }

    private static func names(_ a: [Answer.Artist]?) -> String {
        guard let a else { return "" }
        return a.enumerated().map { i, x in x.name + (x.joinphrase ?? (i + 1 < a.count ? ", " : "")) }.joined()
    }
    private static func candidates(_ a: Answer) -> [Candidate] {
        var out: [Candidate] = []
        for r in a.results ?? [] where r.score >= 0.5 {
            for x in r.recordings ?? [] {
                guard let title = x.title, !title.isEmpty else { continue }
                let artist = names(x.artists), before = out.count
                for g in x.releasegroups ?? [] {
                    for e in g.releases ?? [] {
                        guard let m = e.mediums?.first(where: { $0.tracks?.isEmpty == false }), let t = m.tracks?.first else { continue }
                        var c = Candidate(title: t.title ?? title, artist: t.artists.map(names) ?? artist, score: r.score)
                        c.album = e.title ?? g.title ?? ""; c.albumArtist = names(e.artists ?? g.artists)
                        c.year = e.date?.year.map { String(format: "%04d", $0) } ?? ""
                        c.track = t.position.map { p in m.track_count.map { "\(p)/\($0)" } ?? "\(p)" } ?? ""
                        if let n = e.medium_count, n > 1, let p = m.position { c.disc = "\(p)/\(n)" }
                        c.release = e.id; c.group = g.id
                        c.about = [c.year, e.country ?? "", m.format ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        c.plain = g.type == "Album" && (g.secondarytypes ?? []).isEmpty
                        if let y = e.date?.year { c.date = y * 10000 + (e.date?.month ?? 12) * 100 + (e.date?.day ?? 31) }
                        c.tracks = e.track_count ?? 0
                        out.append(c)
                    }
                }
                if out.count == before { out.append(Candidate(title: title, artist: artist, score: r.score)) }
            }
        }
        return out
    }

    /// Best first. Files kept together are most likely from one record: the one that most of them are on, rather than
    /// a different compilation for each. `album`: what the tags say now.
    static func rank(_ found: [String: [Candidate]], together: [String: String], album: [String: String]) -> [String: [Candidate]] {
        var groups: [String: Set<String>] = [:], releases = groups, size: [String: Int] = [:]
        for (id, list) in found where !list.isEmpty {
            let k = together[id] ?? ""
            size[k, default: 0] += 1
            for c in list where !c.release.isEmpty { groups[k + c.group, default: []].insert(id); releases[k + c.release, default: []].insert(id) }
        }
        return found.reduce(into: [:]) { out, x in
            let k = together[x.key] ?? "", n = Double(size[k] ?? 1), now = Titles.plain(album[x.key] ?? "")
            func worth(_ c: Candidate) -> Double {
                guard !c.release.isEmpty else { return 6 * c.score }
                return 6 * c.score + 2 * Double(groups[k + c.group]!.count) / n + Double(releases[k + c.release]!.count) / n
                    + (c.plain ? 0.8 : 0) + (!now.isEmpty && Titles.plain(c.album) == now ? 1 : 0) + (n > 2 && c.tracks == Int(n) ? 0.3 : 0)
            }
            let sorted = x.value.map { ($0, worth($0)) }.sorted { ($1.1, $0.0.date, $0.0.release) < ($0.1, $1.0.date, $1.0.release) }
            var seen = Set<String>()
            out[x.key] = Array(sorted.map(\.0).filter { seen.insert([$0.title, $0.artist, $0.release, $0.track].joined(separator: "\0")).inserted }.prefix(30))
        }
    }
}

/// Front covers from the Cover Art Archive, the pictures of MusicBrainz.
enum CoverArt {
    /// The archive may point to plain http, which macOS refuses: the same address works with https.
    private final class Secure: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler done: @escaping (URLRequest?) -> Void) {
            var q = newRequest
            if let u = q.url, u.scheme == "http", u.host != "127.0.0.1", var c = URLComponents(url: u, resolvingAgainstBaseURL: false) { c.scheme = "https"; q.url = c.url }
            done(q)
        }
    }
    private static let session = URLSession(configuration: .default, delegate: Secure(), delegateQueue: nil)

    /// Of this edition, or else of the record in general. Up to 1200 pixels. Nil when there is none.
    static func front(release: String, group: String) async throws -> Data? {
        let base = (Settings.shared.testing ? Settings.shared.arg("--records") : nil) ?? "https://coverartarchive.org"
        for (kind, id) in [("release", release), ("release-group", group)] where UUID(uuidString: id) != nil {
            for attempt in 0..<3 {
                var r = URLRequest(url: URL(string: "\(base)/\(kind)/\(id)/front-1200")!, timeoutInterval: 30)
                r.setValue("AudioManager", forHTTPHeaderField: "User-Agent")
                let (d, resp) = try await session.data(for: r), code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200, TagFile.kind(d) != nil { return d }
                guard code == 429 || code >= 500 else { break }
                if attempt == 2 { throw AppError("The Cover Art Archive is busy. Try again in a few minutes.") }
                try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
            }
        }
        return nil
    }
}
