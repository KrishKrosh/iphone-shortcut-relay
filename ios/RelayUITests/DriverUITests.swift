import XCTest

/// Runs a list of steps from the RELAY_STEPS environment variable, so Apple's own apps can be driven without rebuilding.
/// Each line is `verb argument`: app, tap, at, maybe, type, url, home, wait, shot, tree.
final class DriverUITests: XCTestCase {
    @MainActor func testSteps() throws {
        guard let steps = ProcessInfo.processInfo.environment["RELAY_STEPS"], !steps.isEmpty else { throw XCTSkip("No steps given") }
        continueAfterFailure = false
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var app = springboard
        func find(_ label: String, _ seconds: Double) -> XCUIElement? {
            let match = NSPredicate(format: "label ==[c] %@ OR identifier == %@", label, label)
            let end = Date().addingTimeInterval(seconds)
            repeat {
                for a in [app, springboard] {
                    for q in [a.buttons, a.cells, a.textFields, a.textViews, a.switches, a.staticTexts] {
                        let e = q.matching(match).firstMatch
                        if e.exists { return e }
                    }
                }
                usleep(300_000)
            } while Date() < end
            return nil
        }
        for line in steps.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let arg = parts.count > 1 ? parts[1] : ""
            print("STEP \(line)")
            switch parts[0] {
            case "app": app = XCUIApplication(bundleIdentifier: arg); app.activate(); _ = app.wait(for: .runningForeground, timeout: 10)
            case "tap":
                guard let e = find(arg, 10) else { print("TREE\n\(app.debugDescription)"); return XCTFail("Not found: \(arg)") }
                e.tap()
            case "at": // x y, in points
                let p = arg.split(separator: " ").compactMap { Double($0) }
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p[0], dy: p[1])).tap()
            case "maybe": find(arg, 2)?.tap()
            case "type": app.typeText(arg.replacingOccurrences(of: "\\n", with: "\n"))
            case "url": XCUIDevice.shared.system.open(URL(string: arg)!)
            case "home": XCUIDevice.shared.press(.home)
            case "wait": usleep(UInt32((Double(arg) ?? 1) * 1_000_000))
            case "shot": try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: arg))
            case "tree": print("TREE \(arg)\n\(app.debugDescription)")
            default: XCTFail("Unknown step \(line)")
            }
        }
    }
}
