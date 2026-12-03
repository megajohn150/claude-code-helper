import Core
import SwiftUI

@main
struct HelperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("Claude Code Helper", id: "main") {
            MainView().environmentObject(model).environment(\.locale, Format.locale)
                .frame(minWidth: 860, minHeight: 540)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 700)
        .commands { CommandGroup(replacing: .appInfo) { AboutMenuItem() } }
        Window("About Claude Code Helper", id: "about") {
            AboutView().environment(\.locale, Format.locale)
        }
        .windowStyle(.hiddenTitleBar).windowResizability(.contentSize)
    }
}

struct AboutMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button("About Claude Code Helper") { openWindow(id: "about"); NSApp.activate(ignoringOtherApps: true) } }
}

/// The menu bar item ignores padding and drops all but one image and one text, so the whole label is drawn into one template image.
struct MenuBarContent: View {
    var config: MenuBarConfig
    var title: String

    static func render(_ content: some View, template: Bool = true) -> NSImage? {
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else { return nil }
        // Points, not pixels: the item would otherwise scale the picture down.
        if let rep = image.representations.first { image.size = NSSize(width: CGFloat(rep.pixelsWide) / renderer.scale, height: CGFloat(rep.pixelsHigh) / renderer.scale) }
        image.isTemplate = template   // a template cannot be red
        return image
    }

    /// The chosen icon: a symbol, or Claude's own mark. Without the Claude app there is no mark to read, so the gauge stands in.
    @ViewBuilder static func iconView(_ icon: MenuBarConfig.Icon, percent: Double? = nil) -> some View {
        if let symbol = icon.symbol { Image(systemName: symbol) }
        else if icon == .ring {
            ZStack {
                Circle().stroke(lineWidth: 2.5).opacity(0.3)
                Circle().trim(from: 0, to: min(1, max(0, (percent ?? 0) / 100))).stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
            }.frame(width: 15, height: 15).padding(2)
        }
        else if icon == .claude {
            if let mark = ClaudeMark.image { Image(nsImage: mark).renderingMode(.template).resizable().frame(width: 19, height: 19) }
            else { Image(systemName: "gauge.with.needle") }
        }
    }

    var body: some View {
        let empty = config.icon == .none && title.isEmpty
        let content = HStack(spacing: 5) {
            Self.iconView(empty ? .gauge : config.icon, percent: AppModel.shared.fiveHour.percent)
            if !title.isEmpty { Text(title) }
        }
        .font(.system(size: 13)).foregroundStyle(.black).fixedSize()
        .padding(.leading, CGFloat(config.left)).padding(.trailing, CGFloat(config.right))
        if let image = Self.render(content) {
            Image(nsImage: image).renderingMode(.template).accessibilityLabel("Claude Code Helper \(title)")
        } else {
            Text(title)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: NSPanel?
    private var observer: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Keys.menuPercent: true, Keys.menuCountdown: true, Keys.sessionCost: 10.0,
                                                 Keys.sessionContext: 300_000])
        MainActor.assumeIsolated { Notifier.shared.start() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncPanel(); AppModel.shared.reloadMenuBar(); Self.applyAppearance() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyPanelState() }
        }
        MainActor.assumeIsolated { syncPanel(); AppModel.shared.reloadMenuBar(); StatusBar.shared.start(); Self.applyAppearance() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await AppModel.shared.saveIndex()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Schedules and notifications (later stages) need the app to outlive its window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A click on the Dock icon with the window closed brings it back; the app itself keeps running when the window is closed.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag, let open = MainActor.assumeIsolated({ StatusBar.shared.openWindow }) else { return true }
        open()
        NSApp.activate(ignoringOtherApps: true)
        return false
    }

    /// System follows macOS; Light and Dark pin the app's windows, panels and menu bar cards.
    @MainActor private static func applyAppearance() {
        let name: NSAppearance.Name? = ["light": .aqua, "dark": .darkAqua][UserDefaults.standard.string(forKey: Keys.appearance) ?? ""]
        let wanted = name.flatMap(NSAppearance.init(named:))
        if NSApp.appearance != wanted { NSApp.appearance = wanted }
    }

    @MainActor private func syncPanel() {
        let wanted = UserDefaults.standard.bool(forKey: Keys.floating)
        if wanted, panel == nil {
            // Borderless: the view draws its own shape and close button.
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 150),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isMovableByWindowBackground = true
            let view = NSHostingView(rootView: FloatingView().environmentObject(AppModel.shared).environment(\.locale, Format.locale))
            panel.contentView = view
            panel.setContentSize(view.fittingSize)
            if !panel.setFrameUsingName("floating"), let screen = NSScreen.main {
                panel.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - panel.frame.width - 20, y: screen.visibleFrame.maxY - 20))
            }
            panel.setFrameAutosaveName("floating")
            self.panel = panel
        } else if !wanted, let panel {
            self.panel = nil
            panel.close()
        }
        applyPanelState()
    }

    /// Opacity, click-through and hiding while the Claude app is in front; follows the settings and the front app.
    @MainActor private func applyPanelState() {
        guard let panel else { return }
        // The number of rows follows the settings: keep the top-left corner where it is.
        if let fit = panel.contentView?.fittingSize, fit != panel.frame.size, fit.height > 0 {
            let top = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
            panel.setContentSize(fit)
            panel.setFrameTopLeftPoint(top)
        }
        let defaults = UserDefaults.standard
        panel.alphaValue = defaults.object(forKey: Keys.floatingOpacity) as? Double ?? 1
        panel.ignoresMouseEvents = defaults.bool(forKey: Keys.floatingClickThrough)
        let hide = defaults.bool(forKey: Keys.floatingHideForClaude)
            && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.anthropic.claudefordesktop"
        if hide { panel.orderOut(nil) } else if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

/// Claude's own menu bar icon, read from the installed Claude app at run time, so nothing of it is shipped here.
enum ClaudeMark {
    static let image: NSImage? = {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop"),
              let file = Bundle(url: app)?.url(forResource: "TrayIconTemplate@3x", withExtension: "png"),
              let image = NSImage(contentsOf: file) else { return nil }
        image.isTemplate = true
        return image
    }()
}
