import Core
import SwiftUI

/// Settings keys shared by views and the floating panel.
enum Keys {
    static let menuBar = "menuBarEnabled"
    static let menuPercent = "menuShowPercent"
    static let menuCountdown = "menuShowCountdown"
    static let menuCost = "menuShowCost"
    static let menuConfig = "menuBarConfig"   // JSON of MenuBarConfig; the three keys above only seed it
    static let appearance = "appearance"   // system, light, dark
    static let textSize = "textSize"       // small, normal, large
    static let density = "density"         // comfortable, compact
    static let floating = "floatingEnabled"
    static let floatingConfig = "floatingConfig"   // JSON of MenuBarConfig (figures only)
    static let floatingOpacity = "floatingOpacity"
    static let floatingClickThrough = "floatingClickThrough"
    static let floatingHideForClaude = "floatingHideForClaude"
    static let liveLimits = "liveUsage"   // not the old key: it consented to something else, so this starts off
    static let liveInterval = "liveInterval"   // minutes between asks: 5, 10 or 30
    static let liveSpent = "liveUsageSpent"
    static let planPrice = "planPriceOverride" // 0 = detect
    static let notifySession = "notifySession"
    static let notifyCache = "notifyCache"
    static let notifyLimits = "notifyLimits"
    static let notifyWaiting = "notifyWaiting"
    static let notifyReady = "notifyReady"
    static let sessionCost = "notifySessionCost"
    static let sessionContext = "notifySessionContext"
    static let keepAwake = "keepAwake"
    static let schedule = "schedule"
    static let notifyMissed = "notifyMissedWindow"
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var account = AccountInfo()
    @Published private(set) var now = Date()
    @Published private(set) var loading = true
    /// Files read so far and in all, while the history is first read.
    @Published private(set) var loadProgress: (done: Int, total: Int)?
    @Published private(set) var weekBudget = UserDefaults.standard.data(forKey: "weekBudget").flatMap { try? JSONDecoder().decode(DayBudget.self, from: $0) }
    /// Set by the menu bar pills; the main window shows it and clears it.
    @Published var requestedSection: Section?
    /// A session another page wants shown on the Sessions page.
    @Published var requestedSession: String?

    /// Shows a session in full: the Sessions page with it selected.
    func open(session id: String) {
        requestedSession = id
        requestedSection = .sessions
    }
    @Published private(set) var menuBar = MenuBarConfig.legacy(percent: true, countdown: true, cost: false)
    @Published private(set) var liveError: String?
    private var live: (reading: LiveLimits.Reading, date: Date)?
    private var lastAsk = Date.distantPast
    private var asking = false
    private let usageURL: URL
    private var awake: NSObjectProtocol?

    private var timer: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var watcher: FolderWatcher?
    private let store: TranscriptStore
    private let accountURL: URL
    private let configURL: URL
    private let backupsURL: URL
    @Published private(set) var pluginChange: PluginSettings.Change?
    @Published private(set) var pluginError: String?
    /// Sessions being opened in the Claude app, and why the last try failed; outlives the view.
    @Published private(set) var opening: Set<String> = []
    @Published private(set) var openErrors: [String: String] = [:]

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configured = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
        let config = configured ?? home.appendingPathComponent(".claude")
        accountURL = configured?.appendingPathComponent(".claude.json") ?? home.appendingPathComponent(".claude.json")
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        configURL = config
        backupsURL = support.appendingPathComponent("ClaudeCodeHelper/backups")
        usageURL = support.appendingPathComponent("ClaudeCodeHelper/usage")
        store = TranscriptStore(root: config.appendingPathComponent("projects"),
                                cacheURL: support.appendingPathComponent("ClaudeCodeHelper/index.json"),
                                configURL: config,
                                desktopURL: support.appendingPathComponent("Claude/claude-code-sessions"))
        // Changes in the history wake the loop at once; the slow poll covers a missed event and the clock (limits, cache timers).
        let (wake, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        watcher = FolderWatcher(path: config.appendingPathComponent("projects").path) { signal.yield() }
        let poll = watcher == nil ? 15 : 30
        // The poll feeds the same stream: cancelling a task that waits on an AsyncStream finishes the stream for good,
        // and the loop then refreshed without pause at 100% CPU.
        ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(poll))
                signal.yield()
            }
        }
        timer = Task { [weak self] in
            await self?.refresh(force: true)
            for await _ in wake { await self?.refresh() }
        }
    }

    func setPlugin(_ plugin: ManagedPlugin, enabled: Bool) {
        changePlugins {
            // A repeated click before the refresh writes nothing and must keep the earlier undo.
            if let change = try PluginSettings.set(plugin.id, enabled: enabled, was: plugin.enabled,
                                                   config: configURL, backups: backupsURL) { pluginChange = change }
        }
    }

    func setSkill(_ name: String, on: Bool) {
        let was = snapshot.installed.skillModes[name] ?? "on"
        changePlugins {
            if let change = try PluginSettings.setSkill(name, on: on, was: was, config: configURL, backups: backupsURL) {
                pluginChange = change
            }
        }
    }

    func undoPluginChange() {
        guard let change = pluginChange else { return }
        changePlugins {
            try PluginSettings.undo(change, config: configURL, backups: backupsURL)
            pluginChange = nil
        }
    }

    private func changePlugins(_ change: () throws -> Void) {
        do { try change(); pluginError = nil }
        catch let failure as PluginSettings.Failure { pluginError = failure.message }
        catch { pluginError = error.localizedDescription }
        Task { await refresh() }
    }

    func open(_ session: Session, with tool: URL) {
        guard opening.insert(session.id).inserted else { return }
        openErrors[session.id] = nil
        Task {
            var error = await Resume.open(session.id, folder: session.project, tool: tool)
            if let message = error, Resume.alreadyOpen(message) {
                // The desktop app lists its own sessions (read for connector names): it already has this one, so go there.
                if snapshot.installed.connectors[session.id] != nil,
                   let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
                    _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
                    error = nil
                } else {
                    error = "This session is running in a terminal. Type /desktop there to move it to the Claude app."
                }
            }
            openErrors[session.id] = error
            opening.remove(session.id)
        }
    }

    /// The session of a clicked notification: in the Claude app, or on the Sessions page when that is not possible.
    func openFromNotification(_ id: String) {
        guard let session = snapshot.sessions.first(where: { $0.id == id }), let tool = Resume.tool() else { return open(session: id) }
        open(session, with: tool)
    }

    func saveIndex() async { await store.save() }
    func search(_ query: String) async -> [String: String] { await store.search(query) }

    func refresh(force: Bool = false) async {
        @Sendable func report(_ done: Int, _ total: Int) { Task { @MainActor in AppModel.shared.loadProgress = (done, total) } }
        if let fresh = await store.refresh(force: force, progress: loading ? report : nil) { snapshot = fresh }
        var info = (try? Data(contentsOf: accountURL)).map(AccountInfo.init(json:)) ?? AccountInfo()
        askForLimits()
        if let live { info.apply(fiveHour: live.reading.fiveHour, week: live.reading.week, fetched: live.date) }
        account = info
        now = Date()
        if let percent = week.percent, let resets = week.resets, !week.estimated {
            weekBudget = DayBudget.update(weekBudget, percent: percent, resets: resets, now: now)
            UserDefaults.standard.set(try? JSONEncoder().encode(weekBudget), forKey: "weekBudget")
        }
        loading = false
        keepAwake()
        await notify()
    }

    /// Holds off idle sleep only; closing the lid still sleeps the Mac.
    private func keepAwake() {
        let wanted = UserDefaults.standard.bool(forKey: Keys.keepAwake) && snapshot.isWorking(now: now)
        if wanted, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Claude Code is working")
        } else if !wanted, let activity = awake {
            ProcessInfo.processInfo.endActivity(activity)
            awake = nil
        }
    }

    private func notify() async {
        let defaults = UserDefaults.standard
        let switches = Alerts.Switches(session: defaults.bool(forKey: Keys.notifySession), cache: defaults.bool(forKey: Keys.notifyCache),
                                       limits: defaults.bool(forKey: Keys.notifyLimits),
                                       waiting: defaults.bool(forKey: Keys.notifyWaiting), sessionCost: defaults.double(forKey: Keys.sessionCost),
                                       sessionContext: defaults.integer(forKey: Keys.sessionContext),
                                       ready: defaults.bool(forKey: Keys.notifyReady))
        var alerts = Alerts.due(snapshot, fiveHour: fiveHour, week: week, switches: switches, now: now)
        if defaults.bool(forKey: Keys.notifyMissed) {
            let schedule = Schedule(data: defaults.data(forKey: Keys.schedule))
            if let missed = schedule.missed(fiveHour, now: now) { alerts.append(missed) }
            if let restore = schedule.restoreReminder(now: now) { alerts.append(restore) }
        }
        await Notifier.shared.deliver(alerts, switches: switches)
    }

    /// At the chosen interval (10 minutes by default), every 90 seconds while a session is working, at most, and only while the user has switched it on. Runs beside the refresh, which it must not delay.
    private func askForLimits() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Keys.liveLimits) else {
            // The reason stays on screen, also after a restart, until the switch is turned on again.
            (live, lastAsk) = (nil, .distantPast)
            liveError = defaults.bool(forKey: Keys.liveSpent) ? LiveLimits.Failure.spent.message : nil
            return
        }
        defaults.removeObject(forKey: Keys.liveSpent)
        var gap = Double(defaults.object(forKey: Keys.liveInterval) as? Int ?? 10) * 60
        if snapshot.isWorking(now: Date()) { gap = min(gap, 90) }   // while a session writes the percentage moves fast
        guard !asking, Date().timeIntervalSince(lastAsk) > gap else { return }
        guard let tool = Resume.tool() else {
            liveError = LiveLimits.Failure.noTool.message
            return
        }
        (asking, lastAsk) = (true, Date())
        Task {
            do {
                let reading = try await LiveLimits.fetch(tool: tool, folder: usageURL)
                (live, liveError) = ((reading, Date()), nil)
            } catch {
                // An answer that used the limit would use it again after every launch, so the switch goes off.
                if error as? LiveLimits.Failure == .spent {
                    defaults.set(true, forKey: Keys.liveSpent)
                    defaults.set(false, forKey: Keys.liveLimits)
                }
                liveError = (error as? LiveLimits.Failure)?.message ?? error.localizedDescription
            }
            asking = false
            await refresh()
        }
    }

    var fiveHour: LimitWindow { Limits.fiveHour(account, snapshot: snapshot, now: now) }
    var week: LimitWindow { Limits.week(account, snapshot: snapshot, now: now) }
    var todayCost: Double { snapshot.cost(since: Calendar.current.startOfDay(for: now)) }
    var monthCost: Double { snapshot.cost(since: Calendar.current.dateInterval(of: .month, for: now)!.start) }
    var windowCost: Double { fiveHour.resets.map { snapshot.cost(since: $0 - Limits.session) } ?? 0 }
    var weekCost: Double { week.resets.map { snapshot.cost(since: $0 - Limits.weekLength) } ?? snapshot.cost(since: now - Limits.weekLength) }
    var yesterdayCost: Double {
        let today = Calendar.current.startOfDay(for: now)
        return snapshot.cost(from: Calendar.current.date(byAdding: .day, value: -1, to: today)!, to: today)
    }
    var lastMonthCost: Double {
        let thisMonth = Calendar.current.dateInterval(of: .month, for: now)!.start
        return snapshot.cost(from: Calendar.current.date(byAdding: .month, value: -1, to: thisMonth)!, to: thisMonth)
    }
    var latestSession: Session? { snapshot.sessions.first }
    var planPrice: Double? {
        let override = UserDefaults.standard.double(forKey: Keys.planPrice)
        return override > 0 ? override : account.planPrice
    }

    var menuData: MenuBarData {
        let states = snapshot.sessions.compactMap { $0.state(now: now) }
        return MenuBarData(fiveHour: fiveHour, week: week, today: todayCost, month: monthCost, window: windowCost, weekCost: weekCost,
                           latest: latestSession, working: states.filter { $0 == .working }.count,
                           waiting: states.filter { $0 == .waiting }.count, now: now,
                           day: week.percent.flatMap { weekBudget?.today(percent: $0) })
    }
    var menuTitle: String { menuBar.title(menuData) }

    /// Read from the defaults, also when something else wrote them. The menu bar label reads `menuBar`, so changing it redraws the label.
    func reloadMenuBar() {
        let defaults = UserDefaults.standard
        var config = defaults.data(forKey: Keys.menuConfig).flatMap { try? JSONDecoder().decode(MenuBarConfig.self, from: $0) }
            ?? .legacy(percent: defaults.bool(forKey: Keys.menuPercent), countdown: defaults.bool(forKey: Keys.menuCountdown),
                       cost: defaults.bool(forKey: Keys.menuCost))
        config.normalize()
        if config != menuBar { menuBar = config }
    }

    func setMenuBar(_ config: MenuBarConfig) {
        var config = config
        config.normalize()
        menuBar = config
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: Keys.menuConfig) }
    }
}
