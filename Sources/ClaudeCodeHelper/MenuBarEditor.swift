import Core
import SwiftUI

/// Settings for the menu bar item: what it shows, in which order, how much room each figure takes, and the margins.
struct MenuBarEditor: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Keys.menuBar) private var shown = false

    private var config: MenuBarConfig { model.menuBar }
    private func edit(_ change: (inout MenuBarConfig) -> Void) {
        var copy = config
        change(&copy)
        model.setMenuBar(copy)
    }

    var body: some View {
        Toggle("Show in menu bar", isOn: $shown)
        VStack(alignment: .leading, spacing: 12) {
            preview
            row("Icon") {
                Segments(label: "Icon", selection: Binding(get: { config.icon }, set: { value in edit { $0.icon = value } }),
                         options: [(.none, "None"), (.gauge, "Gauge"), (.bolt, "Bolt"), (.claude, "Claude"), (.ring, "Ring")])
                    .frame(width: 280)
            }
            row("Between figures") {
                Segments(label: "Separator", selection: Binding(get: { config.separator }, set: { value in edit { $0.separator = value } }),
                         options: [(.dot, "·"), (.bar, "|"), (.slash, "/"), (.space, "space")])
                    .frame(width: 280)
            }
            row("Left margin") { margin("Left margin", \.left) }
            row("Right margin") { margin("Right margin", \.right) }
            FigureList(config: Binding(get: { config }, set: { model.setMenuBar($0) }))
            Text("Short is the figure alone, Normal adds a hint, Full adds words. Figures with nothing to show yet (no reset time, no session) are skipped.")
                .font(.callout).foregroundStyle(Theme.secondary)
        }
        .disabled(!shown).opacity(shown ? 1 : 0.5)
    }

    private var preview: some View {
        MenuBarContent(config: config, title: model.menuTitle.ifEmpty("Nothing selected"))
            .font(Theme.mono(13, .semibold)).lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }

    private func row(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack { Text(title); Spacer(minLength: 12); content() }
    }

    private func margin(_ label: String, _ path: WritableKeyPath<MenuBarConfig, Int>) -> some View {
        ValueSlider(label: label, value: Binding(get: { Double(config[keyPath: path]) }, set: { value in edit { $0[keyPath: path] = Int(value) } }),
                    range: 0...Double(MenuBarConfig.maxMargin), step: 1) { "\(Int($0)) pt" }
    }
}

/// The figures to show: on or off, room taken, and order. Used by the menu bar and the floating window.
struct FigureList: View {
    @Binding var config: MenuBarConfig

    private func edit(_ change: (inout MenuBarConfig) -> Void) {
        var copy = config
        change(&copy)
        copy.normalize()
        config = copy
    }

    var body: some View {
        Text("Figures").font(.callout.weight(.semibold)).padding(.top, 4)
        ForEach(config.items) { item in
            HStack(spacing: 10) {
                Toggle(item.kind.title, isOn: Binding(get: { item.on }, set: { value in edit { $0.set(item.kind) { $0.on = value } } }))
                Segments(label: "Room taken by \(item.kind.title)",
                         selection: Binding(get: { item.detail }, set: { value in edit { $0.set(item.kind) { $0.detail = value } } }),
                         options: [(.short, "Short"), (.normal, "Normal"), (.full, "Full")])
                    .frame(width: 200).opacity(item.on ? 1 : 0.35).disabled(!item.on)
                arrow("chevron.up", "Move \(item.kind.title) up", item.kind, -1)
                arrow("chevron.down", "Move \(item.kind.title) down", item.kind, 1)
            }
        }
    }

    private func arrow(_ symbol: String, _ label: String, _ kind: MenuBarConfig.Kind, _ offset: Int) -> some View {
        let index = config.items.firstIndex { $0.kind == kind } ?? 0
        let possible = config.items.indices.contains(index + offset)
        return Button { edit { $0.move(kind, by: offset) } } label: {
            Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(Theme.secondary)
                .frame(width: 24, height: 24).background(Theme.card, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).opacity(possible ? 1 : 0.3).disabled(!possible).accessibilityLabel(label)
    }
}

/// Settings of the floating window.
struct FloatingEditor: View {
    @AppStorage(Keys.floating) private var floating = false
    @AppStorage(Keys.floatingConfig) private var stored = ""
    @AppStorage(Keys.floatingOpacity) private var opacity = 1.0
    @AppStorage(Keys.floatingClickThrough) private var clickThrough = false
    @AppStorage(Keys.floatingHideForClaude) private var hideForClaude = false

    static func config(_ stored: String) -> MenuBarConfig {
        var config = (try? JSONDecoder().decode(MenuBarConfig.self, from: Data(stored.utf8))) ?? .floatingDefault
        config.normalize()
        return config
    }

    var body: some View {
        Toggle("Floating window (always on top)", isOn: $floating)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Opacity")
                Spacer()
                ValueSlider(label: "Floating window opacity", value: $opacity, range: 0.3...1, step: 0.05) { "\(Int($0 * 100))%" }
            }
            Toggle("Let clicks pass through", isOn: $clickThrough)
            Text("Then the window cannot be moved or closed with the mouse: switch it off here or in the menu bar panel.")
                .font(.callout).foregroundStyle(Theme.secondary)
            Toggle("Hide while the Claude app is in front", isOn: $hideForClaude)
            FigureList(config: Binding(get: { Self.config(stored) },
                                       set: { stored = (try? JSONEncoder().encode($0)).map { String(decoding: $0, as: UTF8.self) } ?? "" }))
        }
        .disabled(!floating).opacity(floating ? 1 : 0.5)
    }
}
