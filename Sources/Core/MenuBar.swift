import Foundation

/// What the menu bar item shows: which figures, in which order, how detailed, and the space around them.
public struct MenuBarConfig: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case fiveHourPercent, fiveHourReset, weekPercent, weekReset, weekToday
        case todayCost, monthCost, windowCost, weekCost
        case sessionCost, context, activity

        /// What a click on the figure opens: the limit, the costs, the context or the live sessions.
        public enum Topic: Sendable { case fiveHour, week, cost, session, context, activity }
        public var topic: Topic {
            switch self {
            case .fiveHourPercent, .fiveHourReset: .fiveHour
            case .weekPercent, .weekReset, .weekToday: .week
            case .todayCost, .monthCost, .windowCost, .weekCost: .cost
            case .sessionCost: .session
            case .context: .context
            case .activity: .activity
            }
        }

        public var title: String {
            switch self {
            case .fiveHourPercent: "5-hour limit used"
            case .fiveHourReset: "5-hour limit resets in"
            case .weekPercent: "Weekly limit used"
            case .weekReset: "Weekly limit resets in"
            case .weekToday: "Today's share of the weekly limit used"
            case .todayCost: "Cost today"
            case .monthCost: "Cost this month"
            case .windowCost: "Cost in this 5-hour window"
            case .weekCost: "Cost this week"
            case .sessionCost: "Latest session cost"
            case .context: "Latest session context"
            case .activity: "Sessions working or waiting"
            }
        }
    }
    /// Room taken: short, as the figure alone, or with words around it.
    public enum Detail: String, Codable, CaseIterable, Sendable { case short, normal, full }
    public enum Icon: String, Codable, CaseIterable, Sendable {
        case none, gauge, bolt, claude, ring   // claude and ring are drawn by the app, so they have no symbol
        public var symbol: String? {
            switch self {
            case .gauge: "gauge.with.needle"
            case .bolt: "bolt.fill"
            case .none, .claude, .ring: nil
            }
        }
        // "sparkle" was an icon of an earlier build; it became .claude, and an unknown name must not drop the whole saved bar.
        public init(from decoder: Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            self = name == "sparkle" ? .claude : Icon(rawValue: name) ?? .gauge
        }
    }
    public enum Separator: String, Codable, CaseIterable, Sendable {
        case dot, bar, slash, space
        var text: String {
            switch self { case .dot: " · "; case .bar: " | "; case .slash: " / "; case .space: "  " }
        }
        /// The mark drawn after a figure that another follows; none for plain space.
        public var mark: String? {
            switch self { case .dot: "·"; case .bar: "|"; case .slash: "/"; case .space: nil }
        }
    }
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var kind: Kind
        public var on: Bool
        public var detail: Detail
        public var id: Kind { kind }
        public init(_ kind: Kind, on: Bool = false, detail: Detail = .normal) { (self.kind, self.on, self.detail) = (kind, on, detail) }
    }

    public var items: [Item]
    public var icon: Icon
    public var separator: Separator
    public var left: Int    // points of room before the first element
    public var right: Int   // points of room after the last
    public static let maxMargin = 24

    public init(items: [Item], icon: Icon = .gauge, separator: Separator = .dot, left: Int = 0, right: Int = 0) {
        (self.items, self.icon, self.separator, self.left, self.right) = (items, icon, separator, left, right)
        normalize()
    }

    /// What the three switches of the first version showed, so nobody's bar changes on update.
    public static func legacy(percent: Bool, countdown: Bool, cost: Bool) -> MenuBarConfig {
        MenuBarConfig(items: [Item(.fiveHourPercent, on: percent, detail: .short), Item(.fiveHourReset, on: countdown),
                              Item(.todayCost, on: cost)])
    }

    /// What the floating window shows until the user chooses: the limits, today's cost and the context, each with its own label.
    public static var floatingDefault: MenuBarConfig {
        let on: Set<Kind> = [.fiveHourPercent, .fiveHourReset, .weekPercent, .todayCost, .context]
        return MenuBarConfig(items: Kind.allCases.map { Item($0, on: on.contains($0), detail: .full) })
    }

    /// Every kind exactly once (a later version may add kinds), margins in range.
    public mutating func normalize() {
        var seen = Set<Kind>()
        items = items.filter { seen.insert($0.kind).inserted }
        items += Kind.allCases.filter { !seen.contains($0) }.map { Item($0) }
        (left, right) = (min(max(left, 0), Self.maxMargin), min(max(right, 0), Self.maxMargin))
    }

    public mutating func set(_ kind: Kind, _ change: (inout Item) -> Void) {
        if let i = items.firstIndex(where: { $0.kind == kind }) { change(&items[i]) }
    }

    public mutating func move(_ kind: Kind, by offset: Int) {
        guard let from = items.firstIndex(where: { $0.kind == kind }), items.indices.contains(from + offset) else { return }
        items.insert(items.remove(at: from), at: from + offset)
    }
}

/// The figures a title is made from.
/// The 5-hour use drawn as a ring turns red from here.
public let ringRedPercent = 85.0

public struct MenuBarData: Sendable {
    public var fiveHour, week: LimitWindow
    public var today, month, window, weekCost: Double
    public var latest: Session?
    public var working, waiting: Int
    public var now: Date
    public var day: (used: Double, budget: Double)?   // today's share of the weekly limit, when known
    public init(fiveHour: LimitWindow, week: LimitWindow, today: Double, month: Double, window: Double, weekCost: Double,
                latest: Session?, working: Int, waiting: Int, now: Date,
                day: (used: Double, budget: Double)? = nil) {
        (self.fiveHour, self.week, self.today, self.month, self.window, self.weekCost) = (fiveHour, week, today, month, window, weekCost)
        (self.latest, self.working, self.waiting, self.now, self.day) = (latest, working, waiting, now, day)
    }
}

extension MenuBarConfig {
    /// The shown elements as text; items with nothing to show (no reset time known, no session yet) are left out.
    public func shown(_ data: MenuBarData) -> [(kind: Kind, text: String)] {
        items.filter(\.on).compactMap { item in text(item, data).map { (item.kind, $0) } }
    }

    public func parts(_ data: MenuBarData) -> [String] { shown(data).map(\.text) }

    public func title(_ data: MenuBarData) -> String { parts(data).joined(separator: separator.text) }

    private func text(_ item: Item, _ d: MenuBarData) -> String? {
        let detail = item.detail
        func percent(_ window: LimitWindow, _ names: [String]) -> String {
            let value = window.percent.map { "\(Int($0))%" } ?? "–%"
            return detail == .short ? value : detail == .normal ? "\(names[0]) \(value)" : "\(names[1]) \(value) used"
        }
        func reset(_ window: LimitWindow, _ name: String, clock: Bool) -> String? {
            guard let resets = window.resets else { return nil }
            let left = resets.timeIntervalSince(d.now)
            let mark = window.estimated ? "~" : ""
            switch detail {
            case .short: return mark + Format.shortDuration(left)
            case .normal: return mark + Format.duration(left)
            case .full: return "\(name) resets in \(mark)\(Format.duration(left))" + (clock ? " (\(Format.clock(resets)))" : "")
            }
        }
        func money(_ value: Double, _ name: String) -> String {
            detail == .short ? Format.shortMoney(value) : detail == .normal ? Format.money(value) : "\(name) \(Format.money(value))"
        }
        switch item.kind {
        case .fiveHourPercent: return percent(d.fiveHour, ["5h", "5-hour"])
        case .weekPercent: return percent(d.week, ["Wk", "Week"])
        case .weekToday:
            guard let day = d.day else { return nil }
            let value = "\(Int(day.used.rounded()))/\(Int(day.budget.rounded()))%"
            return detail == .short ? value : detail == .normal ? "Day \(value)" : "Today \(value) of the weekly limit"
        case .fiveHourReset: return reset(d.fiveHour, "5-hour limit", clock: true)
        case .weekReset: return reset(d.week, "Week", clock: false)
        case .todayCost: return money(d.today, "Today")
        case .monthCost: return money(d.month, "Month")
        case .windowCost: return money(d.window, "This window")
        case .weekCost: return money(d.weekCost, "Week")
        case .sessionCost: return d.latest.map { money($0.cost, "Session") }
        case .context:
            guard let session = d.latest else { return nil }
            let size = Format.tokens(session.context)
            return detail == .short ? size : detail == .normal ? "ctx \(size)" : "Context \(size) tokens"
        case .activity:
            switch detail {
            case .short: return d.working + d.waiting == 0 ? "○" : "●\(d.working + d.waiting)"
            case .normal: return d.working > 0 ? "\(d.working) working" : d.waiting > 0 ? "\(d.waiting) waiting" : "idle"
            case .full:
                let bits = [d.working > 0 ? "\(d.working) working" : nil, d.waiting > 0 ? "\(d.waiting) waiting" : nil].compactMap { $0 }
                return bits.isEmpty ? "no session working" : bits.joined(separator: ", ")
            }
        }
    }
}
