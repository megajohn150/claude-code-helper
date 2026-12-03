import Foundation

/// Short advice for the top of the Overview, most urgent first. Empty when there is nothing to say.
public enum Tips {
    public static func now(_ snapshot: Snapshot, fiveHour: LimitWindow, week: LimitWindow, now: Date, limit: Int = 3) -> [String] {
        var tips: [String] = []
        for session in snapshot.sessions where now.timeIntervalSince(session.end) < 3600 {
            if session.context >= Alerts.cacheContext, let expires = session.cacheExpires, expires > now, expires.timeIntervalSince(now) <= Alerts.cacheWarning {
                tips.append("The prompt cache of \"\(session.title)\" expires in \(Format.duration(expires.timeIntervalSince(now))). Reply before then, or the next message costs much more.")
            }
        }
        for (name, window) in [("5-hour", fiveHour), ("Weekly", week)] {
            if let percent = window.percent, percent >= Alerts.lowPercent, let resets = window.resets, resets > now {
                tips.append("\(name) limit is \(Int(percent))% used; it resets in \(Format.duration(resets.timeIntervalSince(now))).")
            }
        }
        if let plugin = snapshot.unusedPlugins(limit: 1).first {
            tips.append("Plugin \(plugin.name) was never used but adds about \(Format.tokens(plugin.tokens)) tokens to every session. See the Toolbox.")
        }
        return Array(tips.prefix(limit))
    }
}
