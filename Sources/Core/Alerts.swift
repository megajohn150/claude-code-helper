import Foundation

public struct Alert: Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public var at: Date?   // nil: now, and only once per id; otherwise scheduled, a newer one with the same id replaces it
    public var event: Date? // when the session stopped for the user: dropped if the user looked at the Claude app since
    public var session: String? // a click on the notification opens this session
}

/// Which notifications the current data calls for. Delivery and "already sent" live in the app.
public enum Alerts {
    public struct Switches: Sendable {
        public var session, cache, limits, waiting, ready: Bool
        public var sessionCost: Double
        public var sessionContext: Int
        public init(session: Bool, cache: Bool, limits: Bool, waiting: Bool, sessionCost: Double, sessionContext: Int, ready: Bool = false) {
            (self.session, self.cache, self.limits, self.waiting, self.ready, self.sessionCost, self.sessionContext)
                = (session, cache, limits, waiting, ready, sessionCost, sessionContext)
        }
    }
    static let cacheContext = 50_000          // smaller sessions are cheap to rebuild
    static let cacheWarning: TimeInterval = 300
    static let lowPercent = 80.0
    static let waitingDelay: TimeInterval = 120 // an answer given at once needs no reminder
    static let readyWindow: TimeInterval = 300  // a finished answer older than this (app was closed, Mac asleep) is not news

    public static func due(_ snapshot: Snapshot, fiveHour: LimitWindow, week: LimitWindow, switches: Switches, now: Date) -> [Alert] {
        var alerts: [Alert] = []
        // Only sessions in use, so switching this on does not report the whole history.
        for session in snapshot.sessions where now.timeIntervalSince(session.end) < 3600 {
            // shortcut: permission prompts leave no trace in the log, and a turn that ends while background work runs counts too.
            if let since = session.waitingSince {
                let stamp = Int(since.timeIntervalSince1970)
                if switches.waiting, session.asking, now.timeIntervalSince(since) >= waitingDelay {
                    alerts.append(Alert(id: "waiting-\(session.id)-\(stamp)", title: "Session is waiting for you", body: session.title, event: since, session: session.id))
                }
                if switches.ready, !session.asking, now.timeIntervalSince(since) < readyWindow {
                    alerts.append(Alert(id: "ready-\(session.id)-\(stamp)", title: "Answer is ready", body: session.title, event: since, session: session.id))
                }
            }
            if switches.session && session.cost >= switches.sessionCost {
                alerts.append(Alert(id: "cost-\(Int(switches.sessionCost))-\(session.id)", title: "Expensive session",
                                    body: "\(session.title): \(String(format: "$%.2f", session.cost)) at API prices. A fresh session is cheaper.", session: session.id))
            }
            if switches.session && session.context >= switches.sessionContext {
                alerts.append(Alert(id: "context-\(switches.sessionContext)-\(session.id)", title: "Long session",
                                    body: "\(session.title): every message now carries \(session.context / 1000)k tokens. Consider a fresh session.", session: session.id))
            }
            if switches.cache, session.context >= cacheContext, let expires = session.cacheExpires, expires - cacheWarning > now {
                alerts.append(Alert(id: "cache-\(session.id)", title: "Prompt cache expires in 5 minutes",
                                    body: "\(session.title): reply before then, or the next message costs much more.", at: expires - cacheWarning, session: session.id))
            }
        }
        for (key, name, window) in [("5h", "5-hour", fiveHour), ("week", "Weekly", week)] {
            guard switches.limits, let percent = window.percent, percent >= lowPercent, let resets = window.resets, resets > now else { continue }
            // Resets fall on round times; rounding keeps the id stable if the reported second wobbles.
            let id = "\(key)-\(Int((resets.timeIntervalSince1970 / 600).rounded()))"
            alerts.append(Alert(id: "low-\(id)", title: "\(name) limit running low", body: "\(Int(percent))% used."))
            alerts.append(Alert(id: "renewed-\(key)", title: "\(name) limit renewed", body: "You can use it again.", at: resets))
        }
        return alerts
    }
}
