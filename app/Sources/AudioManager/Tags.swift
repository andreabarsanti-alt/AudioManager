import Foundation

struct Tags {
    var title: String, artist: String, album: String, track: Int, of: Int

    /// An ID3v2.3 tag (UTF-16 text).
    var id3: Data {
        var frames = Data()
        for (id, v) in [("TIT2", title), ("TPE1", artist), ("TALB", album), ("TRCK", "\(track)/\(of)")] where !v.isEmpty {
            let text = Data([1, 0xFF, 0xFE]) + v.data(using: .utf16LittleEndian)!
            frames += Data(id.utf8) + be32(text.count) + Data([0, 0]) + text
        }
        let n = frames.count
        return Data("ID3".utf8) + Data([3, 0, 0, UInt8(n >> 21 & 127), UInt8(n >> 14 & 127), UInt8(n >> 7 & 127), UInt8(n & 127)]) + frames
    }

    /// Adds the tags to a finished WAV (LIST INFO and id3 chunks) or AIFF (ID3 chunk).
    func append(to url: URL, aiff: Bool) throws {
        func chunk(_ id: String, _ d: Data) -> Data {
            Data(id.utf8) + (aiff ? be32(d.count) : le32(d.count)) + d + Data(count: d.count & 1)
        }
        var extra = chunk(aiff ? "ID3 " : "id3 ", id3)
        if !aiff {
            var info = Data("INFO".utf8)
            for (id, v) in [("INAM", title), ("IART", artist), ("IPRD", album), ("ITRK", "\(track)")] where !v.isEmpty { info += chunk(id, Data(v.utf8) + Data([0])) }
            extra = chunk("LIST", info) + extra
        }
        let h = try FileHandle(forUpdating: url)
        defer { try? h.close() }
        let head = try h.read(upToCount: 4) ?? Data()
        guard head == Data((aiff ? "FORM" : "RIFF").utf8) else { return }   // over 4 GB: left without tags
        let end = try h.seekToEnd()
        let pad = Int(end & 1), total = Int(end) + pad + extra.count - 8
        guard total < Int(UInt32.max) else { return }
        try h.write(contentsOf: Data(count: pad) + extra)
        try h.seek(toOffset: 4)
        try h.write(contentsOf: aiff ? be32(total) : le32(total))
    }

    /// Puts a Vorbis comment block right after a FLAC file's stream information, replacing any other.
    func addToFLAC(_ url: URL) throws {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        guard d.prefix(4) == Data("fLaC".utf8) else { return }
        var blocks: [(UInt8, Data)] = [], at = 4, last = false
        while !last {
            guard at + 4 <= d.count else { throw AppError("Unexpected FLAC file") }
            let type = d[at] & 0x7F, n = Int(d[at + 1]) << 16 | Int(d[at + 2]) << 8 | Int(d[at + 3])
            guard at + 4 + n <= d.count else { throw AppError("Unexpected FLAC file") }
            last = d[at] & 0x80 != 0
            if type != 4 { blocks.append((type, d.subdata(in: at + 4..<at + 4 + n))) }
            at += 4 + n
        }
        let items = [("TITLE", title), ("ARTIST", artist), ("ALBUM", album), ("TRACKNUMBER", "\(track)")].filter { !$0.1.isEmpty }
            .map { Data("\($0.0)=\($0.1)".utf8) }
        let vendor = Data("AudioManager".utf8)
        blocks.insert((4, items.reduce(le32(vendor.count) + vendor + le32(items.count)) { $0 + le32($1.count) + $1 }), at: min(1, blocks.count))
        var out = Data("fLaC".utf8)
        for (i, b) in blocks.enumerated() {
            out += Data([b.0 | (i == blocks.count - 1 ? 0x80 : 0)]) + be32(b.1.count).dropFirst() + b.1
        }
        out += d[at...]
        try out.write(to: url, options: .atomic)
    }
}

private func be32(_ n: Int) -> Data { Data([24, 16, 8, 0].map { UInt8(n >> $0 & 255) }) }
private func le32(_ n: Int) -> Data { Data([0, 8, 16, 24].map { UInt8(n >> $0 & 255) }) }
