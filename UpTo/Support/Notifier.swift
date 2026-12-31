import UserNotifications

/// Posts notifications, and reports clicks on them.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    var onClick: (String) -> Void = { _ in }
    private var isAllowed = false

    /// Tests and `swift run` have no bundle, and the notification center refuses to work there.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil || Bundle.main.bundleURL.pathExtension != "app" ? nil : .current()
    }

    func start() {
        center?.delegate = self
        Task { isAllowed = (try? await center?.requestAuthorization(options: [.alert])) ?? false }
    }

    func post(id: String = UUID().uuidString, title: String, body: String) {
        guard isAllowed else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Takes back notifications that no longer matter.
    func withdraw(ids: [String]) {
        if !ids.isEmpty { center?.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        await MainActor.run { Self.shared.onClick(id) }
    }
}
