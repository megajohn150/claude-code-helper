import Combine
import Core
import SwiftUI

/// One menu bar item per shown figure, each opening its own popover. The Claude icon is an item too and opens the summary panel.
enum Pill: Hashable {
    case icon
    case figure(MenuBarConfig.Kind)
}

@MainActor
final class StatusBar: NSObject, NSPopoverDelegate {
    static let shared = StatusBar()
    private var items: [(pill: Pill, item: NSStatusItem)] = []
    private var cancellables: Set<AnyCancellable> = []
    private var started = false
    private let popover = NSPopover()
    private var shownFor: NSStatusBarButton?
    var openWindow: (() -> Void)?

    func start() {
        guard !started else { return }
        started = true
        // Not .transient: that needs an active app, and activating it would raise the main window from behind everything.
        popover.behavior = .applicationDefined
        popover.delegate = self
        let model = AppModel.shared
        // objectWillChange fires before the change: read the new values on the next turn.
        model.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.sync() } }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.sync() } }.store(in: &cancellables)
        sync()
    }

    private func wanted(_ model: AppModel) -> [(pill: Pill, text: String?)] {
        guard UserDefaults.standard.bool(forKey: Keys.menuBar) else { return [] }
        let config = model.menuBar
        var list: [(Pill, String?)] = config.icon == .none ? [] : [(.icon, nil)]
        list += config.shown(model.menuData).map { (.figure($0.kind), $0.text) }
        return list.isEmpty ? [(.icon, nil)] : list   // never leave the app without a way back in
    }

    private func sync() {
        let model = AppModel.shared
        let list = wanted(model)
        let config = model.menuBar
        // Items are kept and only hidden or shown: removing and re-adding them made macOS drop their place in the bar
        // (it lost the layout whenever another app added an item). They are rebuilt only when the chosen order changes.
        let all: [Pill] = [.icon] + config.items.map { .figure($0.kind) }
        if all != items.map(\.pill) {
            popover.performClose(nil)
            items.forEach { NSStatusBar.system.removeStatusItem($0.item) }
            items = []
            // The newest item sits leftmost, so create them right to left.
            for pill in all.reversed() {
                let name = "CCH-\(pill)"
                UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position \(name)")   // a new order must not inherit an old place
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = name
                item.button?.target = self
                item.button?.action = #selector(clicked(_:))
                item.button?.imagePosition = .imageOnly
                items.insert((pill, item), at: 0)
            }
        }
        let shownPills = Set(list.map(\.pill))
        for entry in items { entry.item.isVisible = shownPills.contains(entry.pill) }
        for (index, entry) in list.enumerated() {
            let last = index == list.count - 1
            let percent = model.fiveHour.percent
            let red = config.icon == .ring && (percent ?? 0) >= ringRedPercent   // only the icon pill is not a template then
            let content = HStack(spacing: 3.6) {
                switch entry.pill {
                case .icon: MenuBarContent.iconView(config.icon == .none ? .gauge : config.icon, percent: percent)
                case .figure: Text(entry.text ?? "")
                }
                if !last, let mark = config.separator.mark { Text(mark).padding(.trailing, 2.5) }
            }
            .font(.system(size: 13)).foregroundStyle(red && entry.pill == .icon ? Color.red : .black).fixedSize()
            .padding(.leading, CGFloat(index == 0 ? config.left : 0)).padding(.trailing, CGFloat(last ? config.right : 0))
            guard let button = items.first(where: { $0.pill == entry.pill })?.item.button else { continue }
            button.image = MenuBarContent.render(content, template: !(red && entry.pill == .icon))
            button.setAccessibilityLabel(entry.text ?? "Claude Code Helper")
        }
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if popover.isShown, shownFor === sender { popover.performClose(nil); return }
        if popover.isShown { popover.close() }   // another pill: this one goes at once, the new one opens
        guard let pill = items.first(where: { $0.item.button === sender })?.pill else { return }
        let view = PillDetail(pill: pill).environmentObject(AppModel.shared).environment(\.locale, Format.locale)
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
        shownFor = sender
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        // Without this the card opens on the Space of this app's own window, out of sight over a full-screen app.
        if let window = popover.contentViewController?.view.window {
            window.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
            window.level = .statusBar
        }
        watchClicks()
        watchWorkspace()
    }

    // Closing by hand: a click anywhere else, or Escape.
    private var monitors: [Any] = []
    private func watchClicks() {
        guard monitors.isEmpty else { return }
        let down: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: down, handler: { [weak self] _ in
            Task { @MainActor in self?.popover.performClose(nil) }
        }) { monitors.append(outside) }
        if let inside = NSEvent.addLocalMonitorForEvents(matching: down.union(.keyDown), handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown { if event.keyCode == 53 { self.popover.performClose(nil) }; return event }
            let own = event.window === self.popover.contentViewController?.view.window
                || self.items.contains { $0.item.button?.window === event.window }   // a status item's own click toggles it
            if !own { self.popover.performClose(nil) }
            return event
        }) { monitors.append(inside) }
    }

    private var workspaceObservers: [NSObjectProtocol] = []
    /// Another app coming to the front, or another Space, also ends it, as for a system menu.
    private func watchWorkspace() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let close: @Sendable (Notification) -> Void = { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            if id != Bundle.main.bundleIdentifier { Task { @MainActor in self?.popover.performClose(nil) } }
        }
        workspaceObservers = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification]
            .map { center.addObserver(forName: $0, object: nil, queue: .main, using: close) }
    }

    nonisolated func popoverDidClose(_ notification: Notification) {
        Task { @MainActor in
            guard !self.popover.isShown else { return }   // switching pills closes one and opens the next at once
            self.monitors.forEach(NSEvent.removeMonitor)
            self.monitors = []
            self.workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            self.workspaceObservers = []
        }
    }

    /// Brings the main window forward, opening it again when it was closed, on the page asked for.
    func openMain(_ section: Section? = nil) {
        popover.performClose(nil)
        AppModel.shared.requestedSection = section
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) { window.makeKeyAndOrderFront(nil) }
        else if let open = openWindow { open() }   // handed over by the main window's view, which outlives a close
        else { NSWorkspace.shared.open(Bundle.main.bundleURL) }
    }
}

/// What a pill shows when clicked: the full card of its topic.
struct PillDetail: View {
    @EnvironmentObject var model: AppModel
    var pill: Pill

    var body: some View {
        switch pill {
        case .icon: MenuPanel()
        case .figure(let kind): topic(kind.topic)
        }
    }

    private func topic(_ topic: MenuBarConfig.Kind.Topic) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch topic {
            case .fiveHour: LimitCard(title: "5-hour window", window: model.fiveHour, cost: model.windowCost, now: model.now, length: Limits.session)
            case .week: LimitCard(title: "This week", window: model.week, cost: model.weekCost, now: model.now, length: Limits.weekLength, budget: model.weekBudget)
            case .cost: costs
            case .session, .context: latest(contextFirst: topic == .context)
            case .activity: activity
            }
            if [.fiveHour, .week].contains(where: { $0 == topic }), model.fiveHour.estimated || model.week.estimated {
                Text("Values marked ~ are estimated from this Mac's logs.").font(Theme.callout).foregroundStyle(Theme.secondary)
            }
            HStack {
                Button("Open in app") { StatusBar.shared.openMain(target(topic)) }.buttonStyle(PillButtonStyle(primary: true))
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(PillButtonStyle())
            }
        }
        .padding(14).frame(width: 320)
        .foregroundStyle(Theme.text).background(Theme.background).tint(Theme.accent)
    }

    private func target(_ topic: MenuBarConfig.Kind.Topic) -> Section {
        switch topic { case .session, .context: .sessions; default: .overview }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack { Text(title); Spacer(); Text(value).font(Theme.mono(13, .semibold)) }
    }

    private var costs: some View {
        Card {
            Text("Cost at API prices").font(Theme.cardTitle)
            line("Today", Format.money(model.todayCost))
            line("This 5-hour window", Format.money(model.windowCost))
            line("This week", Format.money(model.weekCost))
            line("This month", Format.money(model.monthCost))
            line("All recorded", Format.money(model.snapshot.totalCost))
        }
    }

    @ViewBuilder private func latest(contextFirst: Bool) -> some View {
        if let session = model.latestSession {
            Card {
                Text(contextFirst ? "Context of the latest session" : "Latest session").font(Theme.cardTitle)
                Text(session.title).lineLimit(2)
                Text((session.project as NSString).lastPathComponent).font(Theme.caption).foregroundStyle(Theme.secondary)
                line("Context now", Format.tokens(session.context))
                line("Context at start", Format.tokens(session.startContext))
                line("Session cost", Format.money(session.cost))
                if let message = session.messages.last { line("Last message", Format.money(message.cost)) }
                if let expires = session.cacheExpires, expires > model.now { line("Prompt cache left", Format.duration(expires.timeIntervalSince(model.now))) }
            }
            QuickActions(session: session)
        } else {
            Text("No session yet.").foregroundStyle(Theme.secondary)
        }
    }

    @ViewBuilder private var activity: some View {
        let live = model.snapshot.sessions.filter { $0.state(now: model.now) != nil }
        if live.isEmpty {
            Text("No session in use in the last hour.").foregroundStyle(Theme.secondary)
        } else {
            ForEach(live.prefix(6)) { session in
                Card {
                    HStack {
                        Text((session.state(now: model.now) ?? .idle).rawValue.capitalized).font(Theme.cardTitle)
                        Spacer()
                        Text((session.project as NSString).lastPathComponent).font(Theme.caption).foregroundStyle(Theme.secondary)
                    }
                    Text(session.title).lineLimit(1)
                    if let line = session.runningLine(now: model.now) {
                        Text(line).font(Theme.caption).foregroundStyle(session.stuckFor(now: model.now) == nil ? Theme.secondary : Theme.danger)
                    }
                    Text("\(Format.money(session.cost)) · context \(Format.tokens(session.context))")
                        .font(Theme.mono(12)).foregroundStyle(Theme.accentText)
                }
            }
            if let target = live.first(where: { $0.state(now: model.now) == .waiting }) ?? live.first { QuickActions(session: target, awake: true) }
        }
    }
}

/// Buttons under a menu bar card: the session in the Claude app, its handoff note, and keep awake.
struct QuickActions: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Keys.keepAwake) private var keepAwake = false
    @State private var copied = false
    var session: Session
    var awake = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let tool = Resume.tool() {
                    Button(model.opening.contains(session.id) ? "Opening…" : "Open in the Claude app") { model.open(session, with: tool) }
                        .buttonStyle(PillButtonStyle()).disabled(model.opening.contains(session.id))
                }
                Button(copied ? "Copied" : "Copy handoff note") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.handoff, forType: .string)
                    copied = true
                }
                .buttonStyle(PillButtonStyle())
            }
            if let error = model.openErrors[session.id] { Text(error).font(Theme.callout).foregroundStyle(Theme.danger) }
            if awake {
                Toggle("Keep the Mac awake while Claude Code is working", isOn: $keepAwake).toggleStyle(SwitchStyle())
                    .onChange(of: keepAwake) { Task { await model.refresh() } }
            }
        }
    }
}
