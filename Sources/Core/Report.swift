import Foundation

/// The last seven days compared with the seven before.
public struct Report: Sendable {
    public var cost = 0.0
    public var previous = 0.0
    public var onSonnet = 0.0
    public var byModel: [(model: String, cost: Double)] = []
    public var sessions: [(session: Session, cost: Double)] = []   // dearest first, cost within the period
}

public struct Records: Sendable {
    public var day: (day: Date, cost: Double)?
    public var session: Session?
    public var message: (session: Session, message: Message)?
}

extension Snapshot {
    public func report(now: Date) -> Report {
        let since = now - Limits.weekLength
        var report = Report()
        var models: [String: Double] = [:]
        for entry in timeline.reversed().prefix(while: { $0.date >= since - Limits.weekLength }) {
            guard entry.date >= since else { report.previous += entry.cost; continue }
            report.cost += entry.cost
            report.onSonnet += entry.onSonnet
            models[entry.model, default: 0] += entry.cost
        }
        report.byModel = models.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
        // shortcut: a message counts from its prompt time, so one straddling the start is left out of its session's sum.
        let spent: [(session: Session, cost: Double)] = sessions.filter { $0.end >= since }.map { session in
            let recent = session.messages.filter { $0.date >= since }
            return (session, recent.reduce(0.0) { $0 + $1.cost })
        }
        report.sessions = Array(spent.filter { $0.cost > 0 }.sorted { $0.cost > $1.cost }.prefix(5))
        return report
    }

    public func records(calendar: Calendar = .current) -> Records {
        var days: [Date: Double] = [:]
        for entry in timeline { days[calendar.startOfDay(for: entry.date), default: 0] += entry.cost }
        let dearest = sessions.compactMap { s in s.messages.max { $0.cost < $1.cost }.map { (s, $0) } }.max { $0.1.cost < $1.1.cost }
        return Records(day: days.max { $0.value < $1.value }.map { ($0.key, $0.value) },
                       session: sessions.max { $0.cost < $1.cost }, message: dearest)
    }
}
