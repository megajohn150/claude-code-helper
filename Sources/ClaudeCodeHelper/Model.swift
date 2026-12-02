import Core
import SwiftUI

/// Settings keys shared by views and the floating panel.
enum Keys {
    static let menuBar = "menuBarEnabled"
    static let menuPercent = "menuShowPercent"
    static let menuCountdown = "menuShowCountdown"
    static let menuCost = "menuShowCost"
    static let floating = "floatingEnabled"
    static let liveLimits = "liveUsage"   // not the old key: it consented to something else, so this starts off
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
    @Published private(set) var liveError: String?
    private var live: (reading: LiveLimits.Reading, date: Date)?
    private var lastAsk = Date.distantPast
    private var asking = false
    private let usageURL: URL
    private var awake: NSObjectProtocol?

    private var timer: Task<Void, Never>?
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
        timer = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                await self?.refresh(force: first)
                first = false
                try? await Task.sleep(for: .seconds(15))
            }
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
            openErrors[session.id] = await Resume.open(session.id, folder: session.project, tool: tool)
            opening.remove(session.id)
        }
    }

    func saveIndex() async { await store.save() }
    func search(_ query: String) async -> [String: String] { await store.search(query) }

    func refresh(force: Bool = false) async {
        if let fresh = await store.refresh(force: force) { snapshot = fresh }
        var info = (try? Data(contentsOf: accountURL)).map(AccountInfo.init(json:)) ?? AccountInfo()
        askForLimits()
        if let live { info.apply(fiveHour: live.reading.fiveHour, week: live.reading.week, fetched: live.date) }
        account = info
        now = Date()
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

    /// Every ten minutes at most, and only while the user has switched it on. Runs beside the refresh, which it must not delay.
    private func askForLimits() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Keys.liveLimits) else {
            // The reason stays on screen, also after a restart, until the switch is turned on again.
            (live, lastAsk) = (nil, .distantPast)
            liveError = defaults.bool(forKey: Keys.liveSpent) ? LiveLimits.Failure.spent.message : nil
            return
        }
        defaults.removeObject(forKey: Keys.liveSpent)
        guard !asking, Date().timeIntervalSince(lastAsk) > 600 else { return }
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
    var latestSession: Session? { snapshot.sessions.first }
    var planPrice: Double? {
        let override = UserDefaults.standard.double(forKey: Keys.planPrice)
        return override > 0 ? override : account.planPrice
    }

    var menuTitle: String {
        let defaults = UserDefaults.standard
        var parts: [String] = []
        let window = fiveHour
        if defaults.bool(forKey: Keys.menuPercent) { parts.append(window.percent.map { "\(Int($0))%" } ?? "–%") }
        if defaults.bool(forKey: Keys.menuCountdown), let resets = window.resets {
            parts.append((window.estimated ? "~" : "") + Format.duration(resets.timeIntervalSince(now)))
        }
        if defaults.bool(forKey: Keys.menuCost) { parts.append(Format.money(todayCost)) }
        return parts.joined(separator: " · ")
    }
}

enum Format {
    static func money(_ value: Double) -> String {
        value > 0 && value < 0.01 ? "<$0.01" : String(format: "$%.2f", value)
    }
    static func tokens(_ value: Int) -> String {
        value >= 1_000_000 ? String(format: "%.1fM", Double(value) / 1e6) : value >= 1000 ? "\(value / 1000)k" : "\(value)"
    }
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        return minutes >= 60 ? "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m" : "\(minutes)m"
    }
    static let locale = Locale(identifier: "en_GB")
    static func date(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale))
    }
}
