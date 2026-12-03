import Core
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview, statistics, projects, sessions, schedule, toolbox, settings   // sidebar order, also ⌘1-⌘9
    var id: String { rawValue }
    /// Sidebar heading above the first page of each group; Settings is pinned at the bottom and has none.
    var group: String? {
        switch self {
        case .overview: "Monitor"
        case .projects: "Work"
        case .schedule: "Plan"
        case .toolbox: "Setup"
        default: nil
        }
    }
    var title: String {
        switch self {
        case .overview: "Overview"
        case .statistics: "Statistics"
        case .schedule: "Schedule"
        case .projects: "Projects"
        case .sessions: "Sessions"
        case .toolbox: "Toolbox"
        case .settings: "Settings"
        }
    }
    var icon: String {
        switch self {
        case .overview: "gauge.with.needle"
        case .statistics: "chart.xyaxis.line"
        case .schedule: "calendar"
        case .projects: "folder"
        case .sessions: "bubble.left.and.bubble.right"
        case .toolbox: "puzzlepiece.extension"
        case .settings: "gearshape"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Keys.liveLimits) private var liveLimits = false
    @AppStorage(Keys.keepAwake) private var keepAwake = false
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Keys.textSize) private var textSize = "normal"
    @AppStorage(Keys.density) private var density = "comfortable"
    @State private var section = Section.overview
    @State private var project: String?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Theme.border).frame(width: 1)
            Group {
                if model.loading {
                    VStack(spacing: 14) {
                        ProgressView { Text("Reading your Claude Code history…") }.progressViewStyle(SpinnerStyle())
                        if let progress = model.loadProgress, progress.total > 0 {
                            Bar(fraction: Double(progress.done) / Double(progress.total), warns: false).frame(width: 260)
                            Text("Reading \(min(progress.done, progress.total).formatted(.number.locale(Format.locale))) of \(progress.total.formatted(.number.locale(Format.locale))) files")
                                .font(Theme.mono(12)).foregroundStyle(Theme.secondary)
                        }
                    }
                } else {
                    switch section {
                    case .overview: OverviewView()
                    case .statistics: StatisticsView()
                    case .schedule: ScheduleView()
                    case .projects: ProjectsView { project = $0; section = .sessions }
                    case .sessions: SessionsView(project: $project)
                    case .toolbox: ToolboxView()
                    case .settings: SettingsView()
                    }
                }
            }
            .id(textSize + density)   // fonts and spacing are read when a view is built
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .font(Theme.body)
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .ignoresSafeArea()
        .onAppear { showRequested(); StatusBar.shared.openWindow = { openWindow(id: "main") } }
        .onChange(of: model.requestedSection) { showRequested() }
        .onChange(of: liveLimits) { Task { await model.refresh() } }
        .onChange(of: keepAwake) { Task { await model.refresh() } }
    }

    private func showRequested() {
        guard let requested = model.requestedSection else { return }
        section = requested
        model.requestedSection = nil
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Claude Code\nHelper").font(Theme.serif(18)).padding(.horizontal, 12).padding(.bottom, 14)
            // Scrolls on a low window; Settings and the limit stay pinned below.
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(Section.allCases.enumerated()).filter { $0.element != .settings }, id: \.element) { navItem($0.offset, $0.element) }
                }
            }
            navItem(Section.allCases.count - 1, .settings)
            sidebarLimit
        }
        .padding(.horizontal, 10).padding(.top, 52).padding(.bottom, 12)
        .frame(width: 216)
        .background(Theme.sidebar)
    }
}

extension MainView {
    @ViewBuilder fileprivate func navItem(_ index: Int, _ item: Section) -> some View {
        if let group = item.group {
            Text(group.uppercased()).font(Theme.caption2.weight(.semibold)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 12).padding(.top, item == .overview ? 0 : 10).accessibilityAddTraits(.isHeader)
        }
        Button { section = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon).foregroundStyle(Theme.accentText).frame(width: 20)
                Text(item.title).font(Theme.body.weight(section == item ? .semibold : .regular)).lineLimit(1).layoutPriority(1)
                if item == .overview, model.menuData.waiting > 0 {
                    Spacer(minLength: 4)
                    Text("\(model.menuData.waiting)").font(Theme.mono(11, .semibold)).accessibilityLabel("\(model.menuData.waiting) waiting").help("\(model.menuData.waiting) waiting for you").foregroundStyle(Theme.accentText)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.accent.opacity(0.18), in: Capsule())
                }
            }
        }
        .buttonStyle(RowButtonStyle(selected: section == item))
        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
    }

    /// The 5-hour limit at a glance; a click goes to the Overview.
    fileprivate var sidebarLimit: some View {
        let window = model.fiveHour
        return Button { section = .overview } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("5-hour window").font(Theme.caption).foregroundStyle(Theme.secondary)
                if let percent = window.percent { Text("\(Int(percent))%").font(Theme.mono(15, .semibold)); Bar(fraction: percent / 100) }
                if let resets = window.resets {
                    Text("resets in \(Format.duration(resets.timeIntervalSince(model.now)))").font(Theme.mono(11)).foregroundStyle(Theme.secondary)
                } else if window.percent == nil {
                    Text("no active window").font(Theme.mono(11)).foregroundStyle(Theme.secondary)
                }
            }
        }
        .buttonStyle(RowButtonStyle(selected: false))
        .accessibilityLabel("5-hour limit, open the Overview")
    }
}

struct LimitCard: View {
    var title: String
    var window: LimitWindow
    var cost: Double
    var now: Date
    var length: TimeInterval
    var budget: DayBudget?   // the weekly card only
    var large = false        // the Overview: a ring and a big countdown instead of the figure and a bar

    var body: some View {
        Card {
            Text(title).font(Theme.cardTitle)
            if let percent = window.percent, large {
                HStack(alignment: .center, spacing: 24) {
                    RingGauge(fraction: percent / 100, text: "\(Int(percent))%")
                        .accessibilityElement().accessibilityLabel(title).accessibilityValue("\(Int(percent))%")
                    VStack(alignment: .leading, spacing: 8) { countdown; lines }.fixedSize(horizontal: false, vertical: true)
                }
                costLine.padding(.top, 6)
            } else {
                if let percent = window.percent {
                    Text("\(Int(percent))%").font(Theme.mono(32, .semibold))
                    Bar(fraction: percent / 100)
                        .accessibilityLabel(title).accessibilityValue("\(Int(percent))%")
                } else if let resets = window.resets {
                    Text("~" + Format.duration(resets.timeIntervalSince(now))).font(Theme.mono(32, .semibold))
                } else {
                    Text(window.estimated && length == Limits.session ? "no active window" : "–").font(Theme.mono(18))
                }
                lines
                costLine
            }
        }
    }

    @ViewBuilder private var countdown: some View {
        if let resets = window.resets {
            Text((window.estimated ? "~" : "") + Format.duration(resets.timeIntervalSince(now))).font(Theme.mono(30, .semibold))
        }
    }

    private var costLine: some View {
        Text("\(Format.money(cost)) \("at API prices")").font(Theme.mono(12)).foregroundStyle(Theme.accentText)
    }

    @ViewBuilder private var lines: some View {
        if let resets = window.resets {
            Text("\(window.estimated ? "resets about" : "resets") \(Format.date(resets))" + (window.percent == nil || large ? "" : " · \(Format.duration(resets.timeIntervalSince(now)))"))
                .font(Theme.callout).foregroundStyle(Theme.secondary)
        }
        if length == Limits.weekLength, let gone = Limits.pace(window, length: length, now: now), let percent = window.percent {
            Text("\(Int(gone * 100))% of the week gone").font(Theme.callout).foregroundStyle(Theme.secondary)
            if let budget, let day = budget.today(percent: percent) {
                let text = day.used > day.budget
                    ? "Daily budget exceeded: \(Int(day.used.rounded()))% used of \(Int(day.budget.rounded()))% today"
                    : "\(Int(day.budget.rounded()))% a day today · \(Int(day.used.rounded()))% used, \(Int((day.budget - day.used).rounded()))% left"
                Text(text).font(Theme.callout.weight(day.used > day.budget ? .semibold : .regular))
                    .foregroundStyle(day.used > day.budget ? Theme.danger : Theme.secondary)
            } else if budget != nil {
                Text("The week renewed today: a daily budget starts tomorrow").font(Theme.callout).foregroundStyle(Theme.secondary)
            }
        }
        // A forecast over 5 hours is mostly noise, so only the week gets one.
        if length == Limits.weekLength, let full = Limits.fullAt(window, length: length, now: now) {
            Text("At this pace full \(Format.date(full))").font(Theme.callout.weight(.semibold)).foregroundStyle(Theme.danger)
        }
    }
}

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Keys.liveLimits) private var liveLimits = false

    var body: some View {
        Page(title: "Overview") {
                if model.snapshot.sessions.isEmpty {
                    Text("No Claude Code history found on this Mac yet. Costs and sessions appear after your first session.")
                        .foregroundStyle(Theme.secondary)
                }
                let tips = Tips.now(model.snapshot, fiveHour: model.fiveHour, week: model.week, now: model.now)
                if !tips.isEmpty {
                    Card {
                        Text("What to do now").font(Theme.cardTitle).accessibilityAddTraits(.isHeader)
                        ForEach(tips, id: \.self) { Text($0).font(Theme.callout) }
                    }
                }
                HStack(spacing: 12) {
                    LimitCard(title: "5-hour window", window: model.fiveHour, cost: model.windowCost, now: model.now, length: Limits.session, large: true)
                    LimitCard(title: "This week", window: model.week, cost: model.weekCost, now: model.now, length: Limits.weekLength, budget: model.weekBudget, large: true)
                }
                .fixedSize(horizontal: false, vertical: true)
                limitNote
                liveNow
                HStack(spacing: 12) {
                    stat("Today", model.todayCost, note: "yesterday " + Format.money(model.yesterdayCost))
                    stat("This month", model.monthCost, note: "last month " + Format.money(model.lastMonthCost))
                    stat("All recorded", model.snapshot.totalCost, note: model.snapshot.timeline.first.map { "since " + $0.date.formatted(.dateTime.day().month(.abbreviated).year().locale(Format.locale)) })
                    savings
                }
                .fixedSize(horizontal: false, vertical: true)
                HistoryCard()
                if !model.snapshot.unpricedModels.isEmpty {
                    Text("Not priced (unknown model): " + model.snapshot.unpricedModels.sorted().joined(separator: ", "))
                        .font(Theme.callout).foregroundStyle(Theme.danger)
                }
        }
    }

    @ViewBuilder private var liveNow: some View {
        let live = model.snapshot.sessions.filter { $0.state(now: model.now) != nil }
        if live.isEmpty {
            if let session = model.latestSession { summary("Latest session", session) }
        } else {
            Text("Live now").font(Theme.cardTitle).accessibilityAddTraits(.isHeader)
            ForEach(live) { summary($0.state(now: model.now)!.rawValue.capitalized, $0) }
        }
    }

    @ViewBuilder private var limitNote: some View {
        let age = model.account.fetched.map { model.now.timeIntervalSince($0) }
        // Only an estimate with a time carries the ~ mark.
        let estimated = [model.fiveHour, model.week].contains { $0.estimated && $0.resets != nil }
        if model.fiveHour.estimated || model.week.estimated || (age ?? 0) > 900 || model.liveError != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let error = model.liveError { Text("Live limits: \(error)").foregroundStyle(Theme.danger) }
                if estimated { Text("Values marked ~ are estimated from this Mac's logs.") }
                if let age, age > 900, model.fiveHour.percent != nil || model.week.percent != nil {
                    Text("Percentages are \(Format.duration(age)) old.")
                }
                if !liveLimits {
                    Button("Show live limit percentages (asks Claude Code every 5 to 30 minutes)") { liveLimits = true }
                        .buttonStyle(PillButtonStyle(primary: true))
                }
            }
            .font(Theme.callout).foregroundStyle(Theme.secondary)
        }
    }

    private func stat(_ title: String, _ value: Double, note: String? = nil) -> some View {
        Card {
            Text(title).font(Theme.subtitle)
            Text(value >= 10_000 ? Format.compactMoney(value) : Format.money(value)).font(Theme.mono(17, .semibold)).minimumScaleFactor(0.6).lineLimit(1)
            if let note { Text(note).font(Theme.caption).foregroundStyle(Theme.secondary).lineLimit(1) }
        }
    }

    private var savings: some View {
        Card {
            Text("Saved this month").font(Theme.subtitle)
            if let price = model.planPrice {
                Text(Format.money(max(0, model.monthCost - price))).font(Theme.mono(17, .semibold)).foregroundStyle(Theme.accentText)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text("vs \(model.account.plan ?? "plan") $\(Int(price))").font(Theme.caption).foregroundStyle(Theme.secondary)
            } else {
                Text("Set plan price in Settings").font(Theme.caption)
            }
        }
    }

    private func summary(_ title: String, _ session: Session) -> some View {
        Button { model.open(session: session.id) } label: { summaryCard(title, session) }
            .buttonStyle(.plain).accessibilityHint("Opens the session")
    }

    private func summaryCard(_ title: String, _ session: Session) -> some View {
        Card {
            HStack {
                Text(title).font(Theme.cardTitle)
                Spacer()
                Text((session.project as NSString).lastPathComponent).font(Theme.caption).foregroundStyle(Theme.secondary)
                Image(systemName: "chevron.right").font(Theme.caption.weight(.bold)).foregroundStyle(Theme.secondary)
            }
            Text(session.title).lineLimit(1)
            if let line = session.runningLine(now: model.now) {
                Text(line).font(Theme.caption).foregroundStyle(session.stuckFor(now: model.now) == nil ? Theme.secondary : Theme.danger)
            }
            HStack(spacing: 20) {
                Text("\("session") \(Format.money(session.cost))")
                if let message = session.messages.last { Text("\("last message") \(Format.money(message.cost))") }
                Text("\("context") \(Format.tokens(session.context))")
                if let expires = session.cacheExpires, expires > model.now {
                    Text("\("cache") \(Format.duration(expires.timeIntervalSince(model.now)))")
                }
            }
            .font(Theme.mono(12)).foregroundStyle(Theme.accentText)
        }
    }
}

struct ProjectsView: View {
    @EnvironmentObject var model: AppModel
    var open: (String) -> Void

    var body: some View {
        let top = model.snapshot.projects.first?.cost ?? 0
        let work = model.snapshot.workTimes(now: model.now)
        Page(title: "Projects") {
                ForEach(model.snapshot.projects) { project in
                    Button { open(project.id) } label: {
                        Card {
                            HStack {
                                Text(project.name).font(Theme.cardTitle)
                                Spacer()
                                Text(Format.money(project.cost)).font(Theme.mono(15, .semibold))
                            }
                            Bar(fraction: top > 0 ? project.cost / top : 0, warns: false).accessibilityHidden(true)
                            if let time = work[project.id] {
                                Text("worked: today \(Format.hours(time.today)) · this month \(Format.hours(time.month)) · all \(Format.hours(time.total))")
                                    .font(Theme.mono(12)).foregroundStyle(Theme.secondary)
                            }
                            Text("\("sessions"): \(project.sessions) · \(Format.date(project.last)) · \(project.id)")
                                .font(Theme.caption).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if model.snapshot.projects.isEmpty { Text("No history found yet.") }
        }
    }
}

struct SessionsView: View {
    @EnvironmentObject var model: AppModel
    @Binding var project: String?
    @State private var selected: String?
    @State private var byCost = false
    @State private var query = ""
    @State private var deep: [String: String]? // full-text hits for `query`, by session
    @State private var searching: Task<Void, Never>?

    private func takeRequest() {
        guard let id = model.requestedSession else { return }
        (project, query, selected) = (nil, "", id)
        model.requestedSession = nil
    }

    private var sessions: [Session] {
        let list = model.snapshot.sessions.filter {
            (project == nil || $0.project == project) && ($0.matches(query) || deep?[$0.id] != nil)
        }
        return byCost ? list.sorted { $0.cost > $1.cost } : list
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                PageTitle(text: "Sessions").padding(.horizontal, 6)
                TextField("Search titles and prompts", text: $query)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border))
                if query.count > 2 && deep == nil {
                    Button(searching == nil ? "Search whole conversations" : "Searching…") {
                        let asked = query
                        searching = Task {
                            let hits = await model.search(asked)
                            if !Task.isCancelled { (deep, searching) = (hits, nil) }
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(searching != nil)
                }
                Segments(label: "Sort", selection: $byCost, options: [(false, "Newest"), (true, "Most expensive")])
                if let project {
                    Button { self.project = nil } label: {
                        Label((project as NSString).lastPathComponent, systemImage: "xmark")
                    }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel("Show all projects")
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(sessions) { session in row(session).id(session.id) }
                        }
                    }
                    .focusable()
                    .focusEffectDisabled()
                    .onMoveCommand { direction in
                        let list = sessions
                        guard !list.isEmpty, direction == .up || direction == .down else { return }
                        let current = list.firstIndex { $0.id == selected }
                        let next = current.map { min(max($0 + (direction == .down ? 1 : -1), 0), list.count - 1) } ?? 0
                        selected = list[next].id
                        proxy.scrollTo(selected)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.top, 36).padding(.bottom, 8)
            .frame(width: 300)
            .onChange(of: query) {
                searching?.cancel()
                (deep, searching) = (nil, nil)
            }
            .onAppear { takeRequest() }
            .onChange(of: model.requestedSession) { takeRequest() }
            Rectangle().fill(Theme.border).frame(width: 1)
            Group {
                if let session = model.snapshot.sessions.first(where: { $0.id == selected }) {
                    SessionDetail(session: session)
                } else {
                    Text("Pick a session to see the cost of every message.")
                        .foregroundStyle(Theme.secondary).padding()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ session: Session) -> some View {
        Button { selected = session.id } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title).lineLimit(1)
                HStack {
                    Text((session.project as NSString).lastPathComponent).lineLimit(1)
                    Spacer()
                    Text(Format.money(session.cost)).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.accentText)
                }
                .font(Theme.caption).foregroundStyle(Theme.secondary)
                Text(Format.date(session.end)).font(Theme.mono(10)).foregroundStyle(Theme.secondary)
                if !session.matches(query), let snippet = deep?[session.id] {
                    Text("…\(snippet)…").font(Theme.caption).foregroundStyle(Theme.secondary).lineLimit(3)
                }
            }
        }
        .buttonStyle(RowButtonStyle(selected: selected == session.id))
    }
}

struct SessionDetail: View {
    @EnvironmentObject var model: AppModel
    @State private var tab = 0
    @State private var copied = false
    var session: Session

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text(session.title).font(Theme.serif(22))
                Text("\(Format.money(session.cost)) · \("context") \(Format.tokens(session.context)) · \("messages"): \(session.messages.count)")
                    .font(Theme.mono(12)).foregroundStyle(Theme.accentText)
                Button(copied ? "Copied" : "Copy handoff note for a new session") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.handoff, forType: .string)
                    copied = true
                }
                .buttonStyle(PillButtonStyle())
                if let tool = Resume.tool() {
                    Button(model.opening.contains(session.id) ? "Opening…" : "Open in the Claude app") { model.open(session, with: tool) }
                        .buttonStyle(PillButtonStyle())
                        .disabled(model.opening.contains(session.id))
                    if let error = model.openErrors[session.id] {
                        Text(error).font(Theme.callout).foregroundStyle(Theme.danger).textSelection(.enabled)
                    }
                }
                Segments(label: "Details", selection: $tab, options: [(0, "Messages & cost"), (1, "Skills & connectors"), (2, "Context")])
                switch tab {
                case 1: ToolboxList(toolbox: session.toolbox, installed: model.snapshot.installed)
                case 2: ContextView(session: session)
                default: costs
                }
            }
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 24)
        }
        .id(session.id)
        .onChange(of: session.id) { copied = false }
    }

    @ViewBuilder private var costs: some View {
                ForEach(session.costByModel.sorted { $0.value > $1.value }, id: \.key) { model, cost in
                    HStack {
                        Text(Pricing.displayName(model))
                        Spacer()
                        Text(Format.money(cost)).font(Theme.mono(12))
                    }
                    Bar(fraction: session.cost > 0 ? cost / session.cost : 0, warns: false).accessibilityHidden(true)
                }
                Text("Messages, newest first").font(Theme.cardTitle).padding(.top, 8)
                ForEach(session.messages.reversed()) { message in
                    Card {
                        HStack(alignment: .firstTextBaseline) {
                            Text(message.text ?? "(no typed message)").lineLimit(2).textSelection(.enabled)
                            Spacer()
                            Text(Format.money(message.cost)).font(Theme.mono(13, .semibold))
                        }
                        Text("\(Format.date(message.date)) · \(message.models.map(Pricing.displayName).sorted().joined(separator: ", ")) · \("replies"): \(message.replies) · \("context") \(Format.tokens(message.context))")
                            .font(Theme.caption).foregroundStyle(Theme.secondary)
                    }
                }
    }
}

struct SettingsView: View {
    @AppStorage(Keys.floating) private var floating = false
    @AppStorage(Keys.planPrice) private var planPrice = 0.0
    @AppStorage(Keys.liveLimits) private var liveLimits = false
    @AppStorage(Keys.liveInterval) private var liveInterval = 10
    @AppStorage(Keys.notifySession) private var notifySession = false
    @AppStorage(Keys.notifyCache) private var notifyCache = false
    @AppStorage(Keys.notifyLimits) private var notifyLimits = false
    @AppStorage(Keys.notifyWaiting) private var notifyWaiting = false
    @AppStorage(Keys.notifyReady) private var notifyReady = false
    @AppStorage(Keys.sessionCost) private var sessionCost = 10.0
    @AppStorage(Keys.sessionContext) private var sessionContext = 300_000
    @AppStorage(Keys.keepAwake) private var keepAwake = false
    @AppStorage(Keys.appearance) private var appearance = "system"
    @AppStorage(Keys.textSize) private var textSize = "normal"
    @AppStorage(Keys.density) private var density = "comfortable"
    @State private var blocked = false

    var body: some View {
        Page(title: "Settings") {
            group("Appearance") {
                row("Theme") { Segments(label: "Theme", selection: $appearance, options: [("system", "System"), ("light", "Light"), ("dark", "Dark")]).frame(width: 240) }
                row("Text size") { Segments(label: "Text size", selection: $textSize, options: [("small", "Small"), ("normal", "Normal"), ("large", "Large")]).frame(width: 240) }
                row("Density") { Segments(label: "Density", selection: $density, options: [("comfortable", "Comfortable"), ("compact", "Compact")]).frame(width: 240) }
                Text("Text size and density apply to the app's windows; the menu bar items and their cards keep their own sizes.")
                    .font(Theme.caption).foregroundStyle(Theme.secondary)
            }
            group("Menu bar") { MenuBarEditor() }
            group("Floating window") { FloatingEditor() }
            group("Plan") {
                HStack {
                    Text("Price, USD per month (0 = detect)")
                    Spacer()
                    TextField("Plan price", value: $planPrice, format: .number)
                        .textFieldStyle(.plain).multilineTextAlignment(.trailing).font(Theme.mono(13))
                        .padding(.horizontal, 10).padding(.vertical, 5).frame(width: 100)
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                }
            }
            group("Power") {
                Toggle("Keep the Mac awake while Claude Code is working", isOn: $keepAwake)
                    .hint("Stops idle sleep until 10 minutes after the last activity. Closing the lid still puts the Mac to sleep.")
            }
            group("Notifications") {
                Toggle("Session is getting long or expensive", isOn: $notifySession).hint("Costs are at API prices.")
                HStack {
                    Text("Expensive from")
                    Spacer()
                    ValueSlider(label: "Expensive session threshold", value: $sessionCost, range: 1...20, step: 1) { "$\(Int($0))" }
                }
                .padding(.leading, 22).disabled(!notifySession).opacity(notifySession ? 1 : 0.45)
                HStack {
                    Text("Long from (context)")
                    Spacer()
                    ValueSlider(label: "Long session threshold",
                                value: Binding(get: { Double(sessionContext) }, set: { sessionContext = Int($0) }),
                                range: 100_000...750_000, step: 10_000) { "\(Int($0) / 1000)k" }
                }
                .padding(.leading, 22).disabled(!notifySession).opacity(notifySession ? 1 : 0.45)
                Toggle("Answer is ready", isOn: $notifyReady)
                    .hint("As soon as a reply is finished. Not sent while the Claude app is in front, or if you have looked at it since the session stopped. Notifications leave the Notification Centre after 5 minutes.")
                Toggle("Session is waiting for your answer", isOn: $notifyWaiting)
                    .hint("A question or a plan, after 2 minutes. Permission prompts cannot be detected. Not sent while the Claude app is in front, or if you have looked at it since the session stopped.")
                Toggle("Prompt cache is about to expire", isOn: $notifyCache)
                Toggle("Limit is low (80%) or renewed", isOn: $notifyLimits)
                    .hint("Limit notifications need live limit percentages or a recent figure from Claude Code. The app has to be running.")
                if blocked {
                    Text("Notifications are not allowed. Turn them on for Claude Code Helper in System Settings.")
                        .font(Theme.callout).foregroundStyle(Theme.accentText)
                }
            }
            .task(id: [notifySession, notifyCache, notifyLimits, notifyWaiting, notifyReady]) {
                blocked = false
                if notifySession || notifyCache || notifyLimits || notifyWaiting || notifyReady { blocked = await !Notifier.shared.authorize() }
            }
            group("Limits") {
                Toggle("Show live limit percentages", isOn: $liveLimits)
                Text("Runs the Claude Code command line tool at the interval below and asks it for /usage. This uses none of your limit. The tool must be installed and signed in. It uses your Claude Code login, which this app does not read, and may renew that login by itself.")
                    .font(Theme.callout).foregroundStyle(Theme.secondary)
                row("Ask every") { Segments(label: "Interval", selection: $liveInterval, options: [(5, "5 min"), (10, "10 min"), (30, "30 min")]).frame(width: 240) }
                    .opacity(liveLimits ? 1 : 0.4).disabled(!liveLimits)
            }
            group("Privacy") {
                Text("Reads ~/.claude (history, settings, skills, plugins), ~/.claude.json and connector names from the Claude desktop app. Writes to your Claude Code settings only when you flip a plugin or skill switch. The app does not read your Claude Code login. It sends data itself only when you click \"Open a window now\"; with live limits on, Claude Code's tool asks Anthropic for your usage.")
                    .font(Theme.callout).foregroundStyle(Theme.secondary)
            }
        }
        .toggleStyle(SwitchStyle())
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack { Text(title); Spacer(); control() }
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        Card {
            Text(title).font(Theme.cardTitle).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content() }
        }
        .frame(maxWidth: 620)
    }
}
