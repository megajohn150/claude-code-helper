import Core
import SwiftUI

struct ScheduleView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Keys.schedule) private var saved: Data?
    @AppStorage(Keys.notifyMissed) private var notifyMissed = false
    @AppStorage(Keys.liveLimits) private var liveLimits = false
    @State private var copied = false
    @State private var blocked = false

    private var schedule: Binding<Schedule> {
        Binding(get: { Schedule(data: saved) }, set: { saved = try? JSONEncoder().encode($0); copied = false })
    }
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    var body: some View {
        let current = Schedule(data: saved)
        let once = current.upcoming(now: model.now)
        let request = current.request(timeZone: TimeZone.current.identifier, now: model.now)
        let disables = request.hasPrefix("Disable")
        Page(title: "Schedule") {
            Text("A 5-hour window starts with the first message after the previous one ended. A scheduled cloud task can send that message at a chosen time, also while this Mac is off. This page works out the times; you paste the request into Claude, which creates the tasks.")
                .font(.callout).foregroundStyle(Theme.secondary).frame(maxWidth: 620, alignment: .leading)
            card("Days") {
                ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { weekday in
                    row(Self.weekdays[weekday - 1], Binding(get: { schedule.wrappedValue.days[weekday] ?? Schedule.Day() },
                                                            set: { schedule.wrappedValue.days[weekday] = $0 }))
                }
            }
            card("Tomorrow only") { oneOff(current) }
            card("Reset") {
                HStack {
                    Text("Reset this long after work starts")
                    Spacer()
                    ValueSlider(label: "Time from start of work to reset",
                                value: Binding(get: { Double(current.offset) }, set: { schedule.wrappedValue.offset = Int($0) }),
                                range: 30...270, step: 10) { Format.duration($0 * 60) }
                }
            }
            card("Cloud tasks") {
                if current.needsRestore(now: model.now) {
                    Text("The cloud tasks still follow a one-off day. Copy the request again to put the weekly tasks back.")
                        .foregroundStyle(Theme.danger)
                }
                if current.runs.isEmpty {
                    Text("No weekday is switched on.").foregroundStyle(Theme.secondary)
                }
                if !current.runs.isEmpty || once != nil {
                    if once != nil { Text("Weekly:").foregroundStyle(Theme.secondary) }
                    ForEach(current.runs, id: \.minute) { run in
                        let blocked = current.collisions.contains(run)
                        Text("\(Self.weekdays[run.weekday - 1]) \(Self.clock(run.time))" + (blocked ? " · opens nothing, an earlier window is still open" : ""))
                            .font(Theme.mono(12)).foregroundStyle(blocked ? Theme.danger : Theme.text)
                    }
                    if let next = current.occurrences(around: model.now).first(where: { $0.sent > model.now }) {
                        Text("Next message \(Format.date(next.sent)), reset expected \(Format.date(next.reset)).")
                        // A window counts from the message rounded down to 10 minutes; the log estimate does not round.
                        if let reset = model.fiveHour.resets,
                           case let open = model.fiveHour.estimated ? Date(timeIntervalSince1970: floor(reset.timeIntervalSince1970 / 600) * 600) : reset,
                           open > next.sent {
                            Text("The window open now\(model.fiveHour.estimated ? " (estimated)" : "") ends \(Format.date(open)), after that message, so it will open nothing.")
                                .foregroundStyle(Theme.danger)
                        }
                    }
                }
                Button(copied ? "Copied" : disables ? "Copy request to disable the tasks" : "Copy request for Claude") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(request, forType: .string)
                    var updated = current
                    updated.copied(now: model.now)
                    schedule.wrappedValue = updated
                    copied = true
                }
                .buttonStyle(PillButtonStyle(primary: true))
                Text("Paste it into a new Claude Code session. Do this again after every change here: the app cannot see or change the tasks itself. Each run uses a little of your limit, and may start some minutes late.")
                    .font(.callout).foregroundStyle(Theme.secondary)
            }
            card("Open a window now") { OpenWindowForm() }
            card("Task after the next reset") { QueuedTaskForm() }
            card("Check") {
                Toggle("Notify me when the schedule needs attention", isOn: $notifyMissed)
                Text(liveLimits ? "A window that did not open (compared 15 minutes after each message), and a one-off day that is over. The app has to be running."
                     : "A one-off day that is over. To also hear about a window that did not open, switch on live limit percentages in Settings.")
                    .font(.callout).foregroundStyle(Theme.secondary)
                if blocked {
                    Text("Notifications are not allowed. Turn them on for Claude Code Helper in System Settings.")
                        .font(.callout).foregroundStyle(Theme.accentText)
                }
            }
        }
        .toggleStyle(SwitchStyle())
        .task(id: notifyMissed) { blocked = notifyMissed ? await !Notifier.shared.authorize() : false }
    }

    @ViewBuilder private func oneOff(_ current: Schedule) -> some View {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: model.now))!
        if let once = current.upcoming(now: model.now) {
            let name = once.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(Format.locale))
            Text("\(name) follows this instead of its weekly row.")
            row("Messages", Binding(get: { schedule.wrappedValue.once?.day ?? once.day },
                                    set: { schedule.wrappedValue.once?.day = $0 }))
            let blocked = current.blockedOnce(now: model.now)
            let sends = current.onceSends(now: model.now)
            if sends.isEmpty { Text("No message for that day.").font(Theme.mono(12)) }
            ForEach(sends, id: \.self) { sent in
                let note = sent <= model.now ? " · already past, will not be sent"
                    : blocked.contains(sent) ? " · opens nothing, an earlier window is still open" : ""
                Text(Format.date(sent) + note).font(Theme.mono(12)).foregroundStyle(note.isEmpty ? Theme.text : Theme.danger)
            }
            Button("Remove") { schedule.wrappedValue.once = nil }.buttonStyle(PillButtonStyle())
            Text("Copy the request below. The same request leaves this weekday out of the weekly tasks, so copy it once more after that day.")
                .font(.callout).foregroundStyle(Theme.secondary)
        } else {
            Text("A day off or different hours, once. The weekly days stay as they are.")
                .font(.callout).foregroundStyle(Theme.secondary)
            Button("Plan tomorrow differently") {
                let day = current.days[calendar.component(.weekday, from: tomorrow)] ?? Schedule.Day()
                schedule.wrappedValue.once = Schedule.Once(date: tomorrow, day: day)
            }
            .buttonStyle(PillButtonStyle())
        }
    }

    private func row(_ name: String, _ day: Binding<Schedule.Day>) -> some View {
        let part = { (get: @escaping (Int) -> Int, set: @escaping (Int, Int) -> Int) in
            Binding<String?>(get: { String(get(day.wrappedValue.time)) },
                             set: { if let new = $0.flatMap(Int.init) { day.wrappedValue.time = set(day.wrappedValue.time, new) } })
        }
        let windows = Binding(get: { day.wrappedValue.windows ?? 1 }, set: { day.wrappedValue.windows = $0 })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Toggle(name, isOn: day.on).frame(width: 150)
                Group {
                    Segments(label: "\(name): the time is", selection: day.fromStart, options: [(true, "Work starts"), (false, "Reset at")])
                        .frame(width: 210)
                    Dropdown(label: "\(name) hour", selection: part({ $0 / 60 }, { $1 * 60 + $0 % 60 }),
                             options: (0..<24).map { (String($0), String(format: "%02d", $0)) }, width: 90)
                    Text(":")
                    Dropdown(label: "\(name) minutes", selection: part({ $0 % 60 }, { $0 / 60 * 60 + $1 }),
                             options: stride(from: 0, to: 60, by: 10).map { (String($0), String(format: "%02d", $0)) }, width: 90)
                }
                .disabled(!day.wrappedValue.on)
                .opacity(day.wrappedValue.on ? 1 : 0.45)
            }
            if day.wrappedValue.on {
                HStack(spacing: 12) {
                    Text("Windows in a row").font(.callout).foregroundStyle(Theme.secondary)
                    Segments(label: "\(name): windows in a row", selection: windows, options: (1...4).map { ($0, String($0)) })
                        .frame(width: 210)
                }
                .padding(.leading, 162)
            }
        }
    }

    private static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    private func card(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        Card {
            Text(title).font(Theme.serif(15)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content() }
        }
        .frame(maxWidth: 620)
    }
}

/// Composes a request for a one-time task after the open window ends. Nothing runs from here.
private struct QueuedTaskForm: View {
    @EnvironmentObject var model: AppModel
    @State private var prompt = ""
    @State private var project: String?
    @State private var copied = false

    var body: some View {
        if let time = QueuedTask.time(after: model.fiveHour, now: model.now) {
            Text("Runs \(Format.date(time))\(model.fiveHour.estimated ? " (reset estimated)" : ""), while the Claude app is open and the Mac awake.")
            Dropdown(label: "Folder", selection: $project, allTitle: "No folder",
                     options: model.snapshot.projects.filter { !$0.id.isEmpty }.map { ($0.id, $0.name) })
            TextField("What should Claude do?", text: $prompt, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(3...8).padding(10)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                .onChange(of: prompt) { copied = false }
            Button(copied ? "Copied" : "Copy task request for Claude") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(QueuedTask.request(prompt: prompt, folder: project ?? "", at: time), forType: .string)
                copied = true
            }
            .buttonStyle(PillButtonStyle(primary: true))
            .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .onChange(of: project) { copied = false }
            Text("Paste it into Claude Code. The task asks for permissions as usual, so it can stop and wait for you.")
                .font(.callout).foregroundStyle(Theme.secondary)
        } else {
            Text("No window is open, so there is no reset to wait for.").foregroundStyle(Theme.secondary)
        }
    }
}
