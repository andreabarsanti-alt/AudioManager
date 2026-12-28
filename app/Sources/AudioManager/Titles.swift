import Foundation

struct Suggestion: Codable, Equatable { var title: String; var artist: String; var match: Double; var source: String }

/// Finds a song from its (imperfectly) heard words. A title is usually sung in the song, so repeated and line-long
/// phrases are looked up as titles on LRCLIB, a free lyrics database; only songs whose whole lyrics fit what was
/// heard are kept. Short phrases are all that is sent.
enum Titles {
    static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
            .replacingOccurrences(of: "['’`]", with: "", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    private static func triples(_ w: [String]) -> Set<String> {
        guard w.count >= 3 else { return [] }
        return Set((0...(w.count - 3)).map { (i: Int) -> String in w[i..<(i + 3)].joined(separator: " ") })
    }

    /// Share of what was heard that is in the lyrics (0…1); 0 when too little fits to mean anything.
    static func match(heard: [String], lyrics: [String]) -> Double {
        let a = triples(heard), b = triples(lyrics)
        guard a.count >= 12 else { return 0 }
        let hits = a.intersection(b).count
        // Very long texts (medleys, whole shows) fit by chance.
        return hits < 6 ? 0 : Double(hits) / Double(a.count) * min(1, 900 / Double(max(b.count, 1)))
    }

    /// Words that say little on their own (English, Italian, Spanish, French, German).
    private static let small = Set("""
        a an the and or but if so of to in on at for from with by as is are was were be been am im its it ive id ill hes shes were youre theyre \
        i me my you your he him his she her we us our they them their this that these those there here what when where who how why \
        do does did dont didnt can cant could will wont would got get gonna have has had not no yes yeah yea oh ooh ah hey la na da uh huh whoa \
        just all well now then than up down out go going know say said like one come let \
        il lo l gli le un uno una e ed o di del della dei da dal con per che chi non mi ti si ci vi se ma io tu lui lei noi voi loro sono sei ho hai ha \
        el los las y de que en es no se su mi tu un una por para con yo \
        je tu les des du et est que qui ne pas dans sur pour mon ma ton ta der die das und ich du ist nicht ein eine
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    /// A title rarely ends (or starts) in the middle of an expression.
    private static let openEnd = Set("a an the and or but of at for from with as im its ive youre my your his her our their if so that when il lo la gli le un una e di del della che per con el los y de je les des du et der die das und ich".split(separator: " ").map(String.init))
    private static let openStart = Set("and or but so than e ed o ma y et und".split(separator: " ").map(String.init))

    /// The likeliest titles among the words: phrases sung more than once, or that open or close a line, and that
    /// make sense alone. A search also finds longer titles, so a phrase containing a chosen one is left out.
    static func phrases(_ lines: [[String]], limit: Int = 16) -> [String] {
        var edge: [[String]: Double] = [:], count: [[String]: Int] = [:]
        for l in lines {
            for n in 1...6 where l.count >= n {
                for i in 0...(l.count - n) {
                    let p = Array(l[i..<(i + n)])
                    count[p, default: 0] += 1
                    edge[p, default: 0] += (i == 0 ? 0.4 : 0) + (i + n == l.count ? 1 : 0)
                }
            }
        }
        var ranked: [(phrase: [String], text: String, score: Double)] = []
        for (p, c) in count {
            let text = p.joined(separator: " "), big = p.filter { !small.contains($0) }.count
            guard text.count >= 5, Set(p).count > 1 || p.count == 1 else { continue }
            if p.count == 1, big == 0 || (c < 2 && edge[p]! < 1) { continue }
            // Counts are damped: a refrain sung 20 times is not 20 times likelier than a line sung twice.
            var s = log2(1 + Double(c)) + 0.8 * log2(1 + edge[p]!)
            s *= [0.55, 1.0, 1.15, 1.1, 1.0, 0.85][p.count - 1]
            s *= big == 0 ? 0.35 : 0.8 + 0.2 * Double(min(big, 3))
            if c == 1 { s *= 0.75 }
            if openEnd.contains(p.last!) { s *= 0.35 } else if ["to", "in", "on", "by", "is", "are", "was", "were"].contains(p.last!) { s *= 0.7 }
            if openStart.contains(p[0]) { s *= 0.4 }
            ranked.append((p, text, s))
        }
        ranked.sort { ($0.score, $1.text) > ($1.score, $0.text) }
        var out: [(text: String, narrow: Bool)] = []
        for r in ranked {
            // Two common words, or one, match too many titles to stand in for the longer phrase.
            if out.contains(where: { $0.narrow && (" " + r.text + " ").contains(" " + $0.text + " ") }) { continue }
            let big = r.phrase.filter { !small.contains($0) }.count
            out.append((r.text, r.phrase.count >= 3 && big >= 1 || big >= 2))
            if out.count == limit { break }
        }
        return out.map(\.text)
    }

    private struct Record: Decodable { var trackName: String?; var artistName: String?; var plainLyrics: String? }

    /// One question at a time, at a calm pace, waiting when the service asks to. Answers are kept while the app runs.
    private actor Lookup {
        private var answers: [String: [Record]] = [:]
        private var next = Date.distantPast
        private var last: Task<Void, Never>?

        func search(_ phrase: String) async throws -> [Record] {
            let before = last
            let mine = Task { () -> Result<[Record], Error> in
                await before?.value
                do { return .success(try await ask(phrase)) } catch { return .failure(error) }
            }
            last = Task { _ = await mine.value }
            return try await mine.value.get()
        }

        private func ask(_ phrase: String) async throws -> [Record] {
            if let a = answers[phrase] { return a }
            var c = URLComponents(string: "https://lrclib.net/api/search")!
            c.queryItems = [URLQueryItem(name: "track_name", value: phrase)]
            var r = URLRequest(url: c.url!, timeoutInterval: 20)
            r.setValue("AudioManager", forHTTPHeaderField: "User-Agent")
            for attempt in 0..<4 {
                let pause = next.timeIntervalSinceNow
                if pause > 0 { try await Task.sleep(nanoseconds: UInt64(pause * 1e9)) }
                let (d, resp) = try await URLSession.shared.data(for: r)
                next = Date().addingTimeInterval(0.4)
                let h = resp as? HTTPURLResponse, code = h?.statusCode ?? 0
                if code == 200 {
                    let list = try JSONDecoder().decode([Record].self, from: d)
                    if answers.count > 500 { answers = [:] }
                    answers[phrase] = list
                    return list
                }
                guard code == 429 || code >= 500, attempt < 3 else { throw AppError("The lyrics service answered with error \(code). Try again later.") }
                let asked = h?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? Double(5 << attempt)
                guard asked <= 90 else { throw AppError("The lyrics service is busy. Try again later.") }
                next = Date().addingTimeInterval(max(1, asked))
            }
            return []
        }
    }
    private static let lookup = Lookup()

    /// "Song (Live) - Remastered 2011" → "Song"
    static func plain(_ t: String) -> String {
        let one = t.components(separatedBy: .controlCharacters).first { !$0.isEmpty } ?? t
        let s = one.replacingOccurrences(of: "\u{2010}", with: "-").replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+-\s+.*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? t : s
    }

    /// Up to 3 songs, best first. `known`: words heard in recordings the user has already named.
    static func find(_ lines: [String], known: [(title: String, heard: String)], cancelled: () -> Bool = { false }) async throws -> [Suggestion] {
        let split = lines.map(words).filter { !$0.isEmpty }, heard = split.flatMap { $0 }
        guard triples(heard).count >= 12 else { return [] }
        var found: [String: (title: String, best: Double, artists: [String: Int], source: String)] = [:]
        for k in known {
            let m = match(heard: heard, lyrics: words(k.heard))
            // Two imperfect hearings of a song agree less than one does with the real lyrics.
            if m > 0.12 { found[words(k.title).joined(separator: " ")] = (k.title, min(1, m * 1.5), [:], "yours") }
        }
        var failure: Error?
        for q in phrases(split) {
            if (found.values.map(\.best).max() ?? 0) >= 0.35 || cancelled() { break }   // a clear fit: no need to ask more
            let list: [Record]
            do { list = try await lookup.search(q) } catch { failure = error; break }
            for x in list {
                guard let t = x.trackName, let l = x.plainLyrics else { continue }
                let m = match(heard: heard, lyrics: words(l))
                guard m > 0.12 else { continue }
                let title = plain(t), key = words(title).joined(separator: " ")
                var f = found[key] ?? (title, 0, [:], "lyrics")
                f.best = max(f.best, m)
                if let a = x.artistName { f.artists[a, default: 0] += 1 }
                found[key] = f
            }
        }
        if cancelled() { throw CancellationError() }
        if found.isEmpty, let failure { throw failure }
        // Versions of one song fit about equally: the title used most often comes first.
        func rank(_ m: Double, _ artists: [String: Int]) -> Double { m + 0.02 * Double(min(8, artists.values.reduce(0, +))) }
        let top = found.values.sorted { rank($0.best, $0.artists) > rank($1.best, $1.artists) }
        var out: [Suggestion] = []
        for var f in top.filter({ $0.best >= top[0].best * 0.5 }).prefix(3) {
            // The first search may have met the song through one odd version: look it up by its own title for the artist.
            if f.source == "lyrics" {
                for x in (try? await lookup.search(f.title)) ?? [] {
                    guard let a = x.artistName, let l = x.plainLyrics, plain(x.trackName ?? "").lowercased() == f.title.lowercased(),
                          match(heard: heard, lyrics: words(l)) >= f.best * 0.6 else { continue }
                    f.artists[a, default: 0] += 1
                }
            }
            out.append(Suggestion(title: f.title, artist: f.artists.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? "", match: f.best, source: f.source))
        }
        return out
    }
}
