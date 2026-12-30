import UserNotifications

/// Posts the notification that makes iOS 27 start the shortcut.
@MainActor final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private var center: UNUserNotificationCenter { .current() }

    func allowed() async -> Bool {
        center.delegate = self
        return (try? await center.requestAuthorization(options: [.alert])) ?? false
    }

    /// The shortcut's automation looks for the title, and the shortcut reads the code from the last line.
    func post(_ code: String) async throws {
        guard await allowed() else { throw Failure(503, "Notifications are turned off for \(Product.name). Turn them on in Settings.") }
        let content = UNMutableNotificationContent()
        content.title = "Relay request"
        content.body = code
        center.removeAllDeliveredNotifications()
        try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // iOS hides an app's own notifications while it is open, unless the app asks for them. This keeps them out of sight but still delivers them.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.list] }
}

extension Failure: LocalizedError { var errorDescription: String? { message } }
