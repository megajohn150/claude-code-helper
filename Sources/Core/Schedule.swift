import Foundation

/// When to send the message that opens a 5-hour window. The app only works the times out; a cloud task sends it.
public struct Schedule: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        public var on = false
        public var fromStart = true   // time is when work starts; otherwise when the first reset should come
        public var time = 15 * 60     // minutes after midnight
        public var windows: Int?      // back to back, each opened 5 h after the one before; nil is 1
        public init() {}
    }
    /// A message in the week; minute counts from Sunday 00:00.
    public struct Run: Equatable, Sendable {
        public var minute: Int
        public var weekday: Int { minute / 1440 + 1 }   // as in Calendar: 1 is Sunday
        public var time: Int { minute % 1440 }
    }

    /// A different plan for one date; the weekly days stay as they are.
    public struct Once: Codable, Equatable, Sendable {
        public var date: Date   // start of that day
        public var day: Day
        public init(date: Date, day: Day) { (self.date, self.day) = (date, day) }
    }

    public var once: Once?
    /// The last copied request had a one-off day, so the cloud tasks differ from the weekly plan.
    public var tasksFollowOnce: Bool?
    public var days: [Int: Day] = [:]   // keyed by Calendar weekday
    public var offset = 90              // minutes from the start of work to the reset
    public init() {}
    /// The saved settings; an empty schedule when there are none.
    public init(data: Data?) {
        self = data.flatMap { try? JSONDecoder().decode(Schedule.self, from: $0) } ?? Schedule()
        // Older saves had one window count for the whole week.
        struct Old: Decodable { var windows: Int }
        guard let old = data.flatMap({ try? JSONDecoder().decode(Old.self, from: $0) }) else { return }
        days = days.mapValues { var day = $0; day.windows = day.windows ?? old.windows; return day }
    }

    static let week = 7 * 1440
    /// A window seems to count from the send time rounded down to 10 minutes; a few minutes spare absorb a late start.
    static let delay = 3
    static let length = Int(Limits.session) / 60

    /// Send times of one day's plan, in minutes from that day's midnight; before it or past the next one is possible.
    private func minutes(_ day: Day) -> [Int] {
        guard day.on else { return [] }
        let reset = (day.time + (day.fromStart ? offset : 0)) / 10 * 10
        return (0..<min(4, max(1, day.windows ?? 1))).map { reset + ($0 - 1) * Self.length + Self.delay }
    }

    /// The weekly plan, without the one-off day.
    public var runs: [Run] {
        days.flatMap { weekday, day in
            minutes(day).map { Run(minute: ((weekday - 1) * 1440 + $0 + Self.week) % Self.week) }
        }
        .sorted { $0.minute < $1.minute }
    }

    /// Runs that come while the window of an earlier one is still open, so they would open nothing.
    public var collisions: [Run] {
        let runs = runs
        var end = Int.min
        var blocked: [Run] = []
        // Two passes, so a window opened late on Saturday is seen on Sunday; only the second is reported.
        for pass in 0...1 {
            for run in runs {
                let minute = run.minute + pass * Self.week
                if minute < end { if pass == 1 { blocked.append(run) } }
                else { end = minute - Self.delay + Self.length }
            }
        }
        return blocked
    }

    /// Five-field cron lines in local time; runs sharing weekdays share a line.
    public var cron: [String] {
        let byTime = Dictionary(grouping: runs, by: \.time).mapValues { $0.map { $0.weekday - 1 }.sorted() }
        let lines = Dictionary(grouping: byTime.keys, by: { "\($0 % 60) \(byTime[$0]!.map(String.init).joined(separator: ","))" })
        return lines.values.map { times in
            let sorted = times.sorted()
            let weekdays = byTime[sorted[0]]!.map(String.init).joined(separator: ",")
            return "\(sorted[0] % 60) \(sorted.map { String($0 / 60) }.joined(separator: ",")) * * \(weekdays)"
        }
        .sorted()
    }

    /// The one-off day, unless it and all its messages are past.
    public func upcoming(now: Date, calendar: Calendar = .current) -> Once? {
        once.flatMap { once in
            once.date >= calendar.startOfDay(for: now) || sends(on: once.date, once.day, calendar: calendar).contains { $0 > now }
                ? once : nil
        }
    }

    /// Call when the request has been copied.
    public mutating func copied(now: Date, calendar: Calendar = .current) {
        once = upcoming(now: now, calendar: calendar)
        tasksFollowOnce = once != nil ? true : nil
    }

    /// The one-off is over or removed but the cloud tasks still follow it.
    public func needsRestore(now: Date, calendar: Calendar = .current) -> Bool {
        tasksFollowOnce == true && upcoming(now: now, calendar: calendar) == nil
    }

    /// Text to paste into Claude, which creates or updates the cloud tasks.
    public func request(timeZone: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        let once = upcoming(now: now, calendar: calendar)
        var weekly = self
        // Cron cannot skip a date, so that weekday leaves the recurring tasks until the request is copied again.
        if let once { weekly.days[calendar.component(.weekday, from: once.date)] = nil }
        let lines = weekly.cron.enumerated().map { "- CCH window \($0.offset + 1): recurring, CRON_TZ=\(timeZone) \($0.element)" }
        let single: [String] = once.map { plan -> [String] in
            sends(on: plan.date, plan.day, calendar: calendar).filter { $0 > now }.enumerated().map { index, date -> String in
                let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let stamp = String(format: "%04d-%02d-%02d %02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!)
                return "- CCH once \(index + 1): one time only, \(stamp) \(timeZone)"
            }
        } ?? []
        let all = lines + single
        guard !all.isEmpty else {
            return "Disable every scheduled cloud task (routine) whose name starts with \"CCH \". Then list them with their state."
        }
        return """
        Set up my scheduled cloud tasks (routines) whose names start with "CCH ", so that exactly these are enabled:

        \(all.joined(separator: "\n"))

        For each: the newest Haiku model, no connectors (clear them), prompt "Reply with the single word OK. Do not use any tools."
        Keep the CRON_TZ prefix, which follows clock changes; if it is rejected, stop and tell me instead of converting to UTC.
        Update existing tasks with these names instead of making duplicates, and disable every other task whose name starts with "CCH ".
        Afterwards show each task's next run in \(timeZone) time and say if any differs from the schedule above.
        """
    }

    private func sends(on date: Date, _ day: Day, calendar: Calendar) -> [Date] {
        minutes(day).compactMap { minute in
            let shift = Int((Double(minute) / 1440).rounded(.down))
            let time = minute - shift * 1440
            guard let target = calendar.date(byAdding: .day, value: shift, to: date) else { return nil }
            return calendar.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: target)
        }
    }

    /// Actual send times from about two days before to eight days after, with the reset each should lead to.
    public func occurrences(around now: Date, calendar: Calendar = .current) -> [(sent: Date, reset: Date)] {
        let today = calendar.startOfDay(for: now)
        return (-3...9).flatMap { shift -> [Date] in
            guard let date = calendar.date(byAdding: .day, value: shift, to: today) else { return [] }
            let special = once.flatMap { calendar.isDate($0.date, inSameDayAs: date) ? $0.day : nil }
            guard let day = special ?? days[calendar.component(.weekday, from: date)] else { return [] }
            return sends(on: date, day, calendar: calendar)
        }
        .sorted()
        .map { ($0, $0 - Double(Self.delay * 60) + Limits.session) }
    }

    /// Of the one-off day's send times, those that fall inside an earlier window.
    public func blockedOnce(now: Date, calendar: Calendar = .current) -> [Date] {
        guard let once = upcoming(now: now, calendar: calendar) else { return [] }
        let own = Set(sends(on: once.date, once.day, calendar: calendar))
        let all = occurrences(around: now, calendar: calendar)
        let opening = Set(opening(all).map(\.sent))
        return all.map(\.sent).filter { own.contains($0) && !opening.contains($0) }
    }

    /// Without the messages that fall inside an earlier window.
    private func opening(_ all: [(sent: Date, reset: Date)]) -> [(sent: Date, reset: Date)] {
        var end = Date.distantPast
        return all.filter { item in
            guard item.sent >= end else { return false }
            end = item.reset
            return true
        }
    }

    public func onceSends(now: Date, calendar: Calendar = .current) -> [Date] {
        upcoming(now: now, calendar: calendar).map { sends(on: $0.date, $0.day, calendar: calendar) } ?? []
    }

    /// Once a day until the request is copied again.
    public func restoreReminder(now: Date, calendar: Calendar = .current) -> Alert? {
        guard needsRestore(now: now, calendar: calendar) else { return nil }
        return Alert(id: "restore-\(Int(calendar.startOfDay(for: now).timeIntervalSince1970))", title: "Put the weekly schedule back",
                     body: "The cloud tasks still follow a one-off day. Copy the request on the Schedule page into Claude again.")
    }

    /// A reported (not estimated) window that does not match a message due at least 15 minutes ago.
    public func missed(_ window: LimitWindow, now: Date, calendar: Calendar = .current) -> Alert? {
        guard !window.estimated,
              let due = opening(occurrences(around: now, calendar: calendar)).last(where: { $0.sent + 900 <= now && now < $0.reset })
        else { return nil }
        if let resets = window.resets, abs(resets.timeIntervalSince(due.reset)) <= 900 { return nil }
        return Alert(id: "missed-\(Int(due.sent.timeIntervalSince1970))", title: "Scheduled window did not open",
                     body: window.resets == nil ? "No window is open. Check the cloud task."
                        : "The open window is not the scheduled one. It was already open, or the cloud task did not run.")
    }
}
