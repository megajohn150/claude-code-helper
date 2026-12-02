import Core
import SwiftUI

@main
struct HelperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @AppStorage(Keys.menuBar) private var menuBar = false

    var body: some Scene {
        Window("Claude Code Helper", id: "main") {
            MainView().environmentObject(model).environment(\.locale, Format.locale)
                .frame(minWidth: 860, minHeight: 540)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 700)

        MenuBarExtra(isInserted: $menuBar) {
            MenuPanel().environmentObject(model).environment(\.locale, Format.locale)
        } label: {
            MenuLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuLabel: View {
    @ObservedObject var model: AppModel
    var body: some View { MenuBarContent(config: model.menuBar, title: model.menuTitle) }
}

/// The menu bar item ignores padding and drops all but one image and one text, so the whole label is drawn into one template image.
struct MenuBarContent: View {
    var config: MenuBarConfig
    var title: String

    private static func render(_ content: some View) -> NSImage? {
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else { return nil }
        // Points, not pixels: the item would otherwise scale the picture down.
        if let rep = image.representations.first { image.size = NSSize(width: CGFloat(rep.pixelsWide) / renderer.scale, height: CGFloat(rep.pixelsHigh) / renderer.scale) }
        image.isTemplate = true
        return image
    }

    var body: some View {
        let empty = config.icon == .none && title.isEmpty
        let symbol = config.icon.symbol ?? (empty ? MenuBarConfig.Icon.gauge.symbol : nil)
        let content = HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            else if config.icon == .claude {
                // Without the Claude app there is no icon to read: the gauge stands in.
                if let mark = ClaudeMark.image { Image(nsImage: mark).renderingMode(.template).resizable().frame(width: 19, height: 19) }
                else { Image(systemName: MenuBarConfig.Icon.gauge.symbol ?? "gauge") }
            }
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
            MainActor.assumeIsolated { self?.syncPanel(); AppModel.shared.reloadMenuBar() }
        }
        MainActor.assumeIsolated { syncPanel(); AppModel.shared.reloadMenuBar() }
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
            panel.orderFrontRegardless()
        } else if !wanted, let panel {
            self.panel = nil
            panel.close()
        }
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
