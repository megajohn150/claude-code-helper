import SwiftUI

/// Version, licence and the repository link; replaces the system About panel.
struct AboutView: View {
    private static let repository = URL(string: "https://github.com/megajohn150/claude-code-helper")!
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development build" }

    var body: some View {
        VStack(spacing: 10) {
            if let icon = NSApp.applicationIconImage { Image(nsImage: icon).resizable().frame(width: 72, height: 72) }
            Text("Claude Code Helper").font(Theme.serif(20))
            Text("Version \(version)").font(Theme.mono(12)).foregroundStyle(Theme.secondary)
            Text("Shows what Claude Code is doing: limits, costs, skills and plans. Everything stays on this Mac.")
                .font(Theme.callout).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text("MIT licence").font(Theme.callout)
            Button("Repository on GitHub") { NSWorkspace.shared.open(Self.repository) }.buttonStyle(PillButtonStyle(primary: true))
        }
        .padding(28).frame(width: 340)
        .font(Theme.body).foregroundStyle(Theme.text).background(Theme.background)
    }
}
