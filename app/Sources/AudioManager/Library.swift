import AudioToolbox
import AVFoundation
import Foundation

/// How the sound is stored.
struct Quality: Codable {
    var format = ""     // "MP3", "AAC", "FLAC"...; empty when unknown
    var kbps = 0        // of the sound alone, without tags and pictures; the average when it varies
    var hz = 0
    var bits = 0        // 0 where there is no such thing (MP3, AAC)
}

struct Track: Codable {
    var id: String          // hash of the path
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var year: String        // "1977", or empty
    var track: Int          // 0: unknown
    var disc: Int
    var duration: Double
    var folder: String      // name of the enclosing folder
    var folderId: String    // hash of its path
    var place: String       // its path from the library folder on, such as "Music/Band/Album"
    var file: String
    var quality = Quality()
}

/// The audio files in the folders the user picked. Only the tag editor changes files. Tags are cached by path, size and date.
final class Library: @unchecked Sendable {
    static let extensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "aifc", "flac", "caf", "qta"]

    private struct Cached: Codable { var stamp: String; var track: Track }
    private let lock = NSLock()
    private var tracks: [Track] = []
    private var paths: [String: String] = [:]
    private var cache: [String: Cached] = [:]
    private var moved: [String: String] = [:]      // files renamed here: what still knows them by the old id finds them
    let recordings = Recordings()
    private var scanning = false
    private var again = false
    private var rev = 0
    private var read = 0, toRead = 0           // files of the running scan
    private let cacheFile: URL? = Settings.shared.testing ? nil
        : FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("com.audiomanager.app/library.json")

    init() {
        if let f = cacheFile, let d = try? Data(contentsOf: f) { cache = (try? JSONDecoder().decode([String: Cached].self, from: d)) ?? [:] }
    }

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    var folders: [String] {
        get { Settings.shared.get("folders", [String]()) }
        set { Settings.shared.set("folders", newValue) }
    }
    /// Folders inside those that are left out. One that was added itself still counts.
    var skipped: [String] {
        get { Settings.shared.get("skippedFolders", [String]()) }
        set { Settings.shared.set("skippedFolders", newValue) }
    }
    var all: [Track] { locked { tracks } }
    var status: (rev: Int, scanning: Bool, read: Int, toRead: Int) { locked { (rev, scanning, read, toRead) } }
    /// Recordings added to the Split tab can be played too, without being in the library.
    func url(_ id: String) -> URL? { locked { paths[now(id)] }.map { URL(fileURLWithPath: $0) } ?? recordings.url(locked { now(id) }) }
    func track(_ id: String) -> Track? { locked { let id = now(id); return tracks.first { $0.id == id } } ?? recordings.track(locked { now(id) }) }
    /// Only what was added to the Split tab.
    func recording(_ id: String) -> URL? { recordings.url(locked { now(id) }) }
    private func now(_ id: String) -> String {
        var id = id, hops = 0
        while paths[id] == nil, let next = moved[id], hops < 20 { id = next; hops += 1 }
        return id
    }
    /// After renaming a file: the next scan would find it, but its new name counts from now on. Returns its new id.
    func renamed(_ old: URL, _ new: URL) -> String {
        let a = shortHash(old.path), b = shortHash(new.path)
        locked {
            moved[a] = b; moved[b] = nil
            guard paths.removeValue(forKey: a) != nil else { return }
            paths[b] = new.path; rev += 1
            if let i = tracks.firstIndex(where: { $0.id == a }) {
                if tracks[i].title == old.deletingPathExtension().lastPathComponent { tracks[i].title = new.deletingPathExtension().lastPathComponent }
                tracks[i].id = b; tracks[i].file = new.lastPathComponent
            }
        }
        recordings.renamed(old.path, new.path)
        return b
    }

    func add(_ path: String) {
        if !folders.contains(path) { folders.append(path) }
        rescan()
    }
    func add(_ new: [String], without skip: [String]) {
        folders += new.filter { !folders.contains($0) }
        skipped = skipped.filter { !new.contains($0) } + skip.filter { !skipped.contains($0) }
        rescan()
    }
    func remove(_ path: String) {
        folders.removeAll { $0 == path }
        skipped.removeAll { s in !folders.contains { s.hasPrefix($0 + "/") } }
        rescan()
    }

    /// A request made during a scan runs another one after it.
    func rescan() {
        let start: Bool = locked {
            if scanning { again = true; return false }
            scanning = true; return true
        }
        guard start else { return }
        Task.detached(priority: .utility) { [self] in
            repeat {
                locked { again = false }
                await scan()
            } while locked({ if again { return true }; scanning = false; read = 0; toRead = 0; return false })
        }
    }

    static func files(in folder: String, without skip: Set<String> = []) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let u as URL in e {
            if !skip.isEmpty, skip.contains(u.path) { e.skipDescendants() }
            else if extensions.contains(u.pathExtension.lowercased()) { out.append(u) }
        }
        return out
    }

    private func scan() async {
        var found: [Track] = [], where_: [String: String] = [:], shown = Date(), new = 0
        let skip = Set(skipped), lists = folders.map { ($0, Self.files(in: $0, without: skip)) }
        locked { read = 0; toRead = lists.reduce(0) { $0 + $1.1.count } }
        for (folder, urls) in lists {
            var ahead: [String: Track] = [:]
            for (n, url) in urls.enumerated() {
                if n % Self.atOnce == 0 { ahead = await fresh(urls[n..<min(n + Self.atOnce, urls.count)], where_) }
                locked { read += 1 }
                let id = shortHash(url.path)
                guard where_[id] == nil,
                      let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                      v.isRegularFile == true else { continue }
                let stamp = Self.stamp(v)
                var track: Track
                if let c = locked({ cache[url.path] }), c.stamp == stamp { track = c.track }
                else {
                    if let t = ahead[id] { track = t } else { track = await Self.read(url, id: id) }
                    new += 1
                    // An unreadable file may still be copying: try again at the next scan.
                    if track.duration > 0 { locked { cache[url.path] = Cached(stamp: stamp, track: track) } }
                }
                let dir = url.deletingLastPathComponent().path
                track.place = dir == folder || dir.hasPrefix(folder + "/") ? (folder as NSString).lastPathComponent + dir.dropFirst(folder.count) : track.folder
                found.append(track); where_[id] = url.path
                // Reading thousands of files takes minutes: show and keep what there is so far, with what was there before.
                if new > 0, Date().timeIntervalSince(shown) > 20 {
                    let (before, old) = locked { (tracks, paths) }
                    show(found + before.filter { where_[$0.id] == nil }, where_.merging(old) { a, _ in a })
                    shown = Date(); new = 0
                }
            }
        }
        show(found, where_)
    }

    /// Reads the new and changed ones of these files together: a drive answers several requests faster than one after the other.
    private static let atOnce = 16
    private func fresh(_ urls: ArraySlice<URL>, _ have: [String: String]) async -> [String: Track] {
        await withTaskGroup(of: Track?.self) { group in
            for url in urls {
                let id = shortHash(url.path)
                guard have[id] == nil else { continue }
                group.addTask { [self] in
                    guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]), v.isRegularFile == true,
                          locked({ cache[url.path] })?.stamp != Self.stamp(v) else { return nil }
                    return await Self.read(url, id: id)
                }
            }
            return await group.reduce(into: [:]) { if let t = $1 { $0[t.id] = t } }
        }
    }
    private static func stamp(_ v: URLResourceValues) -> String { "\(v.fileSize ?? 0)-\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)" }

    private func show(_ list: [Track], _ where_: [String: String]) {
        let sorted = list.sorted {
            let a = "\($0.folder)/\($0.file)", b = "\($1.folder)/\($1.file)"
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        let snapshot = locked { tracks = sorted; paths = where_; rev += 1; return cache }
        if let f = cacheFile, let d = try? JSONEncoder().encode(snapshot) {
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: f, options: .atomic)
        }
    }

    static func read(_ url: URL, id: String) async -> Track {
        var t = Track(id: id, title: url.deletingPathExtension().lastPathComponent, artist: "", album: "", albumArtist: "", year: "", track: 0, disc: 0, duration: 0,
                      folder: url.deletingLastPathComponent().lastPathComponent, folderId: shortHash(url.deletingLastPathComponent().path), place: "", file: url.lastPathComponent)
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration), d.seconds.isFinite { t.duration = d.seconds }
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            guard let key = item.commonKey, let s = try? await item.load(.stringValue), !s.isEmpty else { continue }
            switch key {
            case .commonKeyTitle: t.title = s
            case .commonKeyArtist: t.artist = s
            case .commonKeyAlbumName: t.album = s
            default: break
            }
        }
        // AVFoundation doesn't report FLAC's tags; AudioToolbox does.
        let (info, sound) = fileInfo(url)
        t.quality = await quality(url, sound, seconds: t.duration, asset)
        if t.title == url.deletingPathExtension().lastPathComponent, let s = info[kAFInfoDictionary_Title] { t.title = s }
        if t.artist.isEmpty, let s = info[kAFInfoDictionary_Artist] { t.artist = s }
        if t.album.isEmpty, let s = info[kAFInfoDictionary_Album] { t.album = s }
        // What puts the songs of an album together and in order. Files the tag editor can't read go without.
        if let f = try? TagFile.read(url) {
            func number(_ s: String?) -> Int { s?.split(separator: "/").first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0 }
            t.albumArtist = f.albumArtist ?? ""; t.track = number(f.track); t.disc = number(f.disc)
            t.year = f.year.flatMap { y in y.range(of: #"\d{4}"#, options: .regularExpression).map { String(y[$0]) } } ?? ""
        }
        return t
    }

    private static func fileInfo(_ url: URL) -> ([String: String], (format: AudioStreamBasicDescription, bytes: Int)?) {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return ([:], nil) }
        defer { AudioFileClose(file) }
        var f = AudioStreamBasicDescription(), n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size), bytes: UInt64 = 0, m = UInt32(8)
        let known = AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &n, &f) == noErr && AudioFileGetProperty(file, kAudioFilePropertyAudioDataByteCount, &m, &bytes) == noErr
        let sound = known ? (f, Int(bytes)) : nil
        var dict: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        guard AudioFileGetProperty(file, kAudioFilePropertyInfoDictionary, &size, &dict) == noErr,
              let d = dict?.takeRetainedValue() as? [String: Any] else { return ([:], sound) }
        return (d.compactMapValues { ($0 as? String).flatMap { $0.isEmpty ? nil : $0 } }, sound)
    }

    private static func quality(_ url: URL, _ sound: (format: AudioStreamBasicDescription, bytes: Int)?, seconds: Double, _ asset: AVURLAsset) async -> Quality {
        var q = Quality(), f = sound?.format, rate = sound.map { seconds > 0 ? Double($0.bytes) * 8 / seconds : 0 } ?? 0
        if f == nil || rate <= 0, let t = try? await asset.loadTracks(withMediaType: .audio).first {
            // Voice Memos' QTA files are only known to AVFoundation.
            f = (try? await t.load(.formatDescriptions))?.first?.audioStreamBasicDescription ?? f
            rate = Double((try? await t.load(.estimatedDataRate)) ?? 0)
        }
        guard let f else { return q }
        let code = f.mFormatID
        switch code {
        case kAudioFormatMPEGLayer3: q.format = "MP3"
        case kAudioFormatMPEG4AAC: q.format = "AAC"
        case kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: q.format = "HE-AAC"
        case kAudioFormatAppleLossless: q.format = "ALAC"
        case kAudioFormatFLAC: q.format = "FLAC"
        case kAudioFormatLinearPCM: q.format = ["aif": "AIFF", "aifc": "AIFF"][url.pathExtension.lowercased()] ?? url.pathExtension.uppercased()
        default: q.format = String([24, 16, 8, 0].map { Character(UnicodeScalar(UInt8(code >> $0 & 255))) }).trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
        }
        q.hz = Int(f.mSampleRate)
        // The lossless formats say their depth in the flags.
        q.bits = [kAudioFormatAppleLossless, kAudioFormatFLAC].contains(code) ? [1: 16, 2: 20, 3: 24, 4: 32][f.mFormatFlags] ?? 0 : code == kAudioFormatLinearPCM ? Int(f.mBitsPerChannel) : 0
        q.kbps = Int((rate / 1000).rounded())
        // An MP3 with a fixed rate: its name, not 319 or 321.
        if code == kAudioFormatMPEGLayer3, let r = [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320].first(where: { abs(rate / 1000 - $0) < $0 * 0.012 }) { q.kbps = Int(r) }
        return q
    }
}
