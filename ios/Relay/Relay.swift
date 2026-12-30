import Foundation
import Observation

/// Something went wrong, with the HTTP status that says so.
struct Failure: Error, Equatable {
    let status: Int, message: String
    init(_ status: Int, _ message: String) { self.status = status; self.message = message }
}

/// Takes one request at a time and has the shortcut do it.
///
/// For each request Relay posts a notification holding a one-time code. iOS 27 starts the shortcut when it sees the notification,
/// without leaving Relay. The shortcut trades the code for the request, does it, and hands back the answer.
/// Nothing is stored, and a request is handed out once, so nothing is done twice.
@MainActor @Observable final class Relay {
    enum State: Equatable { case off, waiting, running, trouble(String) }

    /// What the shortcut is asked to do. It looks at `kind`, then at the fields that go with it.
    struct Work: Equatable {
        var kind: String, fields: [String: String] = [:]
        /// Added to an error when it is certain that nothing happened, or when nobody can say.
        var notDone = "", unsure = ""
    }

    /// iOS now and then ignores a notification, mostly one that comes right after another, so it is posted again until the shortcut takes the code.
    struct Limits { var pickup = 1.0, tries = 15, answer = 120.0 }

    private(set) var state = State.off
    private(set) var lastRun: Date?
    var isOn: Bool { state != .off }

    @MainActor private final class Job {
        let code = randomCode(32), work: Work
        var taken = false
        var answer: CheckedContinuation<String, any Error>?
        init(_ work: Work) { self.work = work }
    }
    private var job: Job?
    private var line: [CheckedContinuation<Void, Never>] = []
    private let notify: @MainActor (String) async throws -> Void
    private let limits: Limits

    init(limits: Limits = Limits(), notify: @escaping @MainActor (String) async throws -> Void) {
        self.limits = limits
        self.notify = notify
    }

    func turnOn() { if !isOn { state = .waiting } }
    func turnOff() { state = .off; settle(.failure(gaveUp("\(Product.name) was turned off on the phone.", 503))) }

    // MARK: For the shortcut

    /// Trades a code for its request, once.
    func take(_ code: String) -> Work? {
        guard let job, job.code == code, !job.taken else { return nil }
        job.taken = true
        return job.work
    }

    /// The shortcut's answer. Late answers are ignored.
    func finish(_ code: String, answer: String) {
        guard let job, job.code == code, job.taken else { return }
        lastRun = .now
        state = .waiting
        settle(.success(answer))
    }

    // MARK: For the API

    /// Has the shortcut do something, and returns its answer.
    func run(_ work: Work) async throws -> String {
        guard isOn else { throw Failure(503, "\(Product.name) is turned off on the phone.") }
        while job != nil { await withCheckedContinuation { line.append($0) } }
        guard isOn else { throw Failure(503, "\(Product.name) is turned off on the phone.") }
        // Whoever asked has gone while waiting in line, so nobody would hear the answer.
        if Task.isCancelled { nextInLine(); throw CancellationError() }
        let job = Job(work)
        self.job = job
        if state == .waiting { state = .running }
        let watch = Task { await self.watch(job) }
        defer { watch.cancel(); nextInLine() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { job.answer = $0 }
        } onCancel: {
            Task { @MainActor in if self.job === job, !job.taken { self.settle(.failure(CancellationError())); if self.state == .running { self.state = .waiting } } }
        }
    }

    private func watch(_ job: Job) async {
        func pause(_ seconds: Double) async -> Bool { (try? await Task.sleep(for: .seconds(seconds))) != nil && self.job === job }
        for _ in 0..<limits.tries where !job.taken {
            do { try await notify(job.code) } catch { return fail(error.localizedDescription, 503) }
            let end = Date.now.addingTimeInterval(limits.pickup)
            while !job.taken, .now < end { guard await pause(0.05) else { return } }
        }
        guard job.taken else { return fail("The shortcut did not start. Check that the \(Product.shortcut) shortcut is added, and that its automation is turned on. It needs iOS 27.", 504) }
        guard await pause(limits.answer) else { return }
        fail("The shortcut started but did not finish. It may have failed, or iOS may be asking a question on the phone.", 504)
    }

    private func fail(_ why: String, _ status: Int) {
        state = .trouble(why)
        settle(.failure(gaveUp(why, status)))
    }
    private func gaveUp(_ why: String, _ status: Int) -> Failure {
        let more = job.map { $0.taken ? $0.work.unsure : $0.work.notDone } ?? ""
        return Failure(status, more.isEmpty ? why : "\(why) \(more)")
    }
    private func settle(_ result: Result<String, any Error>) {
        let answer = job?.answer
        job?.answer = nil; job = nil
        answer?.resume(with: result)
    }
    private func nextInLine() { if job == nil, !line.isEmpty { line.removeFirst().resume() } }
}

func randomCode(_ length: Int) -> String {
    let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
    var random = SystemRandomNumberGenerator()
    return String((0..<length).map { _ in letters.randomElement(using: &random)! })
}
