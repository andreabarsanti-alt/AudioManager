import CryptoKit
import Foundation

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The installation's settings. With `--port` (testing) nothing is read from or written to the real preferences.
final class Settings {
    static let shared = Settings()
    private let args = CommandLine.arguments
    private var memory: [String: Any] = [:]
    let testing: Bool

    private init() { testing = CommandLine.arguments.contains("--port") }

    func arg(_ name: String) -> String? {
        args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }
    func get<T>(_ key: String, _ fallback: T) -> T {
        ((testing ? memory[key] : UserDefaults.standard.object(forKey: key)) as? T) ?? fallback
    }
    func set(_ key: String, _ value: Any) {
        if testing { memory[key] = value } else { UserDefaults.standard.set(value, forKey: key) }
    }
}

func randomToken() -> String {
    SymmetricKey(size: .bits128).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
}

func shortHash(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
}

/// Run a command and return its exit status and combined output.
@discardableResult
func runCommand(_ executable: String, _ args: [String], cwd: URL? = nil) throws -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = args
    if let cwd { p.currentDirectoryURL = cwd }
    var env = ProcessInfo.processInfo.environment
    env["GIT_TERMINAL_PROMPT"] = "0"   // never hang waiting for a password
    env["LC_ALL"] = "C"
    p.environment = env
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func isoNow() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: Date())
}
