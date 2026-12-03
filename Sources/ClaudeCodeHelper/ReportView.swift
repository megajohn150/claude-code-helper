import Core
import SwiftUI

/// The "This week" tab of Statistics: the last 7 days and the all-time records.
struct ReportPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let report = model.snapshot.report(now: model.now)
        let records = model.snapshot.records()
        VStack(alignment: .leading, spacing: 12) {
            Card {
                Text("Last 7 days, API prices").font(Theme.serif(15))
                Text(Format.money(report.cost)).font(Theme.mono(32, .semibold))
                Text("\("previous 7 days") \(Format.money(report.previous))").font(Theme.callout).foregroundStyle(Theme.secondary)
                ForEach(report.byModel, id: \.model) { entry in
                    line(Pricing.displayName(entry.model), entry.cost)
                    Bar(fraction: report.cost > 0 ? entry.cost / report.cost : 0, warns: false).accessibilityHidden(true)
                }
            }
            if report.cost - report.onSonnet >= 0.01 {
                Card {
                    Text("Model choice").font(Theme.serif(15))
                    Text("The same tokens on Sonnet would have cost \(Format.money(report.onSonnet)), \(Format.money(report.cost - report.onSonnet)) less.")
                    Text("An upper bound on the saving: Sonnet may need more turns, or not manage the hardest work. Try it for routine tasks.")
                        .font(Theme.callout).foregroundStyle(Theme.secondary)
                }
            }
            if !report.sessions.isEmpty {
                Card {
                    Text("Most expensive sessions this week").font(Theme.serif(15))
                    ForEach(report.sessions, id: \.session.id) { line($0.session.title, $0.cost) }
                }
            }
            Card {
                Text("Records, all time").font(Theme.serif(15))
                if let day = records.day {
                    line("Busiest day, \(day.day.formatted(.dateTime.day().month(.abbreviated).locale(Format.locale)))", day.cost)
                }
                if let session = records.session { line("Session: \(session.title)", session.cost) }
                if let top = records.message { line("Message: \(top.message.text ?? top.session.title)", top.message.cost) }
                if records.day == nil { Text("No history found yet.") }
            }
        }
    }

    private func line(_ title: String, _ cost: Double) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer()
            Text(Format.money(cost)).font(Theme.mono(12, .semibold))
        }
        .accessibilityElement(children: .combine)
    }
}
