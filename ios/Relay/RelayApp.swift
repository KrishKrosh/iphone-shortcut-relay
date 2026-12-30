import SwiftUI

@main struct RelayApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(model: model).onChange(of: phase, initial: true) { _, new in model.changed(to: new) }
        }
    }
}

@MainActor @Observable final class AppModel {
    let relay = Relay { try await Notifier.shared.post($0) }
    private(set) var key = Key.load()
    private(set) var address = tailscaleAddress()
    private(set) var problem: String?
    /// The setup screen to show, or nil once setup is finished.
    var setupStep: Int? = UserDefaults.standard.bool(forKey: "ready") ? nil : 0 { didSet { UserDefaults.standard.set(setupStep == nil, forKey: "ready") } }
    var showSettings = false
    let product = Product()

    private var server: Server?
    private var grace = UIBackgroundTaskIdentifier.invalid
    private var savedBrightness: CGFloat?

    init() {
        server = Server { [weak self] request in
            guard let self else { return .json(["error": "Closing"], status: 503) }
            return await API(relay: self.relay, key: self.key, product: self.product).answer(request)
        }
        server?.onFailure = { [weak self] in self?.problem = $0 }
        if UserDefaults.standard.bool(forKey: "on") { relay.turnOn() }
        #if DEBUG
        if let step = ProcessInfo.processInfo.environment["RELAY_DEMO_STEP"] { setupStep = Int(step) } // for screenshots
        #endif
        Task { [weak self] in while let self { self.look(); try? await Task.sleep(for: .seconds(3)) } }
    }

    /// The two lines to paste into a terminal.
    var exports: String { "export RELAY=http://\(address ?? "…"):\(Product.port)\nexport RELAY_KEY=\(key)" }

    func toggle() {
        relay.isOn ? relay.turnOff() : relay.turnOn()
        UserDefaults.standard.set(relay.isOn, forKey: "on")
        updateScreen()
    }
    func replaceKey() { key = Key.replace() }

    private func look() { let now = tailscaleAddress(); if now != address { address = now } }

    // iOS pauses apps that are not on screen, so requests are only answered while Relay is open. A short grace covers setup, when Safari
    // fetches the shortcut from here.
    func changed(to phase: ScenePhase) {
        switch phase {
        case .active:
            problem = nil; look(); server?.start(); endGrace()
        case .background where grace == .invalid:
            grace = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.server?.stop(); self?.endGrace() } }
        default: break
        }
        updateScreen()
    }
    private func endGrace() { if grace != .invalid { UIApplication.shared.endBackgroundTask(grace); grace = .invalid } }

    func updateScreen() { UIApplication.shared.isIdleTimerDisabled = relay.isOn; if !relay.isOn { dim(false) } }

    func dim(_ on: Bool) {
        guard let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen else { return }
        if on, savedBrightness == nil { savedBrightness = screen.brightness; screen.brightness = 0.05 }
        if !on, let old = savedBrightness { screen.brightness = old; savedBrightness = nil }
    }

    // MARK: What the home screen says

    var field: Field {
        guard relay.isOn else { return .plain }
        if case .trouble = relay.state { return .trouble }
        return address == nil || problem != nil ? .trouble : .on
    }
    var word: String {
        switch relay.state {
        case .off: "Off"
        case _ where problem != nil || address == nil: address == nil ? "No Tailscale" : "Stuck"
        case .trouble: "Stuck"
        case .running: "Working"
        case .waiting: "On"
        }
    }
    var detail: String {
        guard relay.isOn else { return Product.whenOff }
        if let problem { return problem }
        guard let address else { return "Open the Tailscale app and connect, so your computer can reach this phone." }
        if case .trouble(let why) = relay.state { return why }
        let place = "Listening at \(address)."
        return relay.lastRun.map { "\(place) Last request at \($0.formatted(date: .omitted, time: .shortened))." } ?? place
    }
    var cut: Circuit.Cut { field != .trouble ? .none : address == nil || problem != nil ? .computer : .phone }
}
