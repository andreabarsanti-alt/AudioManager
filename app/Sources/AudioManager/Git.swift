import Foundation

/// The data folder is a clone of one branch of your own private data repository (a setting: `DataRepo`;
/// the code is in the public AudioManager repository). Every change is committed at once (no network);
/// `Sync.swift` exchanges the commits with the other Macs.
struct Git {
    let root: URL
    static let exe = "/usr/bin/git"
    static var dataBranch: String { DataRepo.branch }

    /// Housekeeping stays in the command itself: nothing of it goes on after the app has quit.
    var options: [String] { ["-c", "safe.directory=\(root.path)", "-c", "gc.autoDetach=false", "-c", "maintenance.autoDetach=false"] }
    func run(_ args: String...) throws -> String { try run(args) }
    func run(_ args: [String]) throws -> String {
        let r = try GitRun.run(options + args, in: root, limit: 60)
        guard r.status == 0 else { throw AppError(r.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return r.output
    }

    var isRepo: Bool {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path),
              let top = try? run("rev-parse", "--show-toplevel") else { return false }
        return URL(fileURLWithPath: top.trimmingCharacters(in: .whitespacesAndNewlines)).standardizedFileURL.path
            == root.resolvingSymlinksInPath().standardizedFileURL.path
    }

    struct Status: Encodable {
        var repo: Bool
        var branch: String?
        var changes = 0
        var ahead = 0
        var behind = 0
        var lastCommit: String?
    }

    /// No network unless `fetch`.
    func status(fetch: Bool = false) -> Status {
        guard isRepo else { return Status(repo: false) }
        if fetch { _ = try? GitRun.run(options + ["fetch", "-q"], in: root, limit: 30, network: true, ssh: "ssh -oBatchMode=yes") }
        let lines = ((try? run("status", "--porcelain", "--branch")) ?? "").split(separator: "\n")
        var s = Status(repo: true, changes: max(0, lines.count - 1))
        if let head = lines.first, head.hasPrefix("## ") {
            let h = head.dropFirst(3)
            s.branch = h.components(separatedBy: "...").first?.components(separatedBy: " ").first
            if let m = h.range(of: "ahead [0-9]+", options: .regularExpression) { s.ahead = Int(h[m].dropFirst(6)) ?? 0 }
            if let m = h.range(of: "behind [0-9]+", options: .regularExpression) { s.behind = Int(h[m].dropFirst(7)) ?? 0 }
        }
        s.lastCommit = try? run("log", "-1", "--format=%cI").trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }

    /// Commit whatever changed. No-op when nothing changed or this is not a repo. Local only.
    func commit(_ message: String) throws {
        guard isRepo else { return }
        let l = DataLock.of(root); l.lock(); defer { l.unlock() }
        guard !rebasing else { throw AppError("A rebase in the data folder is not finished.") }
        _ = try run("add", "-A")
        if try !run("status", "--porcelain").isEmpty { _ = try run("commit", "-q", "-m", message) }
    }

    /// Clone only the data branch.
    static func clone(_ url: String, into dest: URL) throws {
        let r = try runCommand(exe, ["clone", "-q", "--branch", dataBranch, "--single-branch", url, dest.path])
        guard r.status == 0 else { throw AppError(r.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}

/// Where the data is synced: a private repository of your own and its branch for this app. Kept in this
/// account's preferences (no default URL: the code is public, the data repository is each user's own),
/// prefilled when cloning; changed with AudioManager → Data Repository….
enum DataRepo {
    static let defaultBranch = "audiomanager"
    static var url: String {
        get { UserDefaults.standard.string(forKey: "dataRepository") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "dataRepository") }
    }
    static var branch: String {
        get { UserDefaults.standard.string(forKey: "dataBranch").flatMap { $0.isEmpty ? nil : $0 } ?? defaultBranch }
        set { UserDefaults.standard.set(newValue, forKey: "dataBranch") }
    }
}

/// One writer at a time in a data folder, across threads and processes (flock, released by macOS if the
/// app dies). Re-entrant for the thread holding it.
final class DataLock: @unchecked Sendable {
    private let inner = NSRecursiveLock()
    private let path: String
    private var depth = 0
    private var fd: Int32 = -1
    private nonisolated(unsafe) static var all: [String: DataLock] = [:]
    private static let allLock = NSLock()

    static func of(_ root: URL, _ name: String = "audiomanager") -> DataLock {
        allLock.lock(); defer { allLock.unlock() }
        let key = root.standardizedFileURL.path
        if let l = all[key + "/" + name] { return l }
        let l = DataLock(path: key, name); all[key + "/" + name] = l; return l
    }

    private init(path: String, _ name: String) {
        var isDir: ObjCBool = false
        let inGit = FileManager.default.fileExists(atPath: path + "/.git", isDirectory: &isDir) && isDir.boolValue
        self.path = path + (inGit ? "/.git/\(name).lock" : "/.\(name).lock")
    }

    func lock() {
        inner.lock()
        depth += 1
        guard depth == 1 else { return }
        fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o666)
        if fd < 0 { fd = open(path, O_RDONLY | O_CLOEXEC) }     // made by another account
        if fd >= 0 { while flock(fd, LOCK_EX) != 0 && errno == EINTR {} }
    }

    func unlock() {
        depth -= 1
        if depth == 0, fd >= 0 { flock(fd, LOCK_UN); close(fd); fd = -1 }
        inner.unlock()
    }
}
