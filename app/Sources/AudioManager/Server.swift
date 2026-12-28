import Foundation
import Network

struct Request { var method: String; var path: String; var headers: [String: String]; var body: Data }
struct Response {
    var status = 200, type = "application/json", body = Data()
    static func error(_ status: Int, _ message: String) -> Response {
        Response(status: status, body: (try? JSONEncoder().encode(["error": message])) ?? Data())
    }
}

/// A minimal HTTP/1.1 server: one request per connection, small bodies.
final class Server: @unchecked Sendable {
    private let queue = DispatchQueue(label: "http", attributes: .concurrent)
    private var listener: NWListener?
    private let handler: (Request) -> Response
    private static let maxHead = 32 << 10, maxBody = 4 << 20

    init(handler: @escaping (Request) -> Response) { self.handler = handler }

    /// `done` gets the port, or nil when it can't be used.
    func start(port: UInt16, done: @escaping (UInt16?) -> Void) {
        let p = NWParameters.tcp
        p.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: p, on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!) else { return done(nil) }
        listener = l
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        var answered = false
        l.stateUpdateHandler = { state in
            guard !answered else { return }
            switch state {
            case .ready: answered = true; done(l.port?.rawValue)
            case .failed, .waiting: answered = true; l.cancel(); done(nil)
            default: break
            }
        }
        l.start(queue: DispatchQueue(label: "http.listener"))
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: DispatchQueue(label: "http.connection", target: queue))
        c.queue?.asyncAfter(deadline: .now() + 20) { c.cancel() }   // never keep a silent connection
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ got: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, end, err in
            guard let self else { return c.cancel() }
            var buf = got
            if let data { buf.append(data) }
            switch Self.parse(buf) {
            case .done(let r): self.send(c, self.handler(r))
            case .bad(let r): self.send(c, r)
            case .more: if end || err != nil { c.cancel() } else { self.read(c, buf) }
            }
        }
    }

    private enum Parsed { case more, done(Request), bad(Response) }
    private static func parse(_ d: Data) -> Parsed {
        guard let end = d.range(of: Data("\r\n\r\n".utf8)) else {
            return d.count > maxHead ? .bad(.error(431, "Headers too large")) : .more
        }
        let lines = String(decoding: d[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3 else { return .bad(.error(400, "Bad request")) }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        guard let n = Int(headers["content-length"] ?? "0"), n >= 0, headers["transfer-encoding"] == nil else { return .bad(.error(400, "Bad length")) }
        guard n <= maxBody else { return .bad(.error(413, "Too large")) }
        let body = d[end.upperBound...]
        guard body.count >= n else { return .more }
        let path = first[1].split(separator: "?", omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        return .done(Request(method: String(first[0]), path: path, headers: headers, body: Data(body.prefix(n))))
    }

    private func send(_ c: NWConnection, _ r: Response) {
        let head = "HTTP/1.1 \(r.status) \(HTTPURLResponse.localizedString(forStatusCode: r.status))\r\nContent-Type: \(r.type)\r\n"
            + "Content-Length: \(r.body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
            + "Referrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + r.body, contentContext: .finalMessage, isComplete: true,
               completion: .contentProcessed { _ in c.cancel() })
    }
}
