import AppKit
import CoreImage

/// Requests from the Mac window and from phones. Two keys: the window's (new at every launch, may do everything)
/// and the phone's (kept until reset: playback, and seeing the library with its covers).
final class API: @unchecked Sendable {
    let library: Library
    let player: Player
    let splitter = Splitter()
    let tagEditor: TagEditor
    let autoSync: AutoSync
    let webDir: URL
    let windowKey = Settings.shared.arg("--window-key") ?? randomToken()
    var port: UInt16 = 0
    var update: UpdateInfo?         // set by the check at launch
    var installUpdate: ((UpdateInfo) -> Void)?
    var setUpData: (() -> Void)?
    var chooseFolder: (() -> String?)?
    var chooseRecordings: (() -> [String])?
    var choosePicture: (() -> String?)?

    init(library: Library, player: Player, webDir: URL) {
        self.library = library; self.player = player; self.webDir = webDir
        let tagEditor = TagEditor(library: library, splitter: splitter)
        self.tagEditor = tagEditor
        autoSync = AutoSync(store: splitter.store) { [splitter] in splitter.active || tagEditor.active }
        if phoneKey.isEmpty { phoneKey = Settings.shared.arg("--phone-key") ?? randomToken() }
    }

    private var phoneKey: String {
        get { Settings.shared.get("phoneKey", "") }
        set { Settings.shared.set("phoneKey", newValue) }
    }

    private static let pages = ["/": ("index.html", "text/html; charset=utf-8"), "/remote": ("remote.html", "text/html; charset=utf-8"),
                                "/app.js": ("app.js", "text/javascript; charset=utf-8"), "/split.js": ("split.js", "text/javascript; charset=utf-8"),
                                "/library.js": ("library.js", "text/javascript; charset=utf-8"),
                                "/backup.js": ("backup.js", "text/javascript; charset=utf-8"),
                                "/tabs.js": ("tabs.js", "text/javascript; charset=utf-8"),
                                "/tags.js": ("tags.js", "text/javascript; charset=utf-8"),
                                "/assistant.js": ("assistant.js", "text/javascript; charset=utf-8"),
                                "/assistant-tools.js": ("assistant-tools.js", "text/javascript; charset=utf-8"),
                                "/style.css": ("style.css", "text/css; charset=utf-8")]

    func handle(_ r: Request) -> Response {
        if r.method == "GET", let (file, type) = Self.pages[r.path] {
            guard let d = try? Data(contentsOf: webDir.appendingPathComponent(file)) else { return .error(404, "Not found") }
            return Response(type: type, body: d)
        }
        guard r.path.hasPrefix("/api/") else { return .error(404, "Not found") }
        let key = r.headers["x-key"] ?? ""
        let isWindow = key == windowKey
        guard isWindow || (!key.isEmpty && key == phoneKey) else { return .error(401, "Not paired: scan the code on the Mac again.") }
        let body = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] ?? [:]
        do {
            switch (r.method, r.path) {
            case ("GET", "/api/state"): return try json(main { player.state })
            case ("GET", "/api/queue"): return try json(main { player.queueEntries })
            case ("GET", "/api/library"): return try json(library.all)
            // Only a small picture of a song in the library: the phone shows covers too.
            case ("GET", let p) where p.hasPrefix("/api/art/"):
                guard let d = library.url(String(p.dropFirst(9))).flatMap(Artwork.small) else { return .error(404, "No cover") }
                return Response(type: "image/jpeg", body: d)
            case ("POST", "/api/player"):
                return try json(main { () throws -> Player.State in try command(body); return player.state })
            default: break
            }
            guard isWindow else { return .error(403, "Only on the Mac") }
            switch (r.method, r.path) {
            case ("GET", let p) where p.hasPrefix("/api/tags/cover/"):
                guard let d = tagEditor.cover(String(p.dropFirst(16))).flatMap(Artwork.shrink) else { return .error(404, "No cover") }
                return Response(type: "image/jpeg", body: d)
            case ("GET", "/api/folders"): return try json(folders())
            case ("POST", "/api/folders/add"):
                if let p = dialog({ self.chooseFolder?() }) { library.add(p) }
                return try json(folders())
            case ("POST", "/api/folders/remove"):
                if let p = body["path"] as? String { library.remove(p) }
                return try json(folders())
            case ("GET", "/api/backup"): return try json(BackupCatalog.drives())
            case ("GET", "/api/backup/found"): return try json(["found": BackupCatalog.root != nil])
            case ("POST", "/api/backup/add"): return try json(try addBackup(body))
            case ("POST", "/api/rescan"): library.rescan(); return try json(["ok": true])
            case ("POST", "/api/reveal"):
                if let u = (body["id"] as? String).flatMap(library.url) { main { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
                return try json(["ok": true])
            case ("GET", "/api/data"):
                var s = splitter.store.status(); s.note = s.note ?? autoSync.note
                return try json(s)
            case ("POST", "/api/data/seen"): splitter.store.git.pause?.seen = true; return try json(["ok": true])
            // What macOS tells the app; only for tests.
            case ("POST", "/api/data/event") where AutoSync.trial:
                switch body["event"] as? String { case "back": autoSync.cameBack(); case "left": autoSync.left(); case "quit": DispatchQueue.main.async { NSApp.terminate(nil) }; default: break }
                return try json(["ok": true])
            case ("POST", "/api/sync"):
                // The first time: pick or clone the data folder.
                if !splitter.store.attached { dialog { self.setUpData?() } }
                guard splitter.store.attached else { return try json(Answer(message: "")) }
                for id in library.all.map(\.id) + library.recordings.list().map(\.id) { if let u = library.url(id) { splitter.store.adopt(id, u) } }
                let r = try splitter.store.sync()
                autoSync.clear()
                return try json(Answer(message: r.message, reopen: r.reopen))
            case ("GET", "/api/update"): return try json(update)
            case ("POST", "/api/update/install"):
                if let u = update, u.newer { main { installUpdate?(u) } }
                return try json(["ok": true])
            case ("GET", "/api/remote"): return try json(remote())
            case ("POST", "/api/remote/reset"): phoneKey = randomToken(); return try json(remote())
            case (_, let p) where p.hasPrefix("/api/assistant/"): return Response(body: Data(try Assistant.request(r.method, String(p.dropFirst(15)), body).utf8))
            case ("POST", let p) where p.hasPrefix("/api/split/"): return try split(String(p.dropFirst(11)), body, r.body)
            case ("POST", let p) where p.hasPrefix("/api/tags/"): return try tags(String(p.dropFirst(10)), body, r.body)
            default: return .error(404, "Not found")
            }
        } catch { return .error(400, error.localizedDescription) }
    }

    private struct Answer: Encodable { var message: String; var reopen = false }
    private func json<T: Encodable>(_ v: T) throws -> Response { Response(body: try JSONEncoder().encode(v)) }
    private func main<T>(_ f: () throws -> T) rethrows -> T { try DispatchQueue.main.sync(execute: f) }

    /// For panels: run by the main run loop, not the main queue, which has to go on serving the pages meanwhile.
    private func dialog<T>(_ f: @escaping () -> T) -> T {
        let done = DispatchSemaphore(value: 0); var out: T?
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) { out = f(); done.signal() }
        CFRunLoopWakeUp(CFRunLoopGetMain())
        done.wait()
        return out!
    }

    private func command(_ b: [String: Any]) throws {
        let number = (b["value"] as? NSNumber)?.doubleValue, ids = b["ids"] as? [String] ?? [], key = (b["key"] as? NSNumber)?.intValue
        func need<T>(_ v: T?) throws -> T { if let v { return v }; throw AppError("Missing value") }
        switch b["action"] as? String {
        case "play": player.play()
        case "pause": player.pause()
        case "toggle": player.toggle()
        case "next": player.next()
        case "previous": player.previous()
        case "seek": player.seek(try need(number))
        case "volume": player.setVolume(try need(number))
        case "shuffle": player.setShuffle(try need(b["value"] as? Bool))
        case "repeat": player.setRepeat(try need(b["value"] as? String))
        case "playList": player.playList(ids, startAt: b["id"] as? String)
        case "enqueue": player.enqueue(ids, next: b["next"] as? Bool ?? false)
        case "jump": player.jump(try need(key))
        case "remove": player.remove(try need(key))
        case "move": player.move(try need(key), before: (b["before"] as? NSNumber)?.intValue)
        case "clear": player.clear()
        default: throw AppError("Unknown action")
        }
    }

    private func tags(_ what: String, _ b: [String: Any], _ raw: Data) throws -> Response {
        switch what {
        case "open": return try json(tagEditor.open(b["ids"] as? [String] ?? []))
        case "close": tagEditor.close(); return try json(["ok": true])
        case "rename": return try json(tagEditor.rename(raw))
        case "cover/choose":
            // A path only comes from tests; people get a panel.
            guard let p = b["path"] as? String ?? dialog({ self.choosePicture?() }) else { return try json(["cover": ""]) }
            return try json(["cover": tagEditor.addCover(URL(fileURLWithPath: p))])
        case "status": return try json(tagEditor.status)
        case "search": return try json(tagEditor.search(artist: b["artist"] as? String ?? "", record: b["record"] as? String ?? ""))
        case "edition": return try json(tagEditor.edition(raw))
        case "recognise": return try json(tagEditor.recognise(b["ids"] as? [String] ?? []))
        case "cover/find": return try json(tagEditor.findCovers(raw))
        case "keys":
            // The keys themselves never go back to the page.
            for (k, name) in [("app", "acoustidApp"), ("user", "acoustidUser")] { if let v = b[k] as? String { Settings.shared.set(name, v.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }) } }
            return try json(["app": !AcoustID.appKey.isEmpty, "user": !AcoustID.userKey.isEmpty, "builtIn": !AcoustID.builtIn.isEmpty])
        case "stop": tagEditor.stop(); return try json(["ok": true])
        case "save": return try json(tagEditor.save(raw))
        default: return .error(404, "Not found")
        }
    }

    private func split(_ what: String, _ b: [String: Any], _ raw: Data) throws -> Response {
        switch what {
        case "list": return try json(library.recordings.list())
        case "add":
            let paths = b["paths"] as? [String] ?? dialog({ self.chooseRecordings?() ?? [] })
            if !paths.isEmpty { try library.recordings.add(paths) }
            return try json(library.recordings.list())
        case "remove":
            if let id = b["id"] as? String { splitter.stop(id); library.recordings.remove(id) }
            return try json(library.recordings.list())
        case "close": if let id = b["id"] as? String { splitter.store.closed(id) }; return try json(["ok": true])
        default: break
        }
        guard let id = b["id"] as? String, let url = library.recording(id) else { throw AppError("This recording is not in the list. Add it again.") }
        switch what {
        case "open": return try json(splitter.open(id, url))
        case "status": return try json(splitter.status(id))
        case "data": return try json(splitter.data(id, url))
        case "detect":
            return try json(splitter.detect(id, sensitivity: (b["sensitivity"] as? NSNumber)?.doubleValue ?? 0.5, minSong: (b["minSong"] as? NSNumber)?.doubleValue ?? 60))
        case "save": return try json(splitter.save(id, url, raw))
        case "export":
            let saved = try splitter.save(id, url, raw)
            return try json(splitter.export(id, url, saved, m4a: b["format"] as? String == "m4a") { [library] in library.rescan() })
        case "titles": return try json(splitter.titles(id, url, raw))
        case "record": return try json(splitter.record(id, b))
        case "stop": splitter.stop(id); return try json(["ok": true])
        case "show":
            if let f = splitter.status(id).folder { main { _ = NSWorkspace.shared.open(URL(fileURLWithPath: f)) } }
            return try json(["ok": true])
        default: return .error(404, "Not found")
        }
    }

    private struct Folder: Encodable { var path: String; var available: Bool; var skipped: [String] }
    private func folders() -> [Folder] {
        library.folders.map { Folder(path: $0, available: FileManager.default.fileExists(atPath: $0), skipped: inside($0, library.skipped)) }
    }
    private func inside(_ folder: String, _ paths: [String]) -> [String] { paths.filter { $0.hasPrefix(folder + "/") } }

    /// Folders found by Backup Manager. Its list can be old, so what is gone from the drive is an error.
    private func addBackup(_ b: [String: Any]) throws -> [Folder] {
        let add = b["add"] as? [String] ?? [], skip = b["skip"] as? [String] ?? []
        guard !add.isEmpty else { throw AppError("Tick a folder first.") }
        for p in add {
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p, isDirectory: &folder), folder.boolValue else {
                throw AppError("\(p) isn't there any more. Scan the drive again in Backup Manager.")
            }
        }
        library.add(add, without: skip)
        return folders()
    }

    private struct Remote: Encodable { var url: String?; var qr: String? }
    private func remote() -> Remote {
        guard let ip = Self.localAddress() else { return Remote() }
        // The key is in the fragment, which browsers never send or log.
        let url = "http://\(ip):\(port)/remote#\(phoneKey)"
        return Remote(url: url, qr: Self.qr(url).map { "data:image/png;base64," + $0.base64EncodedString() })
    }

    private static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: [(String, String)] = []
        for p in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let i = p?.pointee, let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: i.ifa_name)
            guard name.hasPrefix("en"), i.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if !ip.hasPrefix("169.254.") { found.append((name, ip)) }
        }
        return found.min { $0.0.localizedStandardCompare($1.0) == .orderedAscending }?.1
    }

    private static func qr(_ s: String) -> Data? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(s.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(img, from: img.extent) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}
