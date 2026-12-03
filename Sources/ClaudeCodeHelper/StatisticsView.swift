import Charts
import Core
import SwiftUI

struct StatisticsView: View {
    enum Scope: String { case all, project, session }
    enum Range: String { case all, week, month30, thisMonth }
    @EnvironmentObject var model: AppModel
    @State private var scope = Scope.all
    @State private var range = Range.all
    @State private var picked: String? // nil: follow the session working now
    @State private var pickedProject: String? // nil: the project worked in most recently
    @State private var usageTab = "Plugins"
    @State private var hourHover: Double?
    @State private var contextHover: Double?
    @AppStorage("statisticsTab") private var tab = "Cost"

    private var one: Bool { scope == .session }

    /// Hovering a chart rebuilds the body; the numbers only change with new data, another scope or the clock tick of a refresh.
    private final class Cache {
        private var key: [String?] = []
        private var value: Statistics?
        func statistics(_ snapshot: Snapshot, session: String?, project: String?, since: Date?, now: Date) -> Statistics {
            let wanted = [session, project, since.map { "\($0.timeIntervalSince1970)" }, "\(now.timeIntervalSince1970)",
                          "\(snapshot.timeline.count)", "\(snapshot.sessions.count)", "\(snapshot.totalCost)"]
            if let value, key == wanted { return value }
            let fresh = snapshot.statistics(session: session, project: project, since: since, now: now)
            (key, value) = (wanted, fresh)
            return fresh
        }
    }
    @State private var cache = Cache()

    private var current: Session? {
        let sessions = model.snapshot.sessions
        return sessions.first { $0.id == picked } ?? sessions.first { $0.state(now: model.now) == .working } ?? sessions.first
    }

    private var project: Project? {
        let projects = model.snapshot.projects
        return projects.first { $0.id == pickedProject } ?? projects.max { $0.last < $1.last }
    }

    private var since: Date? {
        switch range {
        case .all: nil
        case .week: model.now - 7 * 86400
        case .month30: model.now - 30 * 86400
        case .thisMonth: Calendar.current.dateInterval(of: .month, for: model.now)?.start
        }
    }

    var body: some View {
        let session = one ? current : nil
        let folder = scope == .project ? project?.id : nil
        let narrowed = session != nil || folder != nil || since != nil
        let s = cache.statistics(model.snapshot, session: session?.id, project: folder, since: since, now: model.now)
        let tabs = (narrowed ? [] : ["This week"]) + ["Cost", "Context"] + (session == nil ? ["Activity"] : []) + ["Tools", "Files"]
        Page(title: "Statistics") {
            Segments(label: "Scope", selection: $scope, options: [(.all, "All"), (.project, "One project"), (.session, "One session")]).frame(maxWidth: 420)
            if scope == .project {
                Dropdown(label: "Project", selection: $pickedProject, allTitle: "Current: the one worked in most recently",
                         options: model.snapshot.projects.sorted { $0.last > $1.last }.map { ($0.id, $0.name) }, width: 420)
            }
            if one {
                Dropdown(label: "Session", selection: $picked, allTitle: "Current: the one working now, or the latest",
                         options: model.snapshot.sessions.map { ($0.id, "\(Format.date($0.end)) · \($0.title)") }, width: 420)
                if let session {
                    Text("\(session.title) · \((session.project as NSString).lastPathComponent)").font(Theme.cardTitle).lineLimit(2)
                }
            }
            if !one {
                Segments(label: "Period", selection: $range,
                         options: [(.all, "All time"), (.week, "Last 7 days"), (.month30, "Last 30 days"), (.thisMonth, "This month")]).frame(maxWidth: 520)
            }
            if model.snapshot.sessions.isEmpty {
                Text("No history found yet.").foregroundStyle(Theme.secondary)
            } else {
                note("Only this Mac's logs, at API prices. Models without a known price are left out."
                     + (since != nil ? " With a period chosen, tools and files cover the whole of every session that was active in it." : ""))
                totals(s)
                Segments(label: "Section", selection: Binding(get: { tabs.contains(tab) ? tab : "Cost" }, set: { tab = $0 }),
                         options: tabs.map { ($0, $0) })
                switch tabs.contains(tab) ? tab : "Cost" {
                case "This week": ReportPanel()
                case "Context": context(s, session)
                case "Activity": activity(s)
                case "Tools": usage(s)
                case "Files": files(s, session != nil)
                default:
                    models(s)
                    messages(s)
                    if since == nil { trends(s, narrowed) }
                    windows(s, narrowed)
                    opus(s)
                }
            }
        }
    }

    private func totals(_ s: Statistics) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                stat("Cost", Format.money(s.cost))
                stat("Working time", Format.duration(s.worked))
                stat("Messages", "\(s.messages)")
                stat("Average message", Format.money(s.messages > 0 ? s.cost / Double(s.messages) : 0))
            }
            .fixedSize(horizontal: false, vertical: true)
            if !one {
                HStack(spacing: 12) {
                    stat("Sessions", "\(s.sessions)")
                    stat("Active days", "\(s.days)")
                    stat("Projects", "\(s.projects)")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            note("Working time adds up the pauses of up to 10 minutes between a prompt and the replies to it. Sessions running side by side count separately.")
        }
    }

    private func models(_ s: Statistics) -> some View {
        card("Cost and tokens by model") {
            ForEach(s.models, id: \.model) { entry in
                HStack(spacing: 6) { ModelDot(family: Pricing.family(entry.model)); line(Pricing.displayName(entry.model), Format.money(entry.cost)) }
                Bar(fraction: s.cost > 0 ? entry.cost / s.cost : 0, color: Theme.modelColor(forModel: entry.model), warns: false).accessibilityHidden(true)
                detail(tokens(entry.tokens))
            }
            if s.models.count > 1 {
                detail("Together: " + tokens(s.models.reduce(into: Tokens()) { $0.add($1.tokens) }))
            }
            Text("Who spent it").font(Theme.subtitle).padding(.top, 6)
            ForEach([("Main conversation", s.cost - s.subagentCost - s.advisorCost), ("Subagents", s.subagentCost), ("Advisor", s.advisorCost)], id: \.0) { name, cost in
                line(name, "\(Format.money(cost)) · \(percent(cost, s.cost))")
                share(cost, s.cost)
            }
        }
    }

    private func tokens(_ t: Tokens) -> String {
        "input \(Format.tokens(t.input)) · output \(Format.tokens(t.output)) · cache read \(Format.tokens(t.cacheRead)) · cache write \(Format.tokens(t.write5m + t.write1h))"
    }

    private func messages(_ s: Statistics) -> some View {
        card("Most expensive messages") {
            ForEach(s.dearest, id: \.message.id) { item in
                line(item.message.text ?? "(no typed message)", Format.money(item.message.cost))
                detail("\(Format.date(item.message.date)) · \(item.session.title) · context \(Format.tokens(item.message.context))")
            }
        }
    }

    private func trends(_ s: Statistics, _ single: Bool) -> some View {
        card("Trends") {
            trend("Last 7 days", "the 7 before", s.week, s.allWeek, single)
            trend("This month", "the same part of last month", s.month, s.allMonth, single)
            line("Whole of last month", Format.money(s.previousMonth))
        }
    }

    @ViewBuilder private func trend(_ title: String, _ before: String, _ mine: Statistics.Trend, _ all: Statistics.Trend, _ single: Bool) -> some View {
        line(title, Format.money(mine.now))
        if single {
            detail("\(percent(mine.now, all.now)) of everything in that period · \(Format.money(mine.before)) in \(before)")
        } else {
            let change = mine.before > 0 ? String(format: " (%+.0f%%)", (mine.now / mine.before - 1) * 100) : ""
            detail("\(before): \(Format.money(mine.before))\(change)")
        }
    }

    private func windows(_ s: Statistics, _ single: Bool) -> some View {
        let titles = Dictionary(model.snapshot.sessions.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        return card("5-hour windows, newest first") {
            detail("Approximate: windows are rebuilt from this Mac's logs and measured by cost, not by your plan's limit.")
            ForEach(s.windows.prefix(8), id: \.start) { window in
                line(Format.date(window.start), single ? "\(Format.money(window.cost)) of \(Format.money(window.total)) · \(percent(window.cost, window.total))" : Format.money(window.total))
                if single { share(window.cost, window.total) }
                detail(window.models.sorted { $0.value > $1.value }.map { "\(Pricing.displayName($0.key)) \(percent($0.value, window.cost))" }.joined(separator: " · "))
                if !single {
                    ForEach(window.sessions.sorted { $0.value > $1.value }.prefix(3), id: \.key) { id, cost in
                        detail("\(percent(cost, window.cost))  \(titles[id] ?? id)")
                    }
                }
            }
            if s.windows.count > 8 { detail("and \(s.windows.count - 8) older ones") }
        }
    }

    @ViewBuilder private func opus(_ s: Statistics) -> some View {
        if s.opusCost > 0 {
            card("Opus compared with cheaper models") {
                line("Opus, as used", Format.money(s.opusCost))
                share(1, 1)
                line("Same tokens on Sonnet", Format.money(s.opusOnSonnet))
                share(s.opusOnSonnet, s.opusCost)
                line("Same tokens on Haiku", Format.money(s.opusOnHaiku))
                share(s.opusOnHaiku, s.opusCost)
                detail("An upper bound on the saving: a cheaper model may need more turns, or not manage the hardest work.")
            }
        }
    }

    private func context(_ s: Statistics, _ session: Session?) -> some View {
        card("Context size") {
            line("At the first reply\(session == nil ? ", average" : "")", Format.tokens(s.startContext))
            line("Average per reply", Format.tokens(s.averageContext))
            line("Largest", Format.tokens(s.peakContext))
            if let session {
                let points = Array(session.messages.filter { $0.context > 0 }.enumerated())
                Text("Growth, message by message").font(Theme.subtitle).padding(.top, 6)
                Chart(points, id: \.offset) { index, message in
                    LineMark(x: .value("Message", index + 1), y: .value("Context", message.context))
                    PointMark(x: .value("Message", index + 1), y: .value("Context", message.context))
                        .symbolSize(18)
                        .accessibilityValue("\(Format.tokens(message.context)), \(Format.money(message.cost))")
                    if index + 1 == Int((contextHover ?? -9).rounded()) {
                        RuleMark(x: .value("Message", index + 1)).lineStyle(StrokeStyle(lineWidth: 0))
                            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                                ChartTag(text: "#\(index + 1) · \(Format.tokens(message.context)) · \(Format.money(message.cost))")
                            }
                    }
                }
                .chartOverlay { proxy in ChartHoverLayer(proxy: proxy, hovered: $contextHover) }
                .foregroundStyle(Theme.accent)
                .chartXScale(domain: 1...max(points.count, 2))
                .chartXAxis { axis { "\($0)" } }
                .chartYAxis { axis { Format.tokens($0) } }
                .frame(height: 160)
            }
            Text("Where messages became expensive").font(Theme.subtitle).padding(.top, 6)
            let top = s.buckets.map { $0.messages > 0 ? $0.cost / Double($0.messages) : 0 }.max() ?? 0
            ForEach(s.buckets.filter { $0.messages > 0 }, id: \.label) { bucket in
                let average = bucket.cost / Double(bucket.messages)
                line("Context \(bucket.label)", "\(Format.money(average)) per message · \(bucket.messages)")
                share(average, top)
            }
        }
    }

    private func axis(_ label: @escaping (Int) -> String) -> some AxisContent {
        AxisMarks { value in
            AxisGridLine().foregroundStyle(Theme.border)
            AxisValueLabel { Text(label(value.as(Int.self) ?? 0)).foregroundStyle(Theme.secondary).font(Theme.mono(10)) }
        }
    }

    @ViewBuilder private func activity(_ s: Statistics) -> some View {
        card("Activity by hour, by cost") {
            Chart(Array(s.hours.enumerated()), id: \.offset) { hour, cost in
                BarMark(x: .value("Hour", hour), y: .value("USD", cost), width: .fixed(16))
                    .foregroundStyle(Theme.accent)
                if hour == Int((hourHover ?? -9).rounded()) {
                    RuleMark(x: .value("Hour", hour)).lineStyle(StrokeStyle(lineWidth: 0))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            ChartTag(text: "\(hour):00 · \(Format.money(cost))")
                        }
                }
            }
            .chartOverlay { proxy in ChartHoverLayer(proxy: proxy, hovered: $hourHover) }
            .chartXScale(domain: -1...24)
            .chartXAxis { axis { "\($0)" } }
            .chartYAxis { axis { Format.compactMoney(Double($0)) } }
            .frame(height: 140)
        }
        card("Hour by weekday, by cost") {
            let top = s.weekMap.flatMap { $0 }.max() ?? 0
            let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            ForEach(0..<7, id: \.self) { day in
                HStack(spacing: 2) {
                    Text(names[day]).font(Theme.mono(10)).foregroundStyle(Theme.secondary).frame(width: 30, alignment: .leading)
                    ForEach(0..<24, id: \.self) { hour in
                        let cost = s.weekMap[day][hour]
                        RoundedRectangle(cornerRadius: 3)
                            .fill(cost > 0 ? Theme.accent.opacity(0.2 + 0.8 * (cost / top).squareRoot()) : Theme.border.opacity(0.5))
                            .frame(maxWidth: .infinity).frame(height: 16)
                            .help("\(names[day]) \(hour):00 · \(Format.money(cost))")
                            .accessibilityHidden(cost == 0)
                            .accessibilityLabel("\(names[day]) \(hour):00, \(Format.money(cost))")
                    }
                }
            }
            HStack(spacing: 2) {
                Color.clear.frame(width: 30, height: 1)
                ForEach([0, 6, 12, 18], id: \.self) { Text("\($0):00").font(Theme.mono(10)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    private func usage(_ s: Statistics) -> some View {
        card("Plugins, skills, connectors and tools") {
            Segments(label: "Kind", selection: $usageTab, options: s.usage.map { ($0.title, $0.title) })
            if let group = s.usage.first(where: { $0.title == usageTab }) {
                detail("\(group.available) available · \(group.used.count) used · \(group.used.reduce(0) { $0 + $1.count }) recorded uses")
                ForEach(group.used, id: \.name) { item in
                    line(item.name, item.count > 0 ? "\(item.count)×" : "used")
                }
                if !group.unused.isEmpty {
                    Expandable(detail: group.unused.joined(separator: "\n")) { Text("Never used (\(group.unused.count))") }
                        .id(usageTab)
                }
                if group.title == "Plugins" { detail("Counts skill, agent and connector tool calls. A plugin that works through hooks can show no use.") }
            }
            missing(s)
        }
    }

    private func files(_ s: Statistics, _ single: Bool) -> some View {
        card("Files changed") {
            detail("Approximate: edits made with the file tools, attempts included, not changes made by commands. A message's cost is split between the files it changed.")
            if s.files.isEmpty {
                Text("No file changes recorded.").foregroundStyle(Theme.secondary)
            } else {
                line("\(s.files.count) files in \(s.edited.count) \(s.edited.count == 1 ? "session" : "sessions")",
                     Format.money(s.edited.reduce(0) { $0 + $1.cost }))
                detail("The amount is the cost of the messages that changed files.")
                if !single {
                    Text("By session").font(Theme.subtitle).padding(.top, 6)
                    ForEach(s.edited.prefix(8), id: \.session.id) { item in
                        line(item.session.title, "\(item.files) files · \(Format.money(item.cost))")
                    }
                }
                Text("Most expensive files").font(Theme.subtitle).padding(.top, 6)
                ForEach(s.files.prefix(single ? 25 : 10), id: \.path) { file in
                    line(file.path.split(separator: "/").suffix(2).joined(separator: "/"), "\(file.edits)× · \(Format.money(file.cost))")
                        .help(file.path)
                }
            }
            missing(s)
        }
    }

    @ViewBuilder private func missing(_ s: Statistics) -> some View {
        if s.missingCalls > 0 {
            detail(one ? "This session's log is gone, so its tool calls and file changes are unknown."
                   : "\(s.missingCalls) older sessions have no log left, so their tool calls and file changes are missing.")
        }
    }

    // MARK: Parts

    private func card(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        Card {
            Text(title).font(Theme.cardTitle).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        Card {
            Text(title).font(Theme.subtitle)
            Text(value).font(Theme.mono(20, .semibold)).minimumScaleFactor(0.6).lineLimit(1)
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(value).font(Theme.mono(12, .semibold)).lineLimit(1).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func share(_ part: Double, _ whole: Double) -> some View {
        Bar(fraction: whole > 0 ? part / whole : 0, warns: false).accessibilityHidden(true)
    }

    private func percent(_ part: Double, _ whole: Double) -> String {
        let value = whole > 0 ? part / whole * 100 : 0
        return value > 0 && value < 1 ? "<1%" : "\(Int(value.rounded()))%"
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(Theme.caption).foregroundStyle(Theme.secondary).lineLimit(3)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.callout).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}
