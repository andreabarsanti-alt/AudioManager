import Foundation

/// Sync: commit, fetch, rebase, push. By hand with the button, or by itself (`AutoSync`).
/// The network is used without holding the data: only commit and rebase, which take milliseconds, make others wait.
struct Synced {
    var changes = 0         // files changed by other Macs
    var reopen = false      // the recording open in the Split tab is one of them
    var waits = false       // others changed that recording: they come in when it is closed
    var message: String { changes == 0 ? "Synced" : "Synced: \(changes == 1 ? "1 change" : "\(changes) changes") from another Mac" }
}
struct Conflict: LocalizedError {
    var errorDescription: String? {
        "Sync stopped, nothing was changed locally. The same item was changed here and on another Mac. "
            + "Resolve it by hand in the data folder (git pull --rebase), then press Sync. Until then nothing is synced automatically."
    }
}

/// Runs git with a time limit, never asking for anything. Each command has its own process group, so that
/// stopping it also stops its helpers (ssh, git-remote-https).
enum GitRun {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var running: [pid_t: Bool] = [:]     // whether it uses the network
    private nonisolated(unsafe) static var closed = false
    private static func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }
    static var stopped: Bool { locked { closed } }

    static func run(_ args: [String], in root: URL, limit: Double, network: Bool = false, ssh: String? = nil) throws -> (status: Int32, output: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: Git.exe); p.arguments = args; p.currentDirectoryURL = root
        p.environment = ProcessInfo.processInfo.environment.merging([
            "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/false", "SSH_ASKPASS": "/usr/bin/false", "GIT_EDITOR": "true",
            "GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C"]) { $1 }
        if let ssh { p.environment!["GIT_SSH_COMMAND"] = ssh }
        p.standardInput = FileHandle.nullDevice; p.standardOutput = pipe; p.standardError = pipe
        try locked {
            if network, closed { throw AppError("The app is quitting.") }
            try p.run(); running[p.processIdentifier] = network
        }
        let pid = p.processIdentifier, late = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            if done.wait(timeout: .now() + limit) == .timedOut { late.signal(); end([pid]) }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); done.signal(); _ = locked { running.removeValue(forKey: pid) }
        if late.wait(timeout: .now()) == .success { throw AppError("No answer within \(Int(limit)) seconds.") }
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Asked first: git then removes its lock files.
    private static func end(_ pids: [pid_t]) {
        for p in pids { kill(-p, SIGTERM) }
        for _ in 0..<15 where pids.contains(where: { kill(-$0, 0) == 0 }) { usleep(20_000) }
        for p in pids where kill(-p, 0) == 0 { kill(-p, SIGKILL) }
    }
    /// For quitting: ends what uses the network, or everything, and allows no more of it.
    static func stop(all: Bool = false) {
        end(locked { closed = true; return running.filter { all || $0.value }.map(\.key) })
    }
}

extension Git {
    /// The data format this version knows. One that changes the format in a way older versions can't handle raises this,
    /// and writes `data-format.json` ({"version": N}) in the data folder. No file means 1.
    static let dataFormat = 1

    private func file(_ name: String) -> URL { root.appendingPathComponent(".git/" + name) }
    private func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: file(name).path) }
    var rebasing: Bool { has("rebase-merge") || has("rebase-apply") }

    /// A rebase of ours that was cut short is undone. One started by hand is the user's: nothing may touch it.
    func recover() throws {
        if rebasing {
            guard has("audiomanager-rebase") else { throw AppError("A rebase started by hand in the data folder is not finished: git rebase --continue, or --abort.") }
            _ = try run("rebase", "--abort")
        }
        try? FileManager.default.removeItem(at: file("audiomanager-rebase"))
    }

    fileprivate func online(_ limit: Double, _ args: String...) throws {
        let own = ProcessInfo.processInfo.environment["GIT_SSH_COMMAND"] ?? (try? run("config", "core.sshCommand"))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = try GitRun.run(options + args, in: root, limit: limit, network: true, ssh: (own ?? "ssh") + " -oBatchMode=yes")
        guard r.status == 0 else { throw AppError(r.output.split(separator: "\n").first.map(String.init) ?? "git \(args[0]) stopped.") }
    }

    /// The newest format in use, here or in the repository.
    fileprivate func format() -> Int {
        struct Format: Decodable { var version: Int }
        let texts = [try? run("show", "@{u}:data-format.json"), try? String(contentsOf: root.appendingPathComponent("data-format.json"), encoding: .utf8)]
        // One that can't be read is not from this version.
        return texts.compactMap { $0 }.map { (try? JSONDecoder().decode(Format.self, from: Data($0.utf8)))?.version ?? Int.max }.max() ?? 1
    }

    fileprivate func count(_ range: String) throws -> Int { Int(try run("rev-list", "--count", range).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
    fileprivate func files(_ range: String) throws -> [String] { try run("diff", "--name-only", range).split(separator: "\n").map(String.init) }

    /// Puts the commits made here after those of the other Macs. When that fails everything is as before.
    fileprivate func rebase() throws {
        if GitRun.stopped { throw AppError("The app is quitting.") }
        try Data().write(to: file("audiomanager-rebase"))
        defer { if !rebasing { try? FileManager.default.removeItem(at: file("audiomanager-rebase")) } }
        do { _ = try run("rebase", "-q", "@{u}") }
        catch {
            guard rebasing else { throw error }
            let conflict = !((try? run("ls-files", "--unmerged")) ?? "").isEmpty
            _ = try run("rebase", "--abort")
            throw conflict ? Conflict() : error
        }
    }

    /// After a conflict. Kept in the checkout: it holds for every account that uses it, and after a restart.
    struct Pause: Codable { var message: String; var seen: Bool }
    var pause: Pause? {
        get { (try? Data(contentsOf: file("audiomanager-paused.json"))).flatMap { try? JSONDecoder().decode(Pause.self, from: $0) } }
        nonmutating set {
            if let newValue { try? JSONEncoder().encode(newValue).write(to: file("audiomanager-paused.json"), options: .atomic) }
            else { try? FileManager.default.removeItem(at: file("audiomanager-paused.json")) }
        }
    }
}

extension DataFolder {
    var git: Git { Git(root: root) }
    /// Something is not committed or not pushed.
    var unsent: Bool { let s = git.status(); return s.changes + s.ahead > 0 }

    /// Commit, fetch, rebase, push. A conflict changes nothing here. Automatic ones leave the cuts of the recording open in
    /// the Split tab alone, as its next save would undo the other Mac's changes.
    func sync(send: Bool = true, automatic: Bool = false) throws -> Synced {
        let git = self.git, limit = automatic ? 30.0 : 120
        guard git.isRepo else { throw AppError("The data folder is not a git checkout of the data repository (branch \(Git.dataBranch)).") }
        // One at a time, in all accounts that use this checkout.
        let turn = DataLock.of(git.root, "audiomanager-sync"); turn.lock(); defer { turn.unlock() }
        do {
            try saveAll()
            do { try git.online(limit, "fetch", "-q") } catch { throw AppError("Not synced, the repository can't be reached: \(error.localizedDescription)") }
            guard git.format() <= Git.dataFormat else { throw AppError("Not synced: the data was made by a newer version. Update AudioManager on this Mac.") }
            var out = Synced()
            try changing {
                try saveAll()       // what was saved during the fetch
                guard try git.count("HEAD..@{u}") > 0 else { return }
                let open = try editing.map { e in try git.files("HEAD...@{u}").contains("cuts/" + e.file) } ?? false
                if automatic, open { out.waits = true; return }
                let before = try git.run("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
                try git.rebase()
                let all = try git.files("\(before)..HEAD")
                out.changes = all.count; out.reopen = editing.map { all.contains("cuts/" + $0.file) } ?? false
            }
            if send, !out.waits, try git.count("@{u}..HEAD") > 0 {
                do { try git.online(limit, "push", "-q") } catch { throw AppError("Saved here, but not sent: \(error.localizedDescription)") }
            }
            if !automatic { git.pause = nil }
            return out
        } catch let e as Conflict {
            git.pause = Git.Pause(message: e.localizedDescription, seen: !automatic)
            throw e
        }
    }
}

/// The syncs nobody asks for: on opening, on coming back, on leaving, after a long task and on quitting. They run in the
/// background, wait for running tasks, and only say in the status line what went wrong.
final class AutoSync: @unchecked Sendable {
    enum Mode: String, CaseIterable {
        case sends, receives, off
        var title: String { switch self { case .sends: "Sends Too"; case .receives: "Only Receives"; case .off: "Off" } }
    }
    /// Never with a test's folders or a snapshot, unless AM_AUTOSYNC says so (sends, receives or off).
    private static let asked = ProcessInfo.processInfo.environment["AM_AUTOSYNC"].map { Mode(rawValue: $0) ?? .off }
    static let trial = asked != nil || Settings.shared.testing || Settings.shared.arg("--data") != nil || Settings.shared.arg("--store") != nil
        || ProcessInfo.processInfo.environment["AM_SNAPSHOT"] != nil
    private nonisolated(unsafe) static var trialMode = asked ?? .off
    static var mode: Mode {
        get { trial ? trialMode : Mode(rawValue: Settings.shared.get("autoSync", "")) ?? .sends }
        set { if trial { trialMode = newValue } else { Settings.shared.set("autoSync", newValue.rawValue) } }
    }

    private let store: DataFolder, busy: () -> Bool
    private let queue = DispatchQueue(label: "sync", qos: .utility)
    // Only on the queue:
    private var last = Date.distantPast
    private var postponed: Bool?        // `onlyToSend` of what has to wait
    private var closing: String?        // the recording that has to be closed first
    private let lock = NSLock()
    private var said = ""
    /// For the status line: the last automatic sync's problem.
    var note: String { lock.lock(); defer { lock.unlock() }; return said }
    private func say(_ s: String) { lock.lock(); said = s; lock.unlock() }

    init(store: DataFolder, busy: @escaping () -> Bool) {
        self.store = store; self.busy = busy
        store.taskEnded = { [weak self] in self?.request(after: 3, onlyToSend: true) }
    }

    func opened() { request(after: 1) }
    /// At most once a minute.
    func cameBack() { queue.async { [self] in if last.timeIntervalSinceNow < -60 { attempt(false) } } }
    func left() { request(after: 0, onlyToSend: true) }
    /// Turning it on is like opening the app.
    func changed(_ m: Mode) { Self.mode = m; say(""); request(after: 0) }
    /// A sync by hand worked.
    func clear() { say("") }

    private func request(after: Double, onlyToSend: Bool = false) { queue.asyncAfter(deadline: .now() + after) { [self] in attempt(onlyToSend) } }

    private func attempt(_ onlyToSend: Bool) {
        guard Self.mode != .off, store.attached, store.git.pause == nil, !GitRun.stopped else { return }
        if onlyToSend, Self.mode != .sends || !store.unsent { return }
        if busy() { return postpone(onlyToSend) }
        if !onlyToSend { last = Date() }
        do {
            let r = try store.sync(send: Self.mode == .sends, automatic: true)
            say(r.waits ? "Cuts from another Mac come in when you close this recording." : "")
            if r.waits { closing = store.editing?.id; postpone(false) }
        } catch { say(error is Conflict ? "" : error.localizedDescription) }
    }

    private func postpone(_ onlyToSend: Bool) {
        let first = postponed == nil
        postponed = (postponed ?? true) && onlyToSend
        if first { wait() }
    }
    private func wait() {
        queue.asyncAfter(deadline: .now() + 3) { [self] in
            guard let p = postponed else { return }
            if busy() || (closing != nil && closing == store.editing?.id) { return wait() }
            postponed = nil; closing = nil; attempt(p)
        }
    }

    /// Commits, and sends what is left to send, for 5 seconds at most. `done` comes on the main thread, once: by its run loop,
    /// as the main queue stands still when the quitting began on it.
    func quit(_ done: @escaping () -> Void) {
        var over = false
        let finish = {
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { if !over { over = true; done() } }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            store.commit("Update AudioManager data")
            if Self.mode == .sends, store.git.pause == nil, store.git.status().ahead > 0 { _ = try? store.sync(automatic: true) }
            GitRun.stop()
            store.changing {}         // a rebase that just began gets to its end
            finish()
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 4) { GitRun.stop() }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 4.6) { GitRun.stop(all: true); finish() }
    }
}
