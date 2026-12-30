import Network
import XCTest
@testable import Relay

private let WORK = Relay.Work(kind: "run", fields: ["name": "Log weight", "input": "72.5"], notDone: "It was not run.", unsure: "It may have run.")
private let KEY = "k" + String(repeating: "2", count: 27)

/// Plays the shortcut: gets the code from the notification, then acts like the phone would.
@MainActor final class Phone {
    var codes: [String] = []
    var onNotify: ((String) -> Void)?
    lazy var relay = Relay(limits: limits) { [unowned self] in self.codes.append($0); self.onNotify?($0) }
    let limits: Relay.Limits
    init(pickup: Double = 0.2, tries: Int = 3, answer: Double = 5) { limits = .init(pickup: pickup, tries: tries, answer: answer) }

    func answers(_ make: @escaping (Relay.Work) -> String) {
        onNotify = { code in Task { if let work = self.relay.take(code) { self.relay.finish(code, answer: make(work)) } } }
    }
}

@MainActor final class RelayTests: XCTestCase {
    func fails(_ status: Int, _ words: String, file: StaticString = #filePath, line: UInt = #line, _ run: () async throws -> Void) async {
        do { try await run(); XCTFail("Should have failed", file: file, line: line) }
        catch let e as Failure { XCTAssertEqual(e.status, status, e.message, file: file, line: line); XCTAssertTrue(e.message.contains(words), e.message, file: file, line: line) }
        catch { XCTFail("\(error)", file: file, line: line) }
    }

    func testRunsOnceAndAnswers() async throws {
        let phone = Phone(); phone.relay.turnOn(); var seen: [Relay.Work] = []
        phone.answers { seen.append($0); return "done" }
        let answer = try await phone.relay.run(WORK)
        XCTAssertEqual(answer, "done"); XCTAssertEqual(seen, [WORK]); XCTAssertEqual(phone.relay.state, .waiting); XCTAssertNotNil(phone.relay.lastRun)
        XCTAssertNil(phone.relay.take(phone.codes[0])) // a code works once
    }

    func testAMissedNotificationIsPostedAgain() async throws {
        let phone = Phone(pickup: 0.1); phone.relay.turnOn()
        phone.onNotify = { code in if phone.codes.count == 2 { Task { XCTAssertNotNil(phone.relay.take(code)); phone.relay.finish(code, answer: "") } } }
        _ = try await phone.relay.run(WORK); XCTAssertEqual(phone.codes.count, 2); XCTAssertEqual(phone.codes[0], phone.codes[1])
    }

    func testWorkTheShortcutNeverTookIsNeverDone() async throws {
        let phone = Phone(pickup: 0.05); phone.relay.turnOn()
        await fails(504, "It was not run.") { _ = try await phone.relay.run(WORK) }
        XCTAssertEqual(phone.codes.count, 3); XCTAssertNil(phone.relay.take(phone.codes[0]))
        guard case .trouble(let why) = phone.relay.state else { return XCTFail() }; XCTAssertTrue(why.contains("did not start"))
        phone.answers { _ in "" }; _ = try await phone.relay.run(WORK); XCTAssertEqual(phone.relay.state, .waiting) // and it recovers
    }

    func testWorkWithoutAnAnswerMayHaveBeenDone() async {
        let phone = Phone(answer: 0.1); phone.relay.turnOn(); phone.onNotify = { _ = phone.relay.take($0) }
        await fails(504, "It may have run.") { _ = try await phone.relay.run(WORK) }
        phone.relay.finish(phone.codes[0], answer: ""); XCTAssertNil(phone.relay.lastRun) // a late answer does no harm
        await fails(504, "asking a question") { _ = try await phone.relay.run(WORK) }
    }

    func testOneRequestAtATime() async throws {
        let phone = Phone(pickup: 2); phone.relay.turnOn(); var running = 0, most = 0, order: [String] = []
        phone.onNotify = { code in Task {
            guard let text = phone.relay.take(code)?.fields["input"] else { return XCTFail() }
            running += 1; most = max(most, running); order.append(text); try? await Task.sleep(for: .milliseconds(10)); running -= 1; phone.relay.finish(code, answer: "")
        } }
        let all = (0..<20).map { i in Task { try await phone.relay.run(.init(kind: "run", fields: ["input": "\(i)"])) } }
        for one in all { _ = try await one.value }
        XCTAssertEqual(most, 1); XCTAssertEqual(Set(order).count, 20); XCTAssertEqual(phone.codes.count, 20)
    }

    func testOffMeansOff() async {
        let phone = Phone(); await fails(503, "turned off") { _ = try await phone.relay.run(WORK) }; XCTAssertTrue(phone.codes.isEmpty)
        phone.relay.turnOn(); phone.onNotify = { _ in phone.relay.turnOff() }
        await fails(503, "It was not run.") { _ = try await phone.relay.run(WORK) }; XCTAssertEqual(phone.relay.state, .off); XCTAssertNil(phone.relay.take(phone.codes[0]))
    }

    func testHangingUpBeforeItStartsCancelsIt() async throws {
        let phone = Phone(pickup: 5); phone.relay.turnOn()
        let asked = Task { try await phone.relay.run(WORK) }
        while phone.codes.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        asked.cancel(); _ = await asked.result; XCTAssertNil(phone.relay.take(phone.codes[0])); XCTAssertEqual(phone.relay.state, .waiting)
        phone.answers { _ in "" }; _ = try await phone.relay.run(WORK)
    }

    func testNotificationsTurnedOffIsSaid() async {
        let relay = Relay { _ in throw Failure(503, "Notifications are turned off for Relay.") }; relay.turnOn()
        await fails(503, "Notifications are turned off") { _ = try await relay.run(WORK) }
    }

    func testOnlyThisPhoneAndTailscaleMayConnect() {
        func from(_ host: String) -> Server.Origin { Server.origin(.hostPort(host: NWEndpoint.Host(host), port: 1)) }
        for ok in ["127.0.0.1", "::1", "::ffff:127.0.0.1"] { XCTAssertEqual(from(ok), .phone, ok) }
        for ok in ["100.64.0.1", "100.127.255.254", "fd7a:115c:a1e0::1", "::ffff:100.100.1.1"] { XCTAssertEqual(from(ok), .tailnet, ok) }
        for bad in ["192.168.1.5", "10.0.0.2", "100.128.0.1", "100.63.0.1", "8.8.8.8", "fe80::1", "2001:db8::1", "::ffff:192.168.1.5"] { XCTAssertEqual(from(bad), .other, bad) }
    }
}

/// Real requests over a real connection.
@MainActor final class ServerTests: XCTestCase {
    let phone = Phone(); var server: Server!; let base = "http://127.0.0.1:8799", store = UserDefaults(suiteName: "tests")!; lazy var product = Product(store: store)
    override func setUp() async throws {
        store.removePersistentDomain(forName: "tests")
        let api = API(relay: phone.relay, key: KEY, product: product)
        server = Server { await api.answer($0) }; server.start(port: 8799); phone.relay.turnOn()
        for _ in 0..<100 { if (try? await call("GET", "/")) != nil { return }; try await Task.sleep(for: .milliseconds(20)) }
    }
    override func tearDown() async throws { server.stop() }

    @discardableResult func call(_ method: String, _ path: String, _ body: String? = nil, key: String? = KEY) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: URL(string: base + path)!); r.httpMethod = method; r.httpBody = body.map { Data($0.utf8) }
        if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: r)
        return ((response as! HTTPURLResponse).statusCode, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }

    /// Does what the shortcut does, over the network.
    func playShortcut(_ make: @escaping ([String: Any]) -> String = { _ in "" }) { phone.onNotify = { code in Task { @MainActor in try? await self.answer(code, make) } } }
    private func answer(_ code: String, _ make: ([String: Any]) -> String) async throws {
        let (_, job) = try await call("POST", "/shortcut/take", #"{"code":"\#(code)"}"#, key: nil)
        let body = try JSONSerialization.data(withJSONObject: ["code": code, "answer": make(job)])
        try await call("POST", "/shortcut/finish", String(decoding: body, as: UTF8.self), key: nil)
    }

    func testOnlyShortcutsThatAreSwitchedOnCanRun() async throws {
        playShortcut { job in job["kind"] as? String == "list" ? "Shortcut Relay\nPay rent\nLog weight\nShortcut Relay 2\n" : "\(job["name"] ?? "") got \(job["input"] ?? "")" }
        await product.look(phone.relay); XCTAssertEqual(product.found, ["Log weight", "Pay rent"]); XCTAssertEqual(product.allowed, []) // all off, and never itself
        product.set("Log weight", allowed: true); let sofar = phone.codes.count
        for name in ["Pay%20rent", "Shortcut%20Relay", "log%20weight", "nope", ""] { let r = try await call("POST", "/run/\(name)", "x"); XCTAssertEqual(r.0, 403, name) }
        XCTAssertEqual(phone.codes.count, sofar)
        let list = try await call("GET", "/shortcuts"); XCTAssertEqual(list.1["shortcuts"] as? [String], ["Log weight"])
        let ran = try await call("POST", "/run/Log%20weight", "72.5 \"kg\" \u{1F389}\nline"); XCTAssertEqual(ran.0, 200); XCTAssertEqual(ran.1["output"] as? String, "Log weight got 72.5 \"kg\" \u{1F389}\nline")
        XCTAssertEqual(Product(store: store).allowed, ["Log weight"]) // remembered
        playShortcut { _ in "Pay rent" }; await product.look(phone.relay); XCTAssertEqual(product.allowed, []) // a deleted shortcut is not remembered for a later one with its name
    }

    func testNoInputAndNoOutputAreFine() async throws {
        playShortcut { $0["kind"] as? String == "list" ? "A" : "" }; await product.look(phone.relay); product.set("A", allowed: true)
        let r = try await call("POST", "/run/A"); XCTAssertEqual(r.0, 200); XCTAssertEqual(r.1["output"] as? String, "")
        let status = try await call("GET", "/status"); XCTAssertEqual(status.1["on"] as? Bool, true); XCTAssertNotNil(status.1["lastRun"])
    }

    func testTheKeyIsNeeded() async throws {
        product.set("A", allowed: true)
        for key in [nil, "", "x", String(KEY.dropLast()), KEY + "2"] { for (m, p) in [("GET", "/shortcuts"), ("POST", "/run/A"), ("GET", "/status"), ("GET", "/nope")] { let r = try await call(m, p, key: key); XCTAssertEqual(r.0, 401) } }
        XCTAssertTrue(phone.codes.isEmpty); let r = try await call("DELETE", "/shortcuts"); XCTAssertEqual(r.0, 404)
    }

    func testAWrongCodeGetsNothing() async throws {
        product.set("A", allowed: true); let asked = Task { try await self.call("POST", "/run/A", "x").0 }
        while phone.codes.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let r = try await call("POST", "/shortcut/take", #"{"code":"guess"}"#, key: nil); XCTAssertEqual(r.1["kind"] as? String, "none")
        playShortcut(); phone.onNotify?(phone.codes[0]); let done = try await asked.value; XCTAssertEqual(done, 200)
    }

    func testTheShortcutCanBeDownloaded() async throws {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: URL(string: base + "/shortcut/" + API.shortcutFile.replacingOccurrences(of: " ", with: "%20"))!)
        XCTAssertEqual((response as! HTTPURLResponse).statusCode, 200); XCTAssertEqual(data.prefix(4), Data("AEA1".utf8))
    }

    func testRequestsArriveInPiecesAndHaveLimits() throws {
        let whole = Data("POST /messages?a=b+c HTTP/1.1\r\nContent-Length: 5\r\nX-Y:  z \r\n\r\nhello".utf8)
        for n in 0..<whole.count { XCTAssertNil(try Request.parse(whole.prefix(n))) }
        let r = try XCTUnwrap(try Request.parse(whole)); XCTAssertEqual(r.body, Data("hello".utf8)); XCTAssertEqual(r.headers["x-y"], "z"); XCTAssertEqual(r.query["a"], "b c")
        for bad in ["nonsense\r\n\r\n", "GET / HTTP/1.1\r\nContent-Length: -1\r\n\r\n", "POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n", "POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"] { XCTAssertThrowsError(try Request.parse(Data(bad.utf8)), bad) }
        XCTAssertThrowsError(try Request.parse(Data(count: 70_000)))
    }
}
