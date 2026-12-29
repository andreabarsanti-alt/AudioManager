import CryptoKit
import Foundation

struct Known: Codable, Hashable { var title: String; var heard: String }

/// Where cuts and named songs are kept, as text: `cuts/<recording>.json` and `known-songs.jsonl`. Either a checkout of the
/// user's private data repository (then every change is committed, and Sync exchanges it) or this account's Application Support.
final class DataFolder: @unchecked Sendable {
    static let local = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AudioManager")
    private let lock = NSRecursiveLock()
    private var pending: DispatchWorkItem?
    private var change = ""         // what the pending commit is about
    /// The recording open in the Split tab, and the file with its cuts.
    private var opened: (id: String, file: String)?
    var editing: (id: String, file: String)? { locked { opened } }
    var taskEnded: (() -> Void)?
    private(set) var attached = false
    private(set) var root: URL

    init() {
        root = Settings.shared.arg("--store").map { URL(fileURLWithPath: $0) } 
            ?? (Settings.shared.testing ? FileManager.default.temporaryDirectory.appendingPathComponent("AudioManager-test-\(getpid())") : Self.local)
        let saved = Settings.shared.arg("--data") ?? Settings.shared.get("dataRoot", "")
        if !saved.isEmpty, FileManager.default.fileExists(atPath: saved) { root = URL(fileURLWithPath: saved); attached = true }
        // Left by a sync that was cut short. Before anything is saved here.
        if attached, git.rebasing { try? changing { try git.recover() } }
    }
    private func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    /// Starts using `folder`, bringing along what was kept until now. Nothing already there is replaced.
    func attach(_ folder: URL) throws {
        try locked {
            let old = root
            guard folder.standardizedFileURL != old.standardizedFileURL else { return }
            let songs = known(), fm = FileManager.default, cuts = old.appendingPathComponent("cuts")
            root = folder; attached = true
            Settings.shared.set("dataRoot", folder.path)
            try fm.createDirectory(at: root.appendingPathComponent("cuts"), withIntermediateDirectories: true)
            for f in (try? fm.contentsOfDirectory(at: cuts, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
                let to = root.appendingPathComponent("cuts/" + f.lastPathComponent)
                if !fm.fileExists(atPath: to.path) { try fm.copyItem(at: f, to: to) }
            }
            try add(songs)
        }
        commit("Data from this Mac")
    }

    // MARK: cuts

    /// A recording is known by its content (size, first and last 64 KB), so its cuts are found on any Mac, wherever it is.
    static func key(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        let size = try h.seekToEnd(), n = 64 << 10
        try h.seek(toOffset: 0)
        var sha = SHA256()
        sha.update(data: Data("\(size)|".utf8)); sha.update(data: try h.read(upToCount: n) ?? Data())
        try h.seek(toOffset: size > UInt64(n) ? size - UInt64(n) : 0)
        sha.update(data: try h.read(upToCount: n) ?? Data())
        return sha.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    private func file(_ url: URL) throws -> URL { root.appendingPathComponent("cuts/\(try Self.key(url)).json") }

    /// The Split tab shows this recording's cuts, until it is closed.
    func edit(_ id: String, _ url: URL) { locked { opened = (try? file(url)).map { (id, $0.lastPathComponent) } } }
    func closed(_ id: String) { locked { if opened?.id == id { opened = nil } } }

    func cuts(_ id: String, _ url: URL) -> Splitter.Saved? {
        locked {
            adopt(id, url)
            return (try? file(url)).flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Splitter.Saved.self, from: $0) }
        }
    }
    func save(_ s: Splitter.Saved, _ url: URL) throws {
        try locked {
            let f = try file(url), e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let d = try e.encode(s)
            // The same cuts, however they were written: closing a recording must not look like a change.
            if let old = try? Data(contentsOf: f), old == d || (try? e.encode(JSONDecoder().decode(Splitter.Saved.self, from: old))) == d { return }
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: f, options: .atomic)
        }
        commitSoon("Cuts of \(s.file)")
    }
    /// Changing a file's tags changes what it is known by: its cuts are filed under the new key too. The old ones stay, for a
    /// copy of the recording elsewhere.
    func keepingCuts(_ id: String, _ url: URL, change: () throws -> Void) throws {
        try locked {
            adopt(id, url)
            let before = try file(url), fm = FileManager.default
            try change()
            guard fm.fileExists(atPath: before.path) else { return }
            let after = try file(url)
            if opened?.file == before.lastPathComponent { opened?.file = after.lastPathComponent }
            if !fm.fileExists(atPath: after.path) { try fm.copyItem(at: before, to: after); commitSoon("Cuts of \(url.lastPathComponent)") }
        }
    }
    /// The first builds filed cuts by the recording's path.
    func adopt(_ id: String, _ url: URL) {
        let old = Self.local.appendingPathComponent("splits/\(id).json")
        guard !Settings.shared.testing, FileManager.default.fileExists(atPath: old.path) else { return }
        locked {
            guard let to = try? file(url), !FileManager.default.fileExists(atPath: to.path) else { return }
            try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? FileManager.default.copyItem(at: old, to: to)) != nil { try? FileManager.default.moveItem(at: old, to: old.appendingPathExtension("moved")) }
        }
    }

    // MARK: named songs, one per line (merged line by line between Macs)

    private var knownFile: URL { root.appendingPathComponent("known-songs.jsonl") }
    func known() -> [Known] {
        locked {
            var seen = Set<Known>()
            return ((try? String(contentsOf: knownFile, encoding: .utf8)) ?? "").split(separator: "\n")
                .compactMap { try? JSONDecoder().decode(Known.self, from: Data($0.utf8)) }.filter { seen.insert($0).inserted }
        }
    }
    func add(_ songs: [Known]) throws {
        try locked {
            // Naming the same words again replaces the earlier name.
            var list = known(); let before = list
            for s in songs { list.removeAll { $0.heard == s.heard }; list.append(s) }
            guard list != before else { return }
            let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let text = try list.map { String(decoding: try e.encode($0), as: UTF8.self) + "\n" }.joined()
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: knownFile, options: .atomic)
        }
        commitSoon("Named songs")
    }

    // MARK: git

    /// One commit for a burst of edits.
    private func commitSoon(_ message: String) {
        guard attached else { return }
        locked {
            pending?.cancel(); change = message
            let w = DispatchWorkItem { [weak self] in self?.commit(message) }
            pending = w
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5, execute: w)
        }
    }
    func commit(_ message: String) { if attached { locked { try? git.commit(message) } } }
    /// While git changes files here, nobody else reads or writes them.
    func changing<T>(_ f: () throws -> T) rethrows -> T { try locked { let l = DataLock.of(root); l.lock(); defer { l.unlock() }; return try f() } }
    /// Commits what is not committed yet, for a sync.
    func saveAll() throws {
        try changing { pending?.cancel(); try git.recover(); try git.commit(change.isEmpty ? "Update AudioManager data" : change); change = "" }
    }

    struct Status: Encodable { var folder: String; var attached: Bool; var git: Git.Status; var note: String?; var alert: String? }
    func status(fetch: Bool = false) -> Status {
        let paused = attached ? git.pause : nil
        return Status(folder: root.path, attached: attached, git: attached ? git.status(fetch: fetch) : Git.Status(repo: false),
                      note: paused.map { _ in "Sync stopped by a conflict. Resolve it by hand, then press Sync." }, alert: paused?.seen == false ? paused?.message : nil)
    }
}
