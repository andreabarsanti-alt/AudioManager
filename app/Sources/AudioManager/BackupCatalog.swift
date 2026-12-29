import Foundation
import UniformTypeIdentifiers

/// Reads the lists of files that Backup Manager keeps of its drives, to find the folders with audio. Never writes there.
///   data/files/<volume id>.tsv, or data/files/<volume id>/*.tsv     path ⇥ size ⇥ date
///   data/volumes.json, data/folders.json (folders on a Mac), data/backups.json, data/scans/<volume id>.jsonl
enum BackupCatalog {
    /// A folder with audio in it or below it; the numbers include what is below.
    struct Node: Encodable { var path: String; var files = 0; var bytes = 0; var other = 0 }     // other: audio the app can't play
    struct Drive: Encodable {
        var id: String, name: String
        var root: String?           // where it is now; nil: not connected
        var place: String           // "", or the Mac this folder is on
        var copyOf: String?, scanned: String?
        var files: Int, bytes: Int
        var folders: [Node]         // only of what is connected
    }

    /// Backup Manager's data folder: `--backup <folder>`, its own preference, or where it is shared by all accounts.
    static var root: URL? {
        let places = Settings.shared.testing ? [Settings.shared.arg("--backup")]
            : [UserDefaults(suiteName: "com.backupmanager.app")?.string(forKey: "dataRoot"), "/Users/Shared/BackupManagerData"]
        return places.compactMap { $0 }.map { URL(fileURLWithPath: $0).appendingPathComponent("data") }
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("files").path) }
    }

    static func drives() throws -> [Drive] {
        guard let root else { throw AppError("Backup Manager has no data on this Mac.") }
        func object(_ name: String) -> [String: [String: Any]] {
            (try? Data(contentsOf: root.appendingPathComponent(name))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: [String: Any]] ?? [:]
        }
        let volumes = object("volumes.json"), onMacs = object("folders.json")
        // By id: a drive can have been renamed, or two can have the same name.
        var mounted: [String: String] = [:]
        for u in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey]) ?? [] {
            if let id = try? u.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString, mounted[id] == nil { mounted[id] = u.path }
        }
        var copyOf: [String: String] = [:]
        for b in object("backups.json").values {
            for c in b["copies"] as? [String] ?? [] { copyOf[c] = (b["primary"] as? String).flatMap { volumes[$0]?["name"] as? String } }
        }
        let thisMac = (try? String(contentsOfFile: "/Users/Shared/.machine-name", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = Array(volumes.keys) + Array(onMacs.keys)
        var out = [Drive?](repeating: nil, count: ids.count)
        out.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: ids.count) { i in
                let id = ids[i], mac = onMacs[id]
                var at = mounted[id], place = ""
                if let mac {
                    let name = mac["machine"] as? String ?? "", path = mac["path"] as? String ?? ""
                    at = name == thisMac && FileManager.default.fileExists(atPath: path) ? path : nil
                    place = name
                }
                let nodes = folders(lists(root, id))
                guard let all = nodes[""], all.files > 0 else { return }
                out[i] = Drive(id: id, name: at.flatMap { mac == nil && $0 != "/" ? ($0 as NSString).lastPathComponent : nil } ?? (mac ?? volumes[id])?["name"] as? String ?? id,
                               root: at, place: place, copyOf: copyOf[id], scanned: scanned(root, id), files: all.files, bytes: all.bytes,
                               folders: at == nil ? [] : nodes.values.sorted { $0.path < $1.path })
            }
        }
        return out.compactMap { $0 }.sorted { ($0.root == nil ? 1 : 0, $0.name) < ($1.root == nil ? 1 : 0, $1.name) }
    }

    private static func lists(_ root: URL, _ id: String) -> [URL] {
        let one = root.appendingPathComponent("files/\(id).tsv")
        if FileManager.default.fileExists(atPath: one.path) { return [one] }
        return ((try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("files/\(id)"), includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "tsv" }
    }

    /// When the drive was last read completely.
    private static func scanned(_ root: URL, _ id: String) -> String? {
        guard let s = try? String(contentsOf: root.appendingPathComponent("scans/\(id).jsonl"), encoding: .utf8) else { return nil }
        for l in s.split(separator: "\n").reversed() {
            if let r = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any], r["message"] == nil { return r["scanned_at"] as? String }
        }
        return nil
    }

    private static let others: Set<String> = ["dsf", "dff", "ogg", "oga", "opus", "wma", "ape", "wv", "m4p"]

    private static func folders(_ files: [URL]) -> [String: Node] {
        var nodes: [String: Node] = [:], packages: [String: Bool] = [:]
        // The scan of the library doesn't look into packages (a video project, say) or hidden folders either.
        func closed(_ name: Substring) -> Bool {
            if name.hasPrefix(".") { return true }
            guard let dot = name.lastIndex(of: ".") else { return false }
            let ext = name[name.index(after: dot)...].lowercased()
            if let known = packages[ext] { return known }
            let p = !ext.contains(" ") && UTType(filenameExtension: ext, conformingTo: .directory)?.conforms(to: .package) == true
            packages[ext] = p; return p
        }
        for f in files {
            guard let d = try? Data(contentsOf: f, options: .mappedIfSafe) else { continue }
            d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                var at = 0
                while at < raw.count {
                    let end = raw[at...].firstIndex(of: 10) ?? raw.count, line = raw[at..<end]
                    at = end + 1
                    // Most files aren't audio: look at the name's end before making a string of it.
                    guard let tab = line.firstIndex(of: 9), let dot = line[..<tab].suffix(6).lastIndex(of: 46) else { continue }
                    let ext = String(decoding: raw[(dot + 1)..<tab], as: UTF8.self).lowercased()
                    let plays = Library.extensions.contains(ext)
                    guard plays || others.contains(ext) else { continue }
                    let path = unescape(String(decoding: line[..<tab], as: UTF8.self))
                    let size = Int(String(decoding: line[(tab + 1)...].prefix { $0 != 9 }, as: UTF8.self)) ?? 0
                    let parts = path.split(separator: "/")
                    guard let name = parts.last, !name.hasPrefix("."), !parts.dropLast().contains(where: closed) else { continue }
                    for n in 0..<parts.count {
                        let p = parts[..<n].joined(separator: "/")
                        if plays { nodes[p, default: Node(path: p)].files += 1; nodes[p]!.bytes += size } else { nodes[p, default: Node(path: p)].other += 1 }
                    }
                }
            }
        }
        return nodes
    }

    private static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = "", it = s.makeIterator()
        while let c = it.next() {
            guard c == "\\" else { out.append(c); continue }
            switch it.next() { case "t": out += "\t"; case "n": out += "\n"; case "r": out += "\r"; case let x?: out.append(x); case nil: break }
        }
        return out
    }
}
