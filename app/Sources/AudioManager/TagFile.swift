import AVFoundation

/// The tags the editor shows. When writing, nil leaves a tag alone and "" removes it. `track` and `disc` are "7" or "7/11".
struct TagFields: Codable, Equatable {
    var title: String?, artist: String?, album: String?, albumArtist: String?, year: String?, track: String?, disc: String?, genre: String?, composer: String?, comment: String?

    func checked() throws -> TagFields {
        var f = self
        func clean(_ s: String?) -> String? { s.map { String($0.map { $0.isNewline || $0 == "\0" ? " " : $0 }).trimmingCharacters(in: .whitespaces) } }
        (f.title, f.artist, f.album) = (clean(title), clean(artist), clean(album))
        (f.albumArtist, f.year, f.track) = (clean(albumArtist), clean(year), clean(track))
        (f.disc, f.genre, f.composer) = (clean(disc), clean(genre), clean(composer))
        f.comment = comment?.replacingOccurrences(of: "\0", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        func fits(_ s: String?, _ p: String) -> Bool { s?.isEmpty != false || s!.range(of: "^(\(p))$", options: .regularExpression) != nil }
        guard fits(f.year, #"\d{4}(-\d\d(-\d\d)?)?"#) else { throw AppError("The year must look like 1977.") }
        guard fits(f.track, #"\d{1,3}(/\d{1,3})?"#) else { throw AppError("The track number must look like 7 or 7/11.") }
        guard fits(f.disc, #"\d{1,3}(/\d{1,3})?"#) else { throw AppError("The disc number must look like 1 or 1/2.") }
        guard [f.title, f.artist, f.album, f.albumArtist, f.genre, f.composer].allSatisfy({ ($0 ?? "").count <= 1000 }), (f.comment ?? "").count <= 20000 else { throw AppError("This text is too long.") }
        return f
    }
}

/// Changes the tags of an existing file. The sound is copied byte for byte and compared before the file is replaced;
/// all other tags (pictures too) stay. A file with an unexpected structure is refused, never repaired.
enum TagFile {
    static let formats: Set<String> = ["mp3", "m4a", "m4b", "wav", "aif", "aiff", "aifc", "flac"]
    fileprivate enum Piece { case old(Range<Int>), new(Data) }
    fileprivate typealias Edited = (pieces: [Piece], tags: TagFields, cover: Data?)
    /// The cover is the front cover, or else the first picture. Other pictures in the file are left alone.
    enum Cover { case set(Data), remove }
    struct Change { var tags = TagFields(); var cover: Cover? }

    static func read(_ url: URL) throws -> TagFields { try edit(open(url), url, nil).tags }
    static func look(_ url: URL) throws -> (tags: TagFields, cover: Data?) { let e = try edit(open(url), url, nil); return (e.tags, e.cover) }

    /// "image/jpeg" or "image/png", the kinds every player shows.
    static func kind(_ picture: Data) -> String? {
        picture.starts(with: [0xFF, 0xD8, 0xFF]) ? "image/jpeg" : picture.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : nil
    }

    static func write(_ changes: TagFields, cover: Cover? = nil, to file: URL) throws {
        if case .set(let p)? = cover { guard kind(p) != nil, p.count <= 10 << 20 else { throw AppError("The cover must be a JPEG or PNG picture of at most 10 MB.") } }
        let url = file.resolvingSymlinksInPath(), changes = Change(tags: try changes.checked(), cover: cover), fm = FileManager.default
        let d = try open(url), pieces = try edit(d, url, changes).pieces, sound = try audio(d, url)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tags.\(url.pathExtension)")
        guard fm.createFile(atPath: temp.path, contents: nil) else { throw AppError("This folder can't be written to.") }
        defer { try? fm.removeItem(at: temp) }
        let h = try FileHandle(forWritingTo: temp)
        do {
            defer { try? h.close() }
            for p in pieces {
                switch p {
                case .new(let x): try h.write(contentsOf: x)
                case .old(let r): for a in stride(from: r.lowerBound, to: r.upperBound, by: 1 << 22) { try autoreleasepool { try h.write(contentsOf: d[a..<min(r.upperBound, a + 1 << 22)]) } }
                }
            }
            try h.synchronize()
        }
        let after = try open(temp), copy = try audio(after, temp)
        guard copy.count == sound.count, zip(sound, copy).allSatisfy({ a, b in a.count == b.count && d[a] == after[b] }),
              try AVAudioFile(forReading: url).length == AVAudioFile(forReading: temp).length else { throw AppError("The sound would not have stayed the same, so nothing was changed.") }
        _ = try fm.replaceItemAt(url, withItemAt: temp)
    }

    private static func open(_ url: URL) throws -> Data {
        guard formats.contains(url.pathExtension.lowercased()) else { throw AppError("Tags can't be changed in \(url.pathExtension.uppercased()) files.") }
        let d = try Data(contentsOf: url, options: .alwaysMapped)
        guard d.count > 64 else { throw AppError("This is not an audio file.") }
        return d
    }
    private static func edit(_ d: Data, _ url: URL, _ c: Change?) throws -> Edited {
        switch url.pathExtension.lowercased() {
        case "mp3": return try mp3(d, c)
        case "flac": return try flac(d, c)
        case "m4a", "m4b": return try mp4(d, c)
        default: return try chunks(d, c)
        }
    }
    /// Where the sound is.
    private static func audio(_ d: Data, _ url: URL) throws -> [Range<Int>] {
        switch url.pathExtension.lowercased() {
        case "mp3": return [try ID3.length(d, 0)..<d.count - (hasV1(d) ? 128 : 0)]
        case "flac": return [try flacBlocks(d).end..<d.count]
        case "m4a", "m4b":
            let found = try boxes(d, 0..<d.count).filter { $0.type == "mdat" }.map(\.all)
            guard !found.isEmpty else { throw odd }
            return found
        default: return try riff(d).chunks.filter { ["fmt ", "data", "COMM", "SSND"].contains($0.id) }.map(\.body)
        }
    }
    fileprivate static let odd = AppError("This file has an unusual structure, so its tags can't be changed safely.")

    // MARK: MP3

    private static func hasV1(_ d: Data) -> Bool { d.count > 128 && d[(d.count - 128)..<(d.count - 125)] == Data("TAG".utf8) }

    private static func mp3(_ d: Data, _ change: Change?) throws -> Edited {
        let n = try ID3.length(d, 0)
        var tag = n > 0 ? try ID3(d[0..<n]) : ID3()
        let end = d.count - (hasV1(d) ? 128 : 0), was = tag.fields
        guard let change else { return ([], was, tag.cover) }
        let c = change.tags
        tag.set(change)
        var pieces: [Piece] = [.new(tag.data), .old(n..<end)]
        if hasV1(d) {
            // The short old-style tag at the end: kept in step.
            var v = [UInt8](d[end...])
            func put(_ s: String?, _ at: Int, _ size: Int) {
                guard let s else { return }
                let x = [UInt8]((s.data(using: .isoLatin1, allowLossyConversion: true) ?? Data()).prefix(size))
                v.replaceSubrange(at..<at + size, with: x + [UInt8](repeating: 0, count: size - x.count))
            }
            put(c.title, 3, 30); put(c.artist, 33, 30); put(c.album, 63, 30); put(c.year, 93, 4)
            if let t = c.track, v[125] == 0 { v[126] = UInt8(t.split(separator: "/").first.flatMap { Int($0) }.map { min(255, $0) } ?? 0) }
            if let g = c.genre { v[127] = UInt8(Genre.names.firstIndex { $0.caseInsensitiveCompare(g) == .orderedSame } ?? 255) }
            pieces.append(.new(Data(v)))
        }
        return (pieces, tag.fields, tag.cover)
    }

    // MARK: FLAC

    private static func flacBlocks(_ d: Data) throws -> (blocks: [(type: UInt8, body: Range<Int>)], end: Int) {
        guard d.prefix(4) == Data("fLaC".utf8) else { throw odd }
        var out: [(UInt8, Range<Int>)] = [], at = 4
        while true {
            guard at + 4 <= d.count else { throw odd }
            let n = Int(d[at + 1]) << 16 | Int(d[at + 2]) << 8 | Int(d[at + 3]), last = d[at] & 0x80 != 0
            guard at + 4 + n <= d.count else { throw odd }
            out.append((d[at] & 0x7F, at + 4..<at + 4 + n)); at += 4 + n
            if last { return (out, at) }
        }
    }

    private static func flac(_ d: Data, _ change: Change?) throws -> Edited {
        let (blocks, end) = try flacBlocks(d), c = change?.tags
        let pictures = blocks.indices.filter { blocks[$0].type == 6 }, front = pictures.filter { d.be32(blocks[$0].body.lowerBound) == 3 }
        let shown = front.first ?? pictures.first
        var vendor = Data("AudioManager".utf8), items: [Data] = []
        if let b = blocks.first(where: { $0.type == 4 })?.body {
            var at = b.lowerBound
            func part() throws -> Data {
                guard at + 4 <= b.upperBound else { throw odd }
                let n = d.le32(at); at += 4
                guard n <= b.upperBound - at else { throw odd }
                defer { at += n }
                return Data(d[at..<at + n])
            }
            vendor = try part()
            guard at + 4 <= b.upperBound else { throw odd }
            let n = d.le32(at); at += 4
            guard n <= b.count else { throw odd }
            for _ in 0..<n { items.append(try part()) }
        }
        func name(_ x: Data) -> String { String(decoding: x.prefix { $0 != 61 }, as: UTF8.self).uppercased() }
        func get(_ keys: String...) -> String? {
            for k in keys { let v = items.filter { name($0) == k }.map { String(decoding: $0.dropFirst(k.utf8.count + 1), as: UTF8.self) }; if !v.isEmpty { return v.joined(separator: "; ") } }
            return nil
        }
        func set(_ v: String?, _ keys: String...) {
            guard let v else { return }
            items.removeAll { keys.contains(name($0)) }
            if !v.isEmpty { items.append(Data("\(keys[0])=\(v)".utf8)) }
        }
        if let c {
            set(c.title, "TITLE"); set(c.artist, "ARTIST"); set(c.album, "ALBUM"); set(c.albumArtist, "ALBUMARTIST", "ALBUM ARTIST"); set(c.year, "DATE", "YEAR")
            if let t = c.track?.split(separator: "/").map(String.init) {
                set(t.first ?? "", "TRACKNUMBER"); set(t.count > 1 ? t[1] : "", "TRACKTOTAL", "TOTALTRACKS")
            }
            if let t = c.disc?.split(separator: "/").map(String.init) {
                set(t.first ?? "", "DISCNUMBER"); set(t.count > 1 ? t[1] : "", "DISCTOTAL", "TOTALDISCS")
            }
            set(c.genre, "GENRE"); set(c.composer, "COMPOSER"); set(c.comment, "COMMENT", "DESCRIPTION")
        }
        var track = get("TRACKNUMBER")
        if let t = track, !t.contains("/"), let n = get("TRACKTOTAL", "TOTALTRACKS") { track = "\(t)/\(n)" }
        var disc = get("DISCNUMBER")
        if let t = disc, !t.contains("/"), let n = get("DISCTOTAL", "TOTALDISCS") { disc = "\(t)/\(n)" }
        let tags = TagFields(title: get("TITLE"), artist: get("ARTIST"), album: get("ALBUM"), albumArtist: get("ALBUMARTIST", "ALBUM ARTIST"), year: get("DATE", "YEAR"), track: track, disc: disc,
                             genre: get("GENRE"), composer: get("COMPOSER"), comment: get("COMMENT", "DESCRIPTION"))
        guard let change else { return ([], tags, try shown.map { try flacPicture(d, blocks[$0].body) }) }
        let comment = items.reduce(le32(vendor.count) + vendor + le32(items.count)) { $0 + le32($1.count) + $1 }
        guard comment.count < 1 << 24, let first = blocks.first, first.type == 0 else { throw odd }
        var list: [(UInt8, Piece, Int)] = blocks.indices.filter { i in blocks[i].type != 4 && (change.cover == nil || i != shown && !front.contains(i)) }
            .map { (blocks[$0].type, .old(blocks[$0].body), blocks[$0].body.count) }
        list.insert((4, .new(comment), comment.count), at: 1)
        if case .set(let p)? = change.cover {
            let size = Artwork.size(p), mime = Data(kind(p)!.utf8)
            let x = be32(3) + be32(mime.count) + mime + be32(0) + be32(size.width) + be32(size.height) + be32(24) + be32(0) + be32(p.count) + p
            guard x.count < 1 << 24 else { throw AppError("This picture is too large for a FLAC file.") }
            list.insert((6, .new(x), x.count), at: 2)
        }
        var pieces: [Piece] = [.new(Data("fLaC".utf8))]
        for (i, b) in list.enumerated() { pieces += [.new(Data([b.0 | (i == list.count - 1 ? 0x80 : 0)]) + be32(b.2).dropFirst()), b.1] }
        return (pieces + [.old(end..<d.count)], tags, nil)
    }

    private static func flacPicture(_ d: Data, _ b: Range<Int>) throws -> Data {
        // Kind, type and description (each with its length), four numbers, then the picture and its length.
        var at = b.lowerBound + 4
        for skip in [0, 16] {
            guard at + 4 <= b.upperBound else { throw odd }
            at += 4 + d.be32(at) + skip
        }
        guard at + 4 <= b.upperBound, d.be32(at) <= b.upperBound - at - 4 else { throw odd }
        return Data(d[at + 4..<at + 4 + d.be32(at)])
    }

    // MARK: WAV and AIFF

    private static func riff(_ d: Data) throws -> (aiff: Bool, chunks: [(id: String, all: Range<Int>, body: Range<Int>)], end: Int) {
        let head = d.id(0), kind = d.id(8), aiff = head == "FORM"
        guard head == "RIFF" && kind == "WAVE" || aiff && ["AIFF", "AIFC"].contains(kind) else { throw odd }   // over 4 GB: another kind of file
        let end = 8 + (aiff ? d.be32(4) : d.le32(4))
        guard end <= d.count + 1 else { throw odd }
        var out: [(String, Range<Int>, Range<Int>)] = [], at = 12
        while at + 8 <= min(end, d.count) {
            let n = aiff ? d.be32(at + 4) : d.le32(at + 4)
            guard at + 8 + n <= d.count else { throw odd }
            let next = min(d.count, at + 8 + n + n & 1)
            out.append((d.id(at), at..<next, at + 8..<at + 8 + n)); at = next
        }
        guard out.contains(where: { $0.0 == (aiff ? "SSND" : "data") }) else { throw odd }
        return (aiff, out, at)
    }

    private static func chunks(_ d: Data, _ change: Change?) throws -> Edited {
        let (aiff, list, end) = try riff(d)
        func chunk(_ id: String, _ x: Data) -> Data { Data(id.utf8) + (aiff ? be32(x.count) : le32(x.count)) + x + Data(count: x.count & 1) }
        let old = list.first { ["ID3 ", "id3 "].contains($0.id) }
        var tag = try old.map { try ID3(d[$0.body]) } ?? ID3(), info: [(id: String, body: Data)] = []
        let infoChunk = aiff ? nil : list.first { $0.id == "LIST" && $0.body.count >= 4 && d.id($0.body.lowerBound) == "INFO" }
        if let b = infoChunk?.body {
            var at = b.lowerBound + 4
            while at + 8 <= b.upperBound {
                let n = d.le32(at + 4)
                guard at + 8 + n <= b.upperBound else { throw odd }
                info.append((d.id(at), Data(d[at + 8..<at + 8 + n]))); at += 8 + n + n & 1
            }
        }
        let names = ["INAM", "IART", "IPRD", "ICRD", "ITRK", "IGNR", "ICMT"]
        func get(_ id: String) -> String? { info.first { $0.id == id }.flatMap { x in let b = x.body.prefix { $0 != 0 }; return String(data: b, encoding: .utf8) ?? String(data: b, encoding: .isoLatin1) } }
        var known = tag.fields
        known.title = known.title ?? get("INAM"); known.artist = known.artist ?? get("IART"); known.album = known.album ?? get("IPRD")
        known.year = known.year ?? get("ICRD"); known.track = known.track ?? get("ITRK")
        known.genre = known.genre ?? get("IGNR"); known.comment = known.comment ?? get("ICMT")
        guard let change else { return ([], known, tag.cover) }
        let c = change.tags
        // A new ID3 chunk also takes what only the other list had.
        var all = c
        if old == nil {
            all.title = c.title ?? known.title; all.artist = c.artist ?? known.artist; all.album = c.album ?? known.album
            all.year = c.year ?? known.year; all.track = c.track ?? known.track
            all.genre = c.genre ?? known.genre; all.comment = c.comment ?? known.comment
        }
        tag.set(Change(tags: all, cover: change.cover))
        for (id, v) in zip(names, [c.title, c.artist, c.album, c.year, c.track.map { $0.split(separator: "/").first.map(String.init) ?? "" }, c.genre, c.comment]) {
            guard let v else { continue }
            let at = info.firstIndex { $0.id == id }
            info.removeAll { $0.id == id }
            if !v.isEmpty { info.insert((id, Data(v.utf8) + Data([0])), at: min(at ?? info.count, info.count)) }
        }
        let newInfo = info.isEmpty ? Data() : chunk("LIST", info.reduce(Data("INFO".utf8)) { $0 + chunk($1.id, $1.body) })
        let newTag = chunk(aiff ? "ID3 " : "id3 ", tag.data)
        var pieces: [Piece] = [], size = 4
        func add(_ p: Piece, _ n: Int) { pieces.append(p); size += n }
        for x in list {
            if x.all == old?.all { add(.new(newTag), newTag.count) }
            else if x.all == infoChunk?.all { add(.new(newInfo), newInfo.count) }
            else if aiff, let v = x.id == "NAME" ? c.title : x.id == "AUTH" ? c.artist : nil { let y = chunk(x.id, Data(v.utf8)); add(.new(y), y.count) }
            else {
                add(.old(x.all), x.all.count)
                if x.all.count & 1 == 1 { add(.new(Data([0])), 1) }
            }
        }
        if !aiff, infoChunk == nil { add(.new(newInfo), newInfo.count) }
        if old == nil { add(.new(newTag), newTag.count) }
        guard size < Int(UInt32.max) else { throw AppError("This file is too large for tags.") }
        return ([.new(Data((aiff ? "FORM" : "RIFF").utf8) + (aiff ? be32(size) : le32(size))), .old(8..<12)] + pieces + [.old(end..<d.count)], tag.fields, nil)
    }

    // MARK: M4A

    private struct Box { var type: String; var all: Range<Int>; var body: Range<Int> }
    private static func boxes(_ d: Data, _ r: Range<Int>) throws -> [Box] {
        var out: [Box] = [], at = r.lowerBound
        while at + 8 <= r.upperBound {
            var n = d.be32(at), head = 8
            if n == 1 { guard at + 16 <= r.upperBound, d.be32(at + 8) < 1 << 20 else { throw odd }; n = d.be32(at + 8) << 32 | d.be32(at + 12); head = 16 }
            guard n >= head, at + n <= r.upperBound else { throw odd }     // "up to the end of the file" (0) too: nothing could follow it
            out.append(Box(type: d.id(at + 4), all: at..<at + n, body: at + head..<at + n)); at += n
        }
        // User data may end with four zeros.
        guard d[at..<r.upperBound].allSatisfy({ $0 == 0 }) else { throw odd }
        return out
    }
    private static func box(_ type: String, _ x: Data) -> Data { be32(x.count + 8) + type.data(using: .isoLatin1)! + x }

    /// The sound never moves, so nothing that points to it has to change: a longer index goes to the end of the file.
    private static func mp4(_ d: Data, _ change: Change?) throws -> Edited {
        let top = try boxes(d, 0..<d.count), indexes = top.filter { $0.type == "moov" }
        guard indexes.count == 1, let moov = indexes.first, !top.contains(where: { $0.type == "moof" }) else { throw odd }
        let inMoov = try boxes(d, moov.body), udta = inMoov.first { $0.type == "udta" }
        let inUdta = try udta.map { try boxes(d, $0.body) } ?? [], meta = inUdta.first { $0.type == "meta" }
        var inMeta: [Box] = [], version = Data(count: 4)
        if let m = meta {
            // QuickTime's kind has no version number.
            let bare = m.body.count >= 8 && d.id(m.body.lowerBound + 4) == "hdlr"
            guard m.body.count >= 8 else { throw odd }
            version = bare ? Data() : Data(d[m.body.lowerBound..<m.body.lowerBound + 4])
            inMeta = try boxes(d, m.body.lowerBound + version.count..<m.body.upperBound)
            guard let h = inMeta.first(where: { $0.type == "hdlr" }), h.body.count >= 12, d.id(h.body.lowerBound + 8) == "mdir" else { throw odd }
        }
        let ilst = inMeta.first { $0.type == "ilst" }, items = try ilst.map { try boxes(d, $0.body) } ?? []
        func raw(_ type: String) throws -> Data? {
            guard let i = items.first(where: { $0.type == type }), let x = try boxes(d, i.body).first(where: { $0.type == "data" }), x.body.count >= 8 else { return nil }
            return Data(d[x.body.lowerBound + 8..<x.body.upperBound])
        }
        func text(_ type: String) throws -> String? { try raw(type).map { String(decoding: $0, as: UTF8.self) } }
        func pair(_ type: String) throws -> String? {
            guard let x = try raw(type), x.count >= 6 else { return nil }
            let n = Int(x[2]) << 8 | Int(x[3]), of = Int(x[4]) << 8 | Int(x[5])
            return n == 0 ? nil : of > 0 ? "\(n)/\(of)" : "\(n)"
        }
        let pictures = try items.first { $0.type == "covr" }.map { try boxes(d, $0.body).filter { $0.type == "data" && $0.body.count > 8 } } ?? []
        let was = TagFields(title: try text("©nam"), artist: try text("©ART"), album: try text("©alb"), albumArtist: try text("aART"), year: try text("©day"),
                            track: try pair("trkn"), disc: try pair("disk"),
                            genre: try text("©gen") ?? raw("gnre").flatMap { x in x.count >= 2 ? Genre.name(Int(x[0]) << 8 + Int(x[1]) - 1) : nil },
                            composer: try text("©wrt"), comment: try text("©cmt"))
        guard let change else { return ([], was, pictures.first.map { Data(d[$0.body.lowerBound + 8..<$0.body.upperBound]) }) }
        let c = change.tags
        func value(_ kind: Int, _ x: Data) -> Data { box("data", be32(kind) + be32(0) + x) }
        var changed: [String: Data] = [:]
        for (type, v) in [("©nam", c.title), ("©ART", c.artist), ("©alb", c.album), ("aART", c.albumArtist), ("©day", c.year), ("©gen", c.genre), ("©wrt", c.composer), ("©cmt", c.comment)] {
            if let v { changed[type] = v.isEmpty ? Data() : box(type, value(1, Data(v.utf8))) }
        }
        if c.genre != nil { changed["gnre"] = Data() }      // the old kind, a number
        for (type, v, end) in [("trkn", c.track, 2), ("disk", c.disc, 0)] {
            guard let p = v?.split(separator: "/").map({ Int($0) ?? 0 }) else { continue }
            changed[type] = p.isEmpty ? Data() : box(type, value(0, Data([0, 0]) + be32(p[0]).suffix(2) + be32(p.count > 1 ? p[1] : 0).suffix(2) + Data(count: end)))
        }
        if let cover = change.cover {
            var x = pictures.dropFirst().reduce(Data()) { $0 + d[$1.all] }
            if case .set(let p) = cover { x = value(kind(p) == "image/png" ? 14 : 13, p) + x }
            changed["covr"] = x.isEmpty ? Data() : box("covr", x)
        }
        var list = Data()
        for i in items { if let x = changed[i.type] { list += x; changed[i.type] = Data() } else { list += d[i.all] } }
        for k in changed.keys.sorted() { list += changed[k]! }
        func swap(_ old: Box?, _ all: [Box], _ new: Data) -> Data { all.reduce(Data()) { $0 + ($1.all == old?.all ? new : d[$1.all]) } + (old == nil ? new : Data()) }
        if meta == nil { version = Data(count: 4) }
        let handler = meta == nil ? box("hdlr", Data(count: 8) + Data("mdirappl".utf8) + Data(count: 9)) : Data()
        let newMeta = box("meta", version + handler + swap(ilst, inMeta, box("ilst", list)))
        let index = box("moov", swap(udta, inMoov, box("udta", swap(meta, inUdta, newMeta))))
        guard moov.all.count < Int(UInt32.max) else { throw odd }
        let before = Piece.old(0..<moov.all.lowerBound)
        if moov.all.upperBound == d.count { return ([before, .new(index)], was, nil) }
        return ([before, .new(box("free", Data(count: moov.all.count - 8))), .old(moov.all.upperBound..<d.count), .new(index)], was, nil)
    }
}

/// An ID3v2 tag, of any version, with the frames it doesn't understand kept as they are.
struct ID3 {
    private var version: UInt8 = 3, unsync = false
    private var frames: [(id: String, flags: [UInt8], body: [UInt8])] = []
    init() {}

    /// The length of the tag at `i`; 0 without one.
    static func length(_ d: Data, _ i: Int) throws -> Int {
        guard d.count > i + 10, d.id(i).hasPrefix("ID3"), d[i + 3] < 10 else { return 0 }
        let n = 10 + d[i + 6..<i + 10].reduce(0) { $0 << 7 | Int($1 & 127) } + (d[i + 3] == 4 && d[i + 5] & 0x10 != 0 ? 10 : 0)
        guard n <= d.count - i else { throw TagFile.odd }
        return n
    }

    init(_ slice: Data) throws {
        let d = Data(slice), n = try Self.length(d, 0)
        guard n > 0, (2...4).contains(d[3]) else { throw TagFile.odd }
        version = d[3]
        let flags = d[5]
        var b = [UInt8](d[10..<n - (version == 4 && flags & 0x10 != 0 ? 10 : 0)])
        if flags & 0x80 != 0 {
            if version == 4 { unsync = true }       // marked in every frame too, and they are kept as they are
            else {
                var out: [UInt8] = []; out.reserveCapacity(b.count)
                for (i, x) in b.enumerated() where !(x == 0 && i > 0 && b[i - 1] == 0xFF) { out.append(x) }
                b = out
            }
        }
        var at = 0
        func number(_ i: Int, _ count: Int, _ bits: Int) -> Int { b[i..<i + count].reduce(0) { $0 << bits | Int($1) } }
        if flags & 0x40 != 0 {
            guard version > 2, b.count > 10 else { throw TagFile.odd }
            at = version == 3 ? 4 + number(0, 4, 8) : number(0, 4, 7)
        }
        let ids = version == 2 ? 3 : 4, head = version == 2 ? 6 : 10
        func isID(_ i: Int) -> Bool { i + ids <= b.count && b[i..<i + ids].allSatisfy { 48...57 ~= $0 || 65...90 ~= $0 } }
        while at + head <= b.count, b[at] != 0 {
            guard isID(at) else { throw TagFile.odd }
            var size = version == 2 ? number(at + 3, 3, 8) : number(at + 4, 4, version == 4 ? 7 : 8)
            if version == 4 {
                // Some programs write plain numbers here: believe the one that leads to another frame.
                let plain = number(at + 4, 4, 8), fits = { (n: Int) in at + 10 + n == b.count || at + 10 + n < b.count && (b[at + 10 + n] == 0 || isID(at + 10 + n)) }
                if b[at + 4..<at + 8].contains(where: { $0 > 127 }) || !fits(size) && fits(plain) { size = plain }
            }
            guard at + head + size <= b.count else { throw TagFile.odd }
            frames.append((String(decoding: b[at..<at + ids], as: UTF8.self), version == 2 ? [] : Array(b[at + 8..<at + 10]), Array(b[at + head..<at + head + size])))
            at += head + size
        }
        guard at >= b.count || b[at...].allSatisfy({ $0 == 0 }) else { throw TagFile.odd }
    }

    private func names(_ v3: String) -> [String] {
        let old = ["TIT2": "TT2", "TPE1": "TP1", "TALB": "TAL", "TPE2": "TP2", "TRCK": "TRK", "TYER": "TYE", "TPOS": "TPA", "TCON": "TCO", "TCOM": "TCM"]
        if v3 == "TYER" { return version == 2 ? ["TYE"] : version == 4 ? ["TDRC", "TYER"] : ["TYER", "TDRC"] }
        return [version == 2 ? old[v3]! : v3]
    }
    private func text(_ name: String) -> String? {
        for id in names(name) {
            guard let f = frames.first(where: { $0.id == id }), let kind = f.body.first else { continue }
            let skip = version == 4 && f.flags[1] & 1 != 0 ? 5 : 1
            guard f.body.count >= skip else { continue }
            let b = Data(f.body[skip...]), encoding: String.Encoding = [0: .isoLatin1, 1: .utf16, 2: .utf16BigEndian][kind] ?? .utf8
            guard let s = String(data: b, encoding: encoding) else { continue }
            let all = s.split(separator: "\0").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")) }.filter { !$0.isEmpty }
            if !all.isEmpty { return all.joined(separator: "; ") }
        }
        return nil
    }
    var fields: TagFields {
        TagFields(title: text("TIT2"), artist: text("TPE1"), album: text("TALB"), albumArtist: text("TPE2"), year: text("TYER"), track: text("TRCK"), disc: text("TPOS"),
                  genre: text("TCON").map(Genre.plain), composer: text("TCOM"), comment: comment.map { frames[$0] }.flatMap(note)?.text)
    }

    // Comments and pictures have a description before their contents.
    /// The bytes of a frame, nil when compressed or encrypted.
    private func content(_ f: (id: String, flags: [UInt8], body: [UInt8])) -> [UInt8]? {
        if version == 3 { return f.flags[1] & 0xC0 == 0 ? f.body : nil }
        guard version == 4 else { return f.body }
        guard f.flags[1] & 0x0C == 0 else { return nil }
        let b = f.flags[1] & 1 != 0 ? Array(f.body.dropFirst(4)) : f.body
        return f.flags[1] & 2 == 0 ? b : b.indices.filter { !(b[$0] == 0 && $0 > 0 && b[$0 - 1] == 0xFF) }.map { b[$0] }
    }
    /// Text up to its end mark, and where the next thing starts.
    private func string(_ b: [UInt8], _ from: Int, _ kind: UInt8) -> (String, Int) {
        let wide = kind == 1 || kind == 2, step = wide ? 2 : 1; var i = from
        while i + step <= b.count, !(b[i] == 0 && (!wide || b[i + 1] == 0)) { i += step }
        let end = min(i, b.count), encoding: String.Encoding = [0: .isoLatin1, 1: .utf16, 2: .utf16BigEndian][kind] ?? .utf8
        return ((String(data: Data(b[min(from, end)..<end]), encoding: encoding) ?? "").replacingOccurrences(of: "\u{FEFF}", with: ""), min(b.count, end + step))
    }
    private func note(_ f: (id: String, flags: [UInt8], body: [UInt8])) -> (about: String, text: String)? {
        guard let b = content(f), let kind = b.first else { return nil }
        let (about, at) = string(b, f.id.hasPrefix("COM") ? 4 : 1, kind)
        return (about, string(b, at, kind).0)
    }
    /// The comment without a description (others belong to programs), or the way ffmpeg writes it.
    private var comment: Int? {
        frames.firstIndex { ["COMM", "COM"].contains($0.id) && note($0)?.about == "" } ?? frames.firstIndex { ["TXXX", "TXX"].contains($0.id) && note($0)?.about.lowercased() == "comment" }
    }
    private func picture(_ f: (id: String, flags: [UInt8], body: [UInt8])) -> (kind: UInt8, data: Data)? {
        guard ["APIC", "PIC"].contains(f.id), let b = content(f), b.count > 6 else { return nil }
        let at = version == 2 ? 4 : string(b, 1, 0).1
        guard at < b.count else { return nil }
        return (b[at], Data(b[string(b, at + 1, b[0]).1...]))
    }
    private var shown: Int? { frames.firstIndex { picture($0)?.kind == 3 } ?? frames.firstIndex { picture($0) != nil } }
    var cover: Data? { shown.flatMap { picture(frames[$0])?.data }.flatMap { $0.isEmpty ? nil : $0 } }

    mutating func set(_ change: TagFile.Change) {
        set(change.tags)
        func add(_ id: String, _ body: [UInt8], _ at: Int?) {
            // Where the whole tag is marked as "unsynchronised", so must this be.
            var b = body, flags: [UInt8] = version == 2 ? [] : [0, 0]
            if unsync { b = []; for (i, x) in body.enumerated() { b.append(x); if x == 0xFF, i + 1 == body.count || body[i + 1] == 0 || body[i + 1] >= 0xE0 { b.append(0) } }; flags = [0, 2] }
            frames.insert((id, flags, b), at: min(at ?? frames.count, frames.count))
        }
        if let v = change.tags.comment {
            let at = comment
            for i in frames.indices.reversed() where ["COMM", "COM", "TXXX", "TXX"].contains(frames[i].id) {
                if let n = note(frames[i]), n.about == "" && frames[i].id.hasPrefix("COM") || n.about.lowercased() == "comment" && frames[i].id.hasPrefix("TXX") { frames.remove(at: i) }
            }
            if !v.isEmpty {
                let x = version == 4 ? [3] + Array("eng".utf8) + [0] + Array(v.utf8)
                    : [1] + Array("eng".utf8) + [0xFF, 0xFE, 0, 0, 0xFF, 0xFE] + [UInt8](v.data(using: .utf16LittleEndian)!)
                add(version == 2 ? "COM" : "COMM", x, at)
            }
        }
        if let cover = change.cover {
            let at = shown, old = frames.indices.filter { $0 == at || picture(frames[$0])?.kind == 3 }
            for i in old.reversed() { frames.remove(at: i) }
            if case .set(let p) = cover, let kind = TagFile.kind(p) {
                let mime = version == 2 ? Array((kind == "image/png" ? "PNG" : "JPG").utf8) : Array(kind.utf8) + [0]
                add(version == 2 ? "PIC" : "APIC", [0] + mime + [3, 0] + [UInt8](p), at)
            }
        }
    }

    private mutating func set(_ c: TagFields) {
        for (name, v) in [("TIT2", c.title), ("TPE1", c.artist), ("TALB", c.album), ("TPE2", c.albumArtist), ("TYER", c.year), ("TRCK", c.track),
                          ("TPOS", c.disc), ("TCON", c.genre), ("TCOM", c.composer)] {
            guard var v else { continue }
            let ids = names(name), at = frames.firstIndex { ids.contains($0.id) }
            frames.removeAll { ids.contains($0.id) }
            if v.isEmpty { continue }
            if name == "TYER", version < 4 { v = String(v.prefix(4)) }
            let body = version == 4 ? [3] + Array(v.utf8) : [1, 0xFF, 0xFE] + [UInt8](v.data(using: .utf16LittleEndian)!)
            frames.insert((ids[0], version == 2 ? [] : [0, 0], body), at: min(at ?? frames.count, frames.count))
        }
    }

    var data: Data {
        func seven(_ n: Int) -> [UInt8] { [21, 14, 7, 0].map { UInt8(n >> $0 & 127) } }
        var out = Data()
        for f in frames {
            out += Data(f.id.utf8)
            out += version == 2 ? be32(f.body.count).dropFirst() : version == 4 ? Data(seven(f.body.count)) : be32(f.body.count)
            out += Data(f.flags) + Data(f.body)
        }
        return Data("ID3".utf8) + Data([version, 0, unsync ? 0x80 : 0]) + Data(seven(out.count)) + out
    }
}

/// The numbered genres of old tags.
enum Genre {
    static let names = """
        Blues|Classic Rock|Country|Dance|Disco|Funk|Grunge|Hip-Hop|Jazz|Metal|New Age|Oldies|Other|Pop|R&B|Rap|Reggae|Rock|Techno|Industrial|Alternative|Ska|\
        Death Metal|Pranks|Soundtrack|Euro-Techno|Ambient|Trip-Hop|Vocal|Jazz+Funk|Fusion|Trance|Classical|Instrumental|Acid|House|Game|Sound Clip|Gospel|Noise|\
        Alternative Rock|Bass|Soul|Punk|Space|Meditative|Instrumental Pop|Instrumental Rock|Ethnic|Gothic|Darkwave|Techno-Industrial|Electronic|Pop-Folk|Eurodance|\
        Dream|Southern Rock|Comedy|Cult|Gangsta|Top 40|Christian Rap|Pop/Funk|Jungle|Native American|Cabaret|New Wave|Psychedelic|Rave|Showtunes|Trailer|Lo-Fi|\
        Tribal|Acid Punk|Acid Jazz|Polka|Retro|Musical|Rock & Roll|Hard Rock
        """.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func name(_ n: Int) -> String? { names.indices.contains(n) ? names[n] : nil }
    /// "(17)", "(17)Rock" and "17" are all Rock.
    static func plain(_ s: String) -> String {
        s.components(separatedBy: "; ").map { x in
            if let n = Int(x) { return name(n) ?? x }
            guard x.hasPrefix("("), let end = x.firstIndex(of: ")"), let n = Int(x[x.index(after: x.startIndex)..<end]) else { return x }
            let rest = String(x[x.index(after: end)...])
            return rest.isEmpty ? name(n) ?? x : rest
        }.joined(separator: "; ")
    }
}

private extension Data {
    func be32(_ i: Int) -> Int { i + 4 <= count ? self[i..<i + 4].reduce(0) { $0 << 8 | Int($1) } : 0 }
    func le32(_ i: Int) -> Int { i + 4 <= count ? self[i..<i + 4].reversed().reduce(0) { $0 << 8 | Int($1) } : 0 }
    func id(_ i: Int) -> String { i + 4 <= count ? String(data: self[i..<i + 4], encoding: .isoLatin1)! : "" }
}
