import Core
import UserNotifications

@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private static let sentKey = "sentAlerts"
    private var scheduled: [String: Date] = [:]
    // The notification centre traps in a bare binary (swift run), which has no bundle.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    func start() { center?.delegate = self }

    /// Shows the system prompt the first time; false when notifications are not allowed.
    func authorize() async -> Bool {
        (try? await center?.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func deliver(_ alerts: [Alert], switches: Alerts.Switches) async {
        guard let center else { return }
        // Drop what was scheduled for a switch that is now off, also by an earlier run.
        let off = [(switches.cache, "cache-"), (switches.limits, "renewed-")].filter { !$0.0 }.map(\.1)
        if !off.isEmpty {
            let stale = await center.pendingNotificationRequests().map(\.identifier).filter { id in off.contains { id.hasPrefix($0) } }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            for id in stale { scheduled[id] = nil }
        }
        var sent = UserDefaults.standard.stringArray(forKey: Self.sentKey) ?? []
        for alert in alerts {
            if let at = alert.at { if scheduled[alert.id] == at { continue } }
            else if sent.contains(alert.id) { continue }
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.sound) = (alert.title, alert.body, .default)
            let trigger = alert.at.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
            do { try await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger)) }
            catch { continue } // not allowed yet: try again next time
            if let at = alert.at { scheduled[alert.id] = at } else { sent.append(alert.id) }
        }
        UserDefaults.standard.set(Array(sent.suffix(500)), forKey: Self.sentKey)
    }

    // Without this nothing is shown while the app is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
