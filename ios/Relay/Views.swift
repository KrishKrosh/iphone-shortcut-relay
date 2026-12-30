import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @State private var resting = false

    var body: some View {
        ZStack {
            if let step = model.setupStep { SetupView(model: model, step: step).id(step) } else { HomeView(model: model) }
            if resting { RestView(model: model).onTapGesture { resting = false; model.dim(false) } }
        }
        .statusBarHidden(resting)
        .persistentSystemOverlays(resting ? .hidden : .automatic)
        // Goes black soon after the last visit. Tap to wake it.
        .task(id: "\(model.relay.isOn)\(resting)\(model.setupStep ?? -1)\(model.showSettings)") {
            guard model.relay.isOn, model.setupStep == nil, !model.showSettings else { resting = false; return }
            guard !resting, (try? await Task.sleep(for: .seconds(15))) != nil else { return }
            resting = true; model.dim(true)
        }
    }
}

// MARK: Setup, once

struct SetupView: View {
    let model: AppModel
    let step: Int
    @State private var opened = false
    @Environment(\.openURL) private var openURL
    private var steps: Int { Product.lastStep == nil ? 3 : 4 }

    var body: some View {
        Screen(field: .plain) {
            HStack {
                Text("Step \(step + 1) of \(steps)").font(.headline)
                Spacer()
                if step > 0 { Button("Back") { model.setupStep = step - 1 }.buttonStyle(QuietButton()) }
            }
            .frame(minHeight: 44)
        } middle: {
            VStack(alignment: .leading, spacing: 20) {
                Text(["Connect Tailscale", "Add the shortcut", "Connect your computer", Product.lastStep ?? ""][step]).font(.sign(34)).accessibilityAddTraits(.isHeader)
                switch step {
                case 0:
                    line("Tailscale is a free app that lets your computer reach this phone, wherever they are.")
                    line("Install it on both, and sign in to the same account.")
                    line(model.address.map { "Connected. This phone is **\($0)**." } ?? "Then connect it here, and allow the VPN when iOS asks.")
                case 1:
                    line("Tap **Download** in Safari, open the file, and tap **Add Shortcut**.")
                    line("Find the card that starts **When I receive a notification from**. If it doesn't say \(Product.name), tap the app and pick **\(Product.name)**.")
                    line("Tap the arrow on that card, turn on **Enabled**, and come back here.")
                case 2:
                    line("These two lines tell your computer where this phone is, and let it in. Send them over, then paste them into a terminal **on your computer**.")
                    Exports(model: model)
                    line("The first few requests make iOS ask questions here. Choose **Always Allow**.")
                default:
                    model.product.lastStepView(model)
                }
            }
        } bottom: {
            VStack(spacing: 8) {
                switch step {
                case 0:
                    if model.address == nil {
                        Button("Skip for now") { model.setupStep = 1 }.buttonStyle(QuietButton())
                        Button("Open Tailscale") { openTailscale() }.buttonStyle(SolidButton(field: .plain))
                    } else {
                        Button("Continue") { model.setupStep = 1 }.buttonStyle(SolidButton(field: .plain))
                    }
                case 1:
                    if opened { Button("Get it again") { getShortcut() }.buttonStyle(QuietButton()) }
                    Button(opened ? "It's added and enabled" : "Get the shortcut") { if opened { model.setupStep = 2 } else { getShortcut() } }.buttonStyle(SolidButton(field: .plain))
                case 2:
                    Button("Turn on Relay") { model.setupStep = steps > 3 ? 3 : nil; if !model.relay.isOn { model.toggle() } }.buttonStyle(SolidButton(field: .plain))
                default:
                    Button("Finish") { model.setupStep = nil }.buttonStyle(SolidButton(field: .plain))
                }
            }
        }
    }

    private func line(_ text: String) -> some View { Text(.init(text)).font(.title3) }

    private func openTailscale() {
        openURL(URL(string: "tailscale://")!) { if !$0 { openURL(URL(string: "https://apps.apple.com/app/tailscale/id1470499037")!) } }
    }

    private func getShortcut() {
        Task {
            _ = await Notifier.shared.allowed() // the automation needs notifications, so iOS should ask now
            openURL(URL(string: "http://127.0.0.1:\(Product.port)/shortcut/\(API.shortcutFile)".replacingOccurrences(of: " ", with: "%20"))!) { _ in opened = true }
        }
    }
}

/// The address and key, ready to paste into a terminal.
struct Exports: View {
    let model: AppModel
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                // One line each, however small: iOS would add a hyphen where the key wraps.
                ForEach(model.exports.split(separator: "\n"), id: \.self) { Text($0).lineLimit(1).minimumScaleFactor(0.4) }
            }
            .font(.footnote.monospaced()).textSelection(.enabled)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.35), lineWidth: 1.5) }
            HStack(spacing: 24) {
                ShareLink("Send to my computer", item: model.exports).labelStyle(.titleOnly)
                Button(copied ? "Copied" : "Copy") { UIPasteboard.general.string = model.exports; copied = true }
            }
            .buttonStyle(QuietButton())
        }
    }
}

// MARK: Home

struct HomeView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Screen(field: model.field) {
            HStack {
                Text(Product.name).font(.headline)
                Spacer()
                Button("Settings") { model.showSettings = true }.buttonStyle(QuietButton())
            }
            .frame(minHeight: 44)
        } middle: {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.word).font(.sign(92)).lineLimit(1).minimumScaleFactor(0.4).accessibilityIdentifier("status").accessibilityAddTraits(.isHeader)
                Text(model.detail).font(.title3).frame(minHeight: 52, alignment: .topLeading)
                Circuit(closed: model.relay.isOn, cut: model.cut, line: 7)
                    .padding(.top, 20)
                    .contentShape(.rect)
                    .onTapGesture { model.toggle() }
            }
        } bottom: {
            Button(model.relay.isOn ? "Turn off" : "Turn on") { model.toggle() }.buttonStyle(SolidButton(field: model.field))
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.35), value: model.relay.isOn)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.field)
        .sensoryFeedback(.impact(weight: .heavy), trigger: model.relay.isOn)
        .preferredColorScheme(model.field.scheme)
        .sheet(isPresented: $model.showSettings) { SettingsView(model: model) }
    }
}

struct SettingsView: View {
    let model: AppModel
    @State private var confirmKey = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Connect a computer") {
                    Exports(model: model)
                    Button("Make a new key", role: .destructive) { confirmKey = true }
                        .confirmationDialog("Make a new key?", isPresented: $confirmKey, titleVisibility: .visible) { Button("Make a new key", role: .destructive) { model.replaceKey() } } message: { Text("Computers using the old key stop working until you give them the new one.") }
                }
                model.product.settings(model)
                Section { Button("Go through setup again") { dismiss(); model.setupStep = 0 } }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: Resting

/// What the phone shows nearly all the time. Black pixels are off on an OLED screen, so this saves power,
/// and the one small line moves every minute so it does not burn in.
struct RestView: View {
    let model: AppModel

    var body: some View {
        let bad = model.field == .trouble
        TimelineView(.everyMinute) { context in
            GeometryReader { geo in
                let minute = Int(context.date.timeIntervalSince1970 / 60)
                HStack(spacing: 8) {
                    Circle().fill(bad ? Field.trouble.paper : Field.on.paper).frame(width: 8, height: 8)
                    Text(bad ? "Relay: \(model.word.lowercased())" : "Relay is on").font(.footnote.weight(.medium)).foregroundStyle(bad ? Field.trouble.paper : Color(white: 0.45))
                }
                .fixedSize()
                .position(x: geo.size.width * (0.3 + 0.4 * Double(minute * 7 % 11) / 10), y: geo.size.height * (0.15 + 0.7 * Double(minute * 5 % 13) / 12))
            }
        }
        .background(.black).ignoresSafeArea().contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel("\(bad ? "Relay needs attention" : "Relay is on"). Tap to wake.")
    }
}
