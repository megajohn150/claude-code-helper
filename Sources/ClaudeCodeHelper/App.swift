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
    // Observed so the title updates as soon as a checkbox is toggled.
    @AppStorage(Keys.menuPercent) private var percent = true
    @AppStorage(Keys.menuCountdown) private var countdown = true
    @AppStorage(Keys.menuCost) private var cost = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "gauge.with.needle")
            if percent || countdown || cost { Text(model.menuTitle) }
        }
        .accessibilityLabel("Claude Code Helper \(model.menuTitle)")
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
            MainActor.assumeIsolated { self?.syncPanel() }
        }
        MainActor.assumeIsolated { syncPanel() }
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
