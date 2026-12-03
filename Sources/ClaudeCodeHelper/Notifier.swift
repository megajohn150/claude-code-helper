import AppKit
import Core
import UserNotifications

@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private static let sentKey = "sentAlerts"
    private var scheduled: [String: Date] = [:]
    // The notification centre traps in a bare binary (swift run), which has no bundle.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    private nonisolated static let claudeApp = "com.anthropic.claudefordesktop"
    private var leftClaude = Date.distantPast
    private static let lifetime: TimeInterval = 300
    private nonisolated static let sessionKey = "session"

    func start() {
        center?.delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            if id == Self.claudeApp { Task { @MainActor in self?.leftClaude = Date() } }
        }
        // Going to Claude is reading the notification: take the session ones out of the Notification Centre.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            if id == Self.claudeApp { Task { @MainActor in await self?.clearSeen() } }
        }
    }

    /// Removes "ready" and "waiting" notifications delivered before the user last looked at the Claude app.
    private func clearSeen() async {
        guard let center else { return }
        let seen = claudeSeen
        let ids = await center.deliveredNotifications()
            .filter { ($0.request.identifier.hasPrefix("ready-") || $0.request.identifier.hasPrefix("waiting-")) && seen >= $0.date }
            .map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    /// The last moment the Claude desktop app was in front: now, while it is.
    private var claudeSeen: Date {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.claudeApp ? Date() : leftClaude
    }

    /// Shows the system prompt the first time; false when notifications are not allowed.
    func authorize() async -> Bool {
        (try? await center?.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func deliver(_ alerts: [Alert], switches: Alerts.Switches) async {
        guard let center else { return }
        await clearSeen()   // also covers Claude having been in front all along
        // Nobody wants fifty old banners at the end of the day.
        let old = await center.deliveredNotifications().filter { -$0.date.timeIntervalSinceNow > Self.lifetime }.map(\.request.identifier)
        if !old.isEmpty { center.removeDeliveredNotifications(withIdentifiers: old) }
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
            // Seen in the app already: no banner, and none later either.
            if let event = alert.event, claudeSeen >= event { sent.append(alert.id); continue }
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.sound) = (alert.title, alert.body, .default)
            if let session = alert.session { content.userInfo = [Self.sessionKey: session] }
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

    /// A click on a session notification opens that session in the Claude app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo[Self.sessionKey] as? String else { return }
        await MainActor.run { AppModel.shared.openFromNotification(id) }
    }
}
