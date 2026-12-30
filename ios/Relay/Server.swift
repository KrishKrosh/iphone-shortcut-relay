import Foundation
import Network

struct Request {
    var method = "", path = "", query: [String: String] = [:], headers: [String: String] = [:], body = Data(), fromThisPhone = false

    func fields() throws -> [String: Any] {
        guard let v = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { throw Failure(400, "The body must be a JSON object.") }
        return v
    }
    static func text(_ name: String, in fields: [String: Any]) throws -> String {
        guard let v = fields[name] as? String, !v.isEmpty else { throw Failure(400, "\(name) is required and must be text.") }
        return v
    }

    /// Reads one HTTP request, or returns nil if more of it is still to come.
    static func parse(_ data: Data, limit: Int = 8 << 20) throws -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { if data.count > 64 << 10 { throw Failure(431, "Too large") }; return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1"), let url = URLComponents(string: String(first[1])), let path = url.path.removingPercentEncoding else { throw Failure(400, "Bad request") }
        var r = Request(method: String(first[0]), path: path)
        for item in url.queryItems ?? [] { r.query[item.name] = item.value?.replacingOccurrences(of: "+", with: " ") ?? "" }
        for line in lines.dropFirst() { if let colon = line.firstIndex(of: ":") { r.headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmed } }
        guard r.headers["transfer-encoding"] == nil else { throw Failure(411, "Send a Content-Length") }
        guard let length = Int(r.headers["content-length"] ?? "0"), length >= 0 else { throw Failure(400, "Bad request") }
        guard length <= limit else { throw Failure(413, "Too large") }
        guard data.count - (end.upperBound - data.startIndex) >= length else { return nil }
        r.body = Data(data[end.upperBound...].prefix(length))
        return r
    }
}

struct Response {
    var status: Int, type: String, body: Data, headers: [String: String] = [:]

    static func json(_ value: some Encodable, status: Int = 200) -> Response {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return Response(status: status, type: "application/json", body: ((try? e.encode(value)) ?? Data()) + Data("\n".utf8))
    }
    var bytes: Data {
        let extra = headers.map { "\($0): \($1)\r\n" }.joined()
        return Data("HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\(extra)\r\n".utf8) + body
    }
}

/// A small web server that talks only to this phone and to your own Tailscale devices.
@MainActor final class Server {
    private var listener: NWListener?
    private let answer: @MainActor (Request) async -> Response
    /// Called with what went wrong if the server cannot run.
    var onFailure: ((String) -> Void)?

    init(answer: @escaping @MainActor (Request) async -> Response) { self.answer = answer }

    func start(port: UInt16 = Product.port) {
        guard listener == nil else { return }
        let options = NWParameters.tcp
        options.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: options, on: NWEndpoint.Port(rawValue: port)!) else { onFailure?("\(Product.name) could not start listening."); return }
        listener = l
        l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        l.stateUpdateHandler = { [weak self, weak l] state in
            MainActor.assumeIsolated {
                guard case .failed(let e) = state, let self, self.listener === l else { return }
                self.stop(); self.onFailure?("\(Product.name) could not listen for requests: \(e.localizedDescription)")
            }
        }
        l.start(queue: .main)
    }

    func stop() { listener?.cancel(); listener = nil }

    /// Where a connection comes from: this phone, your Tailscale network, or anywhere else, which is refused.
    enum Origin { case phone, tailnet, other }
    static func origin(_ endpoint: NWEndpoint) -> Origin {
        guard case .hostPort(let host, _) = endpoint else { return .other }
        switch host {
        case .ipv4(let a): return origin(a)
        case .ipv6(let a):
            if let four = a.asIPv4 { return origin(four) }
            return a.isLoopback ? .phone : a.rawValue.starts(with: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]) ? .tailnet : .other
        default: return .other
        }
    }
    private static func origin(_ a: IPv4Address) -> Origin {
        let b = Array(a.rawValue)
        return b[0] == 127 ? .phone : isTailscale(b[0], b[1]) ? .tailnet : .other
    }
    /// Tailscale gives every device an address in 100.64.0.0/10.
    nonisolated static func isTailscale(_ first: UInt8, _ second: UInt8) -> Bool { first == 100 && (64...127).contains(second) }

    private func accept(_ c: NWConnection) {
        let origin = Self.origin(c.endpoint)
        guard origin != .other else { c.cancel(); return }
        c.start(queue: .main)
        receive(c, Data(), origin)
    }

    private func receive(_ c: NWConnection, _ sofar: Data, _ origin: Origin) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return c.cancel() }
                let all = sofar + (data ?? Data())
                do {
                    guard var request = try Request.parse(all) else { return done || error != nil ? c.cancel() : self.receive(c, all, origin) }
                    request.fromThisPhone = origin == .phone
                    let work = Task { self.reply(c, await self.answer(request)) }
                    self.watch(c, work)
                } catch { self.reply(c, .json(["error": (error as? Failure)?.message ?? "Bad request"], status: (error as? Failure)?.status ?? 400)) }
            }
        }
    }

    /// If whoever asked hangs up, a request that has not started yet is dropped.
    private func watch(_ c: NWConnection, _ work: Task<Void, Never>) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, done, error in if done || error != nil { work.cancel() } }
    }

    private func reply(_ c: NWConnection, _ r: Response) {
        c.send(content: r.bytes, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }
}

/// This phone's own address on Tailscale, or nil when Tailscale is not connected.
func tailscaleAddress() -> String? {
    #if DEBUG
    if let demo = ProcessInfo.processInfo.environment["RELAY_DEMO_ADDRESS"] { return demo.isEmpty ? nil : demo } // for screenshots
    #endif
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return nil }
    defer { freeifaddrs(list) }
    for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
        guard let i = item?.pointee, let address = i.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name).hasPrefix("utun") else { continue }
        let bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
        if Server.isTailscale(bytes[0], bytes[1]) { return bytes.map(String.init).joined(separator: ".") }
    }
    return nil
}

extension Substring { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
