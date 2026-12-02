import Core
import SwiftUI

/// One limit on one line, shared by the menu bar panel and the floating window.
struct LimitRow: View {
    var title: String
    var window: LimitWindow
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text([window.percent.map { "\(Int($0))%" },
                      window.resets.map { (window.estimated ? "~" : "") + Format.duration($0.timeIntervalSince(now)) }]
                    .compactMap { $0 }.joined(separator: " · ").ifEmpty("–"))
                    .font(Theme.mono(12, .semibold))
            }
            if let percent = window.percent { Bar(fraction: percent / 100).accessibilityHidden(true) }
        }
        .accessibilityElement(children: .combine)
    }
}

extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}

private struct Summary: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        LimitRow(title: "5 h", window: model.fiveHour, now: model.now)
        LimitRow(title: "Week", window: model.week, now: model.now)
        HStack {
            Text("Today")
            Spacer()
            Text(Format.money(model.todayCost)).font(Theme.mono(12, .semibold))
        }
        if let session = model.latestSession {
            HStack {
                Text("Latest context")
                Spacer()
                Text(Format.tokens(session.context)).font(Theme.mono(12, .semibold))
            }
        }
    }
}

struct MenuPanel: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Keys.floating) private var floating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Claude Code Helper").font(Theme.serif(15))
            Summary()
            if let session = model.latestSession {
                Text("\(session.title) · \(Format.money(session.cost))").font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            Toggle("Floating window", isOn: $floating).toggleStyle(SwitchStyle())
            HStack {
                Button("Open") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(PillButtonStyle(primary: true))
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(PillButtonStyle())
            }
        }
        .padding(14)
        .frame(width: 300)
        .foregroundStyle(Theme.text)
        .background(Theme.background)
        .tint(Theme.accent)
    }
}

struct FloatingView: View {
    @AppStorage(Keys.floating) private var floating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Claude Code").font(Theme.serif(13))
                Spacer()
                Button { floating = false } label: {
                    Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Theme.secondary)
                        .frame(width: 18, height: 18).background(Theme.card, in: Circle()).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close floating window")
            }
            Summary()
        }
        .font(.callout)
        .padding(14)
        .frame(width: 220)
        .foregroundStyle(Theme.text)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border))
    }
}
