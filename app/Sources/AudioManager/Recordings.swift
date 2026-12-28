import Foundation

/// The recordings the user added to the Split tab. A list of its own: nothing gets on it by being in the library.
/// Taking one off leaves the file and its cuts alone.
final class Recordings: @unchecked Sendable {
    struct Entry: Encodable { var id: String; var path: String; var track: Track? }     // no track: the file isn't there now
    private let lock = NSLock()
    private var known: [String: (stamp: String, track: Track)] = [:]
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    private var paths: [String] {
        get { Settings.shared.get("recordings", [String]()) }
        set { Settings.shared.set("recordings", newValue) }
    }
    private func path(_ id: String) -> String? { locked { paths.first { shortHash($0) == id } } }
    func url(_ id: String) -> URL? { path(id).map { URL(fileURLWithPath: $0) } }
    func track(_ id: String) -> Track? { path(id) == nil ? nil : locked { known[id]?.track } }

    /// The last one added comes first. Blocking: reads the files that are new or changed.
    func list() -> [Entry] {
        locked { paths }.map { p in
            let id = shortHash(p), a = try? FileManager.default.attributesOfItem(atPath: p)
            guard let a else { return Entry(id: id, path: p) }
            let stamp = "\(a[.size] ?? 0) \((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
            if let k = locked({ known[id] }), k.stamp == stamp { return Entry(id: id, path: p, track: k.track) }
            final class Box: @unchecked Sendable { var track: Track? }
            let box = Box(), done = DispatchSemaphore(value: 0)
            Task.detached { box.track = await Library.read(URL(fileURLWithPath: p), id: id); done.signal() }
            done.wait()
            var t = box.track!; t.place = t.folder
            locked { known[id] = (stamp, t) }
            return Entry(id: id, path: p, track: t)
        }
    }

    /// Files, or folders with audio files in them.
    func add(_ new: [String]) throws {
        var files: [String] = []
        for p in new {
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p, isDirectory: &folder) else { throw AppError("There is no file at \(p).") }
            if folder.boolValue { files += Library.files(in: p).map(\.path).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
            else if Library.extensions.contains((p as NSString).pathExtension.lowercased()) { files.append(p) }
            else { throw AppError("\((p as NSString).lastPathComponent) is not an audio file the app can read.") }
        }
        guard !files.isEmpty else { throw AppError("There are no audio files in this folder.") }
        guard files.count <= 200 else { throw AppError("These are \(files.count) files. Add at most 200 at a time.") }
        locked { let old = paths; paths = files.filter { !old.contains($0) } + old }
    }
    func remove(_ id: String) { locked { paths = paths.filter { shortHash($0) != id }; known[id] = nil } }
    func renamed(_ old: String, _ new: String) { locked { if paths.contains(old) { paths = paths.map { $0 == old ? new : $0 } } } }
}
