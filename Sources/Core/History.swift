import Foundation

/// Cost over a stretch of time (a day, a week starting on the calendar's first weekday, or a month), for browsing back.
public struct Period: Identifiable, Sendable, Equatable {
    public enum Unit: String, CaseIterable, Sendable {
        case day, week, month
        public var component: Calendar.Component { self == .day ? .day : self == .week ? .weekOfYear : .month }
    }
    public struct Share: Sendable, Equatable { public var session: String; public var cost: Double }
    public var start: Date
    public var end: Date
    public var cost: Double
    public var sessions: [Share]   // most expensive first
    public var families: [String: Double] = [:]   // cost by model family (Pricing.family)
    public var id: Date { start }
}

extension Snapshot {
    /// Every period from the first priced reply up to the one containing `now`, empty ones included, oldest first.
    public func periods(_ unit: Period.Unit, now: Date, calendar: Calendar = .current) -> [Period] {
        guard let first = timeline.first?.date,
              var interval = calendar.dateInterval(of: unit.component, for: first) else { return [] }
        var result: [Period] = []
        var index = 0
        while interval.start <= now {
            var sums: [String: Double] = [:]
            var total = 0.0
            var families: [String: Double] = [:]
            while index < timeline.count, timeline[index].date < interval.end {
                sums[timeline[index].session, default: 0] += timeline[index].cost
                total += timeline[index].cost
                families[Pricing.family(timeline[index].model), default: 0] += timeline[index].cost
                index += 1
            }
            result.append(Period(start: interval.start, end: interval.end, cost: total,
                                 sessions: sums.map { Period.Share(session: $0.key, cost: $0.value) }.sorted { $0.cost > $1.cost }, families: families))
            guard let next = calendar.dateInterval(of: unit.component, for: interval.end) else { break }
            interval = next
        }
        return result
    }
}
