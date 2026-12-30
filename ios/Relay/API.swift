import Foundation

/// Turns requests into answers. What a relay can do beyond this is in Product.swift.
@MainActor struct API {
    let relay: Relay
    let key: String
    let product: Product

    func answer(_ request: Request) async -> Response {
        do { return try await route(request) }
        catch let e as Failure { return .json(["error": e.message], status: e.status) }
        catch { return .json(["error": "The request was cancelled."], status: 499) }
    }

    private struct Status: Encodable { let on: Bool, lastRun, problem: String? }
    static let shortcutFile = "\(Product.shortcut).shortcut"

    private func route(_ r: Request) async throws -> Response {
        // Only programs on this phone can reach these. The code is what proves it is the shortcut asking.
        if r.fromThisPhone {
            switch (r.method, r.path) {
            case ("POST", "/shortcut/take"):
                guard let work = relay.take(try Request.text("code", in: r.fields())) else { return .json(["kind": "none"]) }
                return .json(work.fields.merging(["kind": work.kind]) { $1 })
            case ("POST", "/shortcut/finish"):
                let body = try r.fields()
                relay.finish(try Request.text("code", in: body), answer: body["answer"] as? String ?? "") // an empty answer is normal
                return .json(["ok": true])
            case ("GET", "/shortcut/\(Self.shortcutFile)"):
                guard let file = Bundle.main.url(forResource: Product.shortcut, withExtension: "shortcut"), let data = try? Data(contentsOf: file) else { break }
                return Response(status: 200, type: "application/octet-stream", body: data, headers: ["Content-Disposition": "attachment; filename=\"\(Self.shortcutFile)\""])
            default: break
            }
        }
        try check(r)
        if r.method == "GET", r.path == "/status" {
            let problem: String? = if case .trouble(let why) = relay.state { why } else { nil }
            return .json(Status(on: relay.isOn, lastRun: relay.lastRun?.formatted(.iso8601), problem: problem))
        }
        guard let answer = try await product.answer(r, relay) else { throw Failure(404, "Not found") }
        return answer
    }

    private func check(_ r: Request) throws {
        let given = Array((r.headers["authorization"] ?? "").utf8), wanted = Array("Bearer \(key)".utf8)
        // Looks at every byte whatever happens, so the time taken gives nothing away.
        guard given.count == wanted.count, zip(given, wanted).reduce(0, { $0 | ($1.0 ^ $1.1) }) == 0 else { throw Failure(401, "Not authorized. Send the header: Authorization: Bearer <key>") }
    }
}
