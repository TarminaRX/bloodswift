import UserNotifications

/// Shows the notifications Blood asks for, and hears of the clicks.
@MainActor
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    /// Blood's ids start over with each run, and a notification can outlive the run that made it.
    private let run = UUID().uuidString
    private let clicked: (UInt64) -> Void

    init(clicked: @escaping (UInt64) -> Void) { self.clicked = clicked }

    /// The system stops a program that asks for its notification centre without being an app.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    private func name(_ id: UInt64) -> String { "\(run)/\(id)" }

    /// Returns why it won't be shown, if it won't.
    func show(_ r: Request) async -> String? {
        guard let center else { return "Only an app can show notifications, and this is a bare program." }
        let due = ContinuousClock.now + .milliseconds(r.ms)
        center.delegate = self
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                return "Notifications are turned off for this app in the system's settings."
            }
            let content = UNMutableNotificationContent()
            content.title = r.title ?? ""
            content.body = r.text ?? ""
            content.sound = .default
            // The user may have taken a while to answer.
            let wait = (due - .now) / .seconds(1)
            let trigger = wait > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false) : nil
            try await center.add(UNNotificationRequest(identifier: name(r.id), content: content, trigger: trigger))
            if Task.isCancelled { withdraw(r.id) }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func withdraw(_ id: UInt64) {
        center?.removePendingNotificationRequests(withIdentifiers: [name(id)])
        center?.removeDeliveredNotifications(withIdentifiers: [name(id)])
    }

    /// Without this the system keeps quiet while the app is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        done([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void
    ) {
        let name = response.notification.request.identifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let parts = name.split(separator: "/")
                if parts.count == 2, parts[0] == self.run, let id = UInt64(parts[1]) { self.clicked(id) }
            }
        }
        done()
    }
}
