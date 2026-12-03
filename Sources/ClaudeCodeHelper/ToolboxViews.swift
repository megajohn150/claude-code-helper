import Core
import SwiftUI

struct ToolboxView: View {
    @EnvironmentObject var model: AppModel
    @State private var project: String?
    @AppStorage("toolboxTab") private var stored = "Plugins"

    var body: some View {
        let tab = ["Plugins", "Skills", "Connectors"].contains(stored) ? stored : "Plugins"
        let box = toolbox
        Page(title: "Toolbox") {
            Segments(label: "Section", selection: Binding(get: { tab }, set: { stored = $0 }),
                     options: [("Plugins", "Plugins"), ("Skills", "Skills (\(box.skills.count))"),
                               ("Connectors", "Connectors & MCP servers (\(box.servers.count))")])
                .frame(maxWidth: 620)
            if tab == "Plugins" {
                PluginsPanel()
            } else {
                Dropdown(label: "Project", selection: $project, allTitle: "All projects",
                         options: model.snapshot.projects.map { ($0.id, $0.name) })
                Text("From the latest session of each project. “Used” covers all recorded sessions.")
                    .font(Theme.callout).foregroundStyle(Theme.secondary)
                if tab == "Skills" {
                    Text("A switch changes one value under skillOverrides in your Claude Code user settings; a copy of the file is saved first. New sessions pick it up. Plugin skills have no switch here.")
                        .font(Theme.callout).foregroundStyle(Theme.secondary)
                    SettingsChange()
                }
                ToolboxList(toolbox: box, installed: model.snapshot.installed, setSkill: tab == "Skills" ? { model.setSkill($0, on: $1) } : nil,
                            forceServers: tab == "Connectors")
            }
        }
        .toggleStyle(SwitchStyle())
    }

    private var toolbox: Toolbox {
        var box = model.snapshot.toolbox(project: project)
        // A skill that is off is no longer listed by new sessions; keep it here so it can be switched back.
        box.skills.formUnion(model.snapshot.installed.skillModes.filter { $0.value == "off" && !$0.key.contains(":") }.keys)
        return box
    }
}

/// The last settings change, with its undo, and why a change failed.
struct SettingsChange: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let error = model.pluginError { Text(error).foregroundStyle(Theme.danger) }
        if let change = model.pluginChange {
            Text("Applies to new sessions; running ones keep what they started with.").font(Theme.callout).foregroundStyle(Theme.secondary)
            Button("Undo the last change (\(change.id))") { model.undoPluginChange() }
                .buttonStyle(PillButtonStyle(danger: true))
        }
    }
}

/// Connectors, then skills grouped by plugin. Shared by the page above and the session detail.
struct ToolboxList: View {
    var toolbox: Toolbox
    var installed: Installed
    /// Set where skills may be switched.
    var setSkill: ((String, Bool) -> Void)?
    /// Set by the Toolbox page, which has its own tabs; nil shows a picker (the session detail).
    var forceServers: Bool?
    @State private var picked = false
    private var showServers: Bool { forceServers ?? picked }

    var body: some View {
        let servers = toolbox.servers.values.sorted { ($0.used ? 0 : 1, $0.name) < ($1.used ? 0 : 1, $1.name) }
        let groups = Dictionary(grouping: toolbox.skills) { skill in
            skill.contains(":") ? String(skill.prefix { $0 != ":" }) : ""
        }
        VStack(alignment: .leading, spacing: 10) {
            if toolbox.isEmpty { Text("Nothing was recorded here.").foregroundStyle(Theme.secondary) }
            if forceServers == nil {
            Segments(label: "Show", selection: $picked,
                     options: [(false, "Skills (\(toolbox.skills.count))"), (true, "Connectors & MCP servers (\(servers.count))")])
            }
            if showServers && !servers.isEmpty {
                Card {
                    ForEach(servers, id: \.name) { server in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(server.name).textSelection(.enabled)
                                Text(server.kind.rawValue).font(Theme.caption).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            if server.status == .needsAuth { badge("needs sign-in", Theme.danger) }
                            if server.status == .failed { badge("failed to connect", Theme.danger) }
                            if server.used { badge("used", Theme.accentText) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            ForEach(showServers ? [] : groups.keys.sorted(), id: \.self) { plugin in
                Card {
                    HStack {
                        Text(plugin.isEmpty ? "Personal, project and built-in skills" : "Plugin: \(plugin)").font(Theme.cardTitle)
                        Spacer()
                        if let info = installed.plugins[plugin] {
                            Text("\(info.version) · \(info.enabled ? "enabled" : "disabled")").font(Theme.mono(11)).foregroundStyle(Theme.secondary)
                        }
                    }
                    ForEach(groups[plugin]!.sorted(), id: \.self) { skill in
                        HStack(alignment: .top) {
                            Expandable(detail: installed.descriptions[skill] ?? "No description recorded.") {
                                Text(skill).font(Theme.mono(12))
                                Spacer()
                                if toolbox.usedSkills.contains(skill) { badge("used", Theme.accentText) }
                            }
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("/\(skill)", forType: .string)
                            } label: { Image(systemName: "doc.on.doc").foregroundStyle(Theme.secondary).padding(3).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .help("Copy /\(skill)")
                            .accessibilityLabel("Copy command for \(skill)")
                            if plugin.isEmpty, !skill.contains(" "), let setSkill {
                                let mode = installed.skillModes[skill] ?? "on"
                                if mode != "on" && mode != "off" { badge(mode, Theme.secondary) }
                                Toggle(isOn: Binding(get: { mode != "off" }, set: { setSkill(skill, $0) })) { EmptyView() }
                                    .frame(width: 46)
                                    .accessibilityLabel("Skill \(skill)")
                                    .disabled(!["on", "off"].contains(mode))
                            }
                        }
                    }
                }
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(Theme.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2).background(color.opacity(0.15), in: Capsule())
    }
}

/// What the session loaded into its context besides the conversation.
struct ContextView: View {
    var session: Session

    // About four characters make one token.
    private func estimate(_ characters: Int) -> String { "~" + Format.tokens(characters / 4) }

    var body: some View {
        let groups = session.loaded.map { (name: $0.key, items: $0.value, total: $0.value.values.reduce(0, +)) }
            .sorted { $0.total > $1.total }
        let largest = groups.first?.total ?? 0
        Card {
            Text("Measured").font(Theme.cardTitle)
            line("At the first reply", Format.tokens(session.startContext))
            line("At the latest reply", Format.tokens(session.context))
        }
        if groups.isEmpty {
            Text("This session's log does not say what was loaded.").foregroundStyle(Theme.secondary)
        } else {
            Text("Loaded besides the conversation, estimated from text length. Largest first; each row opens to show its items.")
                .font(Theme.callout).foregroundStyle(Theme.secondary)
            ForEach(groups, id: \.name) { group in
                Card {
                    Expandable(detail: detail(group.items)) {
                        line(group.name, estimate(group.total))
                    }
                    Bar(fraction: largest > 0 ? Double(group.total) / Double(largest) : 0, warns: false).accessibilityHidden(true)
                }
            }
        }
    }

    private func detail(_ items: [String: Int]) -> String {
        let sorted = items.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        var rows = sorted.prefix(15).map { "\(estimate($0.value))  \($0.key)" }
        if sorted.count > 15 { rows.append("and \(sorted.count - 15) smaller ones") }
        return rows.joined(separator: "\n")
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer()
            Text(value).font(Theme.mono(12, .semibold))
        }
        .accessibilityElement(children: .combine)
    }
}

/// The Plugins tab of the Toolbox.
struct PluginsPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A switch changes one value in your Claude Code user settings; a copy of the file is saved first. Nothing is uninstalled. New sessions pick the change up, and a project's own settings can still override it.")
                .font(Theme.callout).foregroundStyle(Theme.secondary)
            SettingsChange()
            let unused = model.snapshot.unusedPlugins()
            if !unused.isEmpty {
                Card {
                    Text("Worth a look").font(Theme.cardTitle)
                    ForEach(unused, id: \.name) { item in
                        Text("\(item.name) adds about \(Format.tokens(item.tokens)) tokens to every session and was never used.").font(Theme.callout)
                    }
                    Text("Together about \(Format.tokens(unused.reduce(0) { $0 + $1.tokens })) tokens. Switch them off below if you do not need them; plugins that work through hooks can show no use and still matter.")
                        .font(Theme.caption).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: 620)
            }
            ForEach(model.snapshot.installed.managed) { plugin in
                let usage = model.snapshot.pluginUsage(plugin.name)
                Card {
                    if let reason = plugin.locked {
                        Text(plugin.name).font(Theme.cardTitle)
                        Text(reason).font(Theme.callout).foregroundStyle(Theme.secondary)
                    } else {
                        Toggle(isOn: Binding(get: { plugin.enabled }, set: { model.setPlugin(plugin, enabled: $0) })) {
                            Text(plugin.name).font(Theme.cardTitle)
                        }
                    }
                    Text([plugin.id.hasSuffix("@synced") ? "from your claude.ai account" : plugin.id,
                          usage.characters > 0 ? "~\(Format.tokens(usage.characters / 4)) of context in lists" : nil,
                          usage.used ? "used in recorded sessions" : "no recorded use"]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.caption).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: 620)
            }
            if model.snapshot.installed.managed.isEmpty { Text("No plugins found.") }
            Text("Use and size cover skills, agents and connector tools only. A plugin that works through hooks can show no use and still matter.")
                .font(Theme.callout).foregroundStyle(Theme.secondary)
        }
    }
}
