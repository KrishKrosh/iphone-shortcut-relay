import SwiftUI

/// Everything that makes this relay the one it is. To build your own on top of this project, change this file
/// and shortcut/build.py. The rest stays the same.
///
/// This one runs any shortcut you have switched on, by name.
@MainActor @Observable final class Product {
    static let name = "Shortcut Relay"
    /// The name of the shortcut that comes with the app.
    static let shortcut = "Shortcut Relay"
    /// Must match PORT in shortcut/build.py. Give each relay its own, so several fit on one phone.
    static let port: UInt16 = 8766
    static let destination = "Shortcuts"
    static let whenOff = "No shortcuts can be run from your computer."
    nonisolated static let colour = Color(red: 0, green: 0.5, blue: 0.3)
    /// The title of an extra setup step, or nil for none.
    static let lastStep: String? = "Choose shortcuts"

    /// The names of the shortcuts on this phone, and the ones computers may run. A shortcut can do anything on a phone, even pay, so all start switched off.
    private(set) var found: [String] { didSet { store.set(found, forKey: "found") } }
    private(set) var allowed: Set<String> { didSet { store.set(allowed.sorted(), forKey: "allowed") } }
    private(set) var problem: String?
    private(set) var looking = false
    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        found = store.stringArray(forKey: "found") ?? []
        allowed = Set(store.stringArray(forKey: "allowed") ?? [])
    }

    // MARK: The API

    private struct Ran: Encodable { let shortcut, output: String }

    /// Answers a request that already has the right key, or returns nil if there is no such thing.
    func answer(_ r: Request, _ relay: Relay) async throws -> Response? {
        switch (r.method, r.path) {
        case ("GET", "/shortcuts"):
            return .json(["shortcuts": allowed.sorted()])
        case ("POST", _) where r.path.hasPrefix("/run/"):
            let name = String(r.path.dropFirst("/run/".count))
            guard allowed.contains(name) else { throw Failure(403, "\"\(name)\" is not switched on. Turn it on in \(Self.name)'s settings on the phone.") }
            guard let input = String(data: r.body, encoding: .utf8) else { throw Failure(400, "The input must be text.") }
            let output = try await relay.run(.init(kind: "run", fields: ["name": name, "input": input], notDone: "The shortcut was not run.", unsure: "The shortcut may have run. Check before running it again."))
            return .json(Ran(shortcut: name, output: output))
        default: return nil
        }
    }

    // MARK: Choosing shortcuts

    func set(_ name: String, allowed on: Bool) { if on { allowed.insert(name) } else { allowed.remove(name) } }

    /// Asks the shortcut for the names of the others.
    func look(_ relay: Relay) async {
        guard !looking else { return }
        looking = true; defer { looking = false }
        do {
            let names = try await relay.run(.init(kind: "list")).split(whereSeparator: \.isNewline).map(String.init)
            found = Set(names.filter { !$0.hasPrefix(Self.shortcut) }).sorted { $0.localizedStandardCompare($1) == .orderedAscending } // never itself
            allowed.formIntersection(found)
            problem = nil
        } catch { problem = (error as? Failure)?.message ?? error.localizedDescription }
    }

    @ViewBuilder func lastStepView(_ model: AppModel) -> some View {
        Text("Switch on the ones your computer may run. Everything else stays off limits.").font(.title3)
        VStack(alignment: .leading, spacing: 14) { Choices(product: self) }
            .task { if self.found.isEmpty { await self.look(model.relay) } }
        Button("Look again") { Task { await self.look(model.relay) } }.buttonStyle(QuietButton()).disabled(looking)
    }

    @ViewBuilder func settings(_ model: AppModel) -> some View {
        Section {
            Choices(product: self)
            Button("Look for new shortcuts") { Task { await self.look(model.relay) } }.disabled(looking || !model.relay.isOn)
        } header: { Text("Computers may run") } footer: { Text("A shortcut can do anything your phone can. Only switch on ones you would be fine with anyone who has your key running.") }
    }
}

private struct Choices: View {
    let product: Product

    var body: some View {
        if let problem = product.problem { Text(problem) }
        if product.looking { Text("Looking for shortcuts…") } else if product.found.isEmpty, product.problem == nil { Text("None found yet.") }
        ForEach(product.found, id: \.self) { name in
            Toggle(name, isOn: Binding(get: { product.allowed.contains(name) }, set: { product.set(name, allowed: $0) })).tint(Product.colour)
        }
    }
}
