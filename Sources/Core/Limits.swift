import Foundation

public struct LimitWindow: Sendable, Equatable {
    public var percent: Double?   // nil: unknown for the current window
    public var resets: Date?
    public var estimated: Bool
}

/// Plan and limit data: what Claude Code cached in ~/.claude.json, optionally overlaid with a live answer.
public struct AccountInfo: Sendable {
    public var plan: String?
    public var planPrice: Double?
    public var fetched: Date?
    public var fiveHour: (percent: Double, resets: Date?)?   // resets is nil while no window is open
    public var week: (percent: Double, resets: Date?)?

    public init() {}

    public init(json data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let account = root["oauthAccount"] as? [String: Any] {
            let tier = "\(account["userRateLimitTier"] as? String ?? "") \(account["organizationRateLimitTier"] as? String ?? "")"
            switch account["organizationType"] as? String {
            case "claude_pro": (plan, planPrice) = ("Pro", 20)
            case "claude_max" where tier.contains("20x"): (plan, planPrice) = ("Max 20x", 200)
            case "claude_max" where tier.contains("5x"): (plan, planPrice) = ("Max 5x", 100)
            case let other: plan = other
            }
        }
        guard let cache = root["cachedUsageUtilization"] as? [String: Any],
              let ms = cache["fetchedAtMs"] as? Double,
              let usage = cache["utilization"] as? [String: Any] else { return }
        apply(usage: usage, fetched: Date(timeIntervalSince1970: ms / 1000))
    }

    /// Takes over a usage answer unless what is already here is newer or the answer has no limits in it.
    public mutating func apply(usage: [String: Any], fetched date: Date) {
        func window(_ key: String) -> (Double, Date?)? {
            guard let w = usage[key] as? [String: Any], let percent = w["utilization"] as? Double else { return nil }
            let resets = (w["resets_at"] as? String).flatMap(TranscriptParser.date)
            return resets != nil || percent == 0 ? (percent, resets) : nil
        }
        apply(fiveHour: window("five_hour"), week: window("seven_day"), fetched: date)
    }

    public mutating func apply(fiveHour five: (percent: Double, resets: Date?)?, week seven: (percent: Double, resets: Date?)?, fetched date: Date) {
        guard date >= fetched ?? .distantPast, five != nil || seven != nil else { return }
        (fetched, fiveHour, week) = (date, five, seven)
    }
}

public enum Limits {
    public static let session: TimeInterval = 5 * 3600
    public static let weekLength: TimeInterval = 7 * 86400
    /// "No open window" is only believed from an answer this recent.
    static let fresh: TimeInterval = 900   // longer than the app waits between two questions

    private static func reported(_ window: (percent: Double, resets: Date?)?, _ fetched: Date?, _ now: Date) -> LimitWindow? {
        guard let window else { return nil }
        if let resets = window.resets {
            return resets > now ? LimitWindow(percent: window.percent, resets: resets, estimated: false) : nil
        }
        guard let fetched, now.timeIntervalSince(fetched) < fresh else { return nil }
        return LimitWindow(percent: window.percent, resets: nil, estimated: false)
    }

    /// When the limit fills up if use goes on at this window's average rate; nil if it resets first or it is too early to say.
    public static func fullAt(_ window: LimitWindow, length: TimeInterval, now: Date) -> Date? {
        guard let percent = window.percent, let resets = window.resets, percent >= 5, percent < 100 else { return nil }
        let elapsed = length - resets.timeIntervalSince(now)
        guard elapsed >= length / 20 else { return nil }
        let full = now + (100 - percent) * elapsed / percent
        return full < resets ? full : nil
    }

    /// Share of the window already gone (0-1); nil without a reported percent and reset.
    public static func pace(_ window: LimitWindow, length: TimeInterval, now: Date) -> Double? {
        guard window.percent != nil, let resets = window.resets, !window.estimated else { return nil }
        let left = resets.timeIntervalSince(now)
        return left > 0 && left <= length ? 1 - left / length : nil
    }

    /// Calendar days left, today included (a day counts until midnight, the reset day counts unless the reset is at midnight); at least 1.
    public static func daysLeft(until resets: Date, now: Date, calendar: Calendar = .current) -> Int {
        let resetDay = calendar.startOfDay(for: resets)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: resetDay).day! + (resets > resetDay ? 1 : 0)
        return max(1, days)
    }

    /// A window starts with the first message after the previous one ended.
    /// shortcut: only sees this Mac's Claude Code logs; claude.ai chats and other machines also open windows.
    public static func estimatedReset(activity: [Date], now: Date) -> Date? {
        var end: Date?
        for date in activity where date <= now {
            if end == nil || date >= end! { end = date + session }
        }
        return end.flatMap { $0 > now ? $0 : nil }
    }

    public static func fiveHour(_ info: AccountInfo, snapshot: Snapshot, now: Date = Date()) -> LimitWindow {
        if let window = reported(info.fiveHour, info.fetched, now) { return window }
        // Anchor on the last reset Claude Code reported, so older activity cannot skew the chain.
        let anchor = info.fiveHour.flatMap(\.resets) ?? .distantPast
        let activity = snapshot.timeline.reversed().prefix { $0.date >= max(anchor, now - 48 * 3600) }.reversed().map(\.date)
        return LimitWindow(percent: nil, resets: estimatedReset(activity: Array(activity), now: now), estimated: true)
    }

    public static func week(_ info: AccountInfo, snapshot: Snapshot, now: Date = Date()) -> LimitWindow {
        if let window = reported(info.week, info.fetched, now) { return window }
        guard var reset = [info.week.flatMap(\.resets), snapshot.weeklyReset].compactMap({ $0 }).max() else {
            return LimitWindow(percent: nil, resets: nil, estimated: true)
        }
        if reset <= now { reset += (floor(now.timeIntervalSince(reset) / weekLength) + 1) * weekLength }
        return LimitWindow(percent: nil, resets: reset, estimated: true)
    }
}

/// The share of the weekly limit that may go today, fixed at the start of the day so use during the day does not move it.
public struct DayBudget: Codable, Equatable, Sendable {
    public var day: Date          // start of the day this budget is for
    public var resets: Date       // the week it was made in
    public var start: Double?     // percent used when the day began; nil on the day the week renewed
    public var budget: Double?    // percent that may go today; nil on the day the week renewed
    public var last: Double       // latest percent seen

    /// Percent used today and what is left of the budget (negative once it is exceeded); nil without a budget.
    public func today(percent: Double) -> (used: Double, budget: Double)? {
        guard let start, let budget else { return nil }
        return (max(0, percent - start), budget)
    }

    /// shortcut: the start is the last percent seen yesterday, or the first one seen today when the app was off; upgrade by recording percents over time.
    public static func update(_ prior: DayBudget?, percent: Double, resets: Date, now: Date, calendar: Calendar = .current) -> DayBudget {
        let today = calendar.startOfDay(for: now)
        let sameWeek = prior.map { abs($0.resets.timeIntervalSince(resets)) < 3600 } ?? false
        if var prior, prior.day == today {
            // The week renewed today: no budget until tomorrow.
            if !sameWeek { return DayBudget(day: today, resets: resets, start: nil, budget: nil, last: percent) }
            prior.last = percent
            return prior
        }
        var start = percent
        var renewedToday = false
        if let prior {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
            if sameWeek, prior.day == yesterday { start = prior.last }
            if !sameWeek, calendar.isDate(prior.resets, inSameDayAs: now) { renewedToday = true }
        }
        if renewedToday { return DayBudget(day: today, resets: resets, start: nil, budget: nil, last: percent) }
        let budget = max(0, 100 - start) / Double(Limits.daysLeft(until: resets, now: now, calendar: calendar))
        return DayBudget(day: today, resets: resets, start: start, budget: budget, last: percent)
    }
}
