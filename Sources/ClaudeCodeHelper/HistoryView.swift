import Charts
import Core
import SwiftUI

/// Cost over the whole history: bars per day, week or month that scroll back in time, click one for its figures and sessions.
struct HistoryCard: View {
    @EnvironmentObject var model: AppModel
    @State private var unit = Period.Unit.day
    @State private var periods: [Period] = []
    @State private var picked: Date?     // start of the chosen period; nil: the current one
    @State private var scrollX = Date()
    @State private var hover: Date?      // the date under the pointer

    private struct Key: Equatable { var unit: Period.Unit; var replies: Int; var day: Int }
    private var key: Key { Key(unit: unit, replies: model.snapshot.timeline.count, day: Int(model.now.timeIntervalSince1970 / 86400)) }

    // How much of the history one screen shows.
    private var visible: TimeInterval { [Period.Unit.day: 30.0, .week: 26 * 7, .month: 365][unit]! * 86400 }
    private var selected: Period? { periods.first { $0.start == picked } ?? periods.last }
    private var hovered: Period? { hover.flatMap { date in periods.last { $0.start <= date && date < $0.end } } }

    var body: some View {
        Card {
            HStack {
                Text("History, API prices").font(Theme.cardTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Segments(label: "Period", selection: $unit, options: [(.day, "Days"), (.week, "Weeks"), (.month, "Months")]).frame(width: 220)
            }
            chart
            legend
            if let selected { detail(selected) }
        }
        .task(id: key) {
            periods = model.snapshot.periods(unit, now: model.now)
            if let last = periods.last, picked == nil || !periods.contains(where: { $0.start == picked }) {
                picked = nil
                scrollX = last.end.addingTimeInterval(-visible)
            }
        }
        .onChange(of: unit) { picked = nil }
    }

    private var chart: some View {
        Chart {
            ForEach(periods) { period in
                ForEach(Self.families.filter { period.families[$0] != nil }, id: \.self) { family in
                    BarMark(x: .value("Period", period.start, unit: unit.component), y: .value("USD", period.families[family] ?? 0))
                        .foregroundStyle(Theme.model(family))
                        .opacity(period.start == selected?.start ? 1 : 0.6)
                }
                if let hovered, hovered.start == period.start {
                    RuleMark(x: .value("Period", period.start, unit: unit.component)).lineStyle(StrokeStyle(lineWidth: 0))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            ChartTag(text: "\(short(period)) · \(Format.money(period.cost))" + split(period))
                        }
                }
            }
        }
        .chartScrollableAxes(.horizontal)
        .chartXVisibleDomain(length: visible)
        .chartScrollPosition(x: $scrollX)
        .chartXAxis {
            AxisMarks(values: .stride(by: unit.component, count: unit == .day ? 7 : unit == .week ? 4 : 1)) { _ in
                AxisGridLine().foregroundStyle(Theme.border)
                AxisValueLabel(format: unit == .month ? .dateTime.month(.abbreviated).year() : .dateTime.day().month(.abbreviated))
                    .foregroundStyle(Theme.secondary).font(Theme.mono(10))
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine().foregroundStyle(Theme.border)
                AxisValueLabel { Text(Format.compactMoney(Double(value.as(Int.self) ?? 0))).foregroundStyle(Theme.secondary).font(Theme.mono(10)) }
            }
        }
        .chartOverlay { proxy in
            ChartHoverLayer(proxy: proxy, hovered: $hover) { date in picked = periods.last { $0.start <= date }?.start }
        }
        .frame(height: 180)
        .environment(\.locale, Format.locale)
        .accessibilityLabel("Cost history")
    }

    private static let families = ["opus", "sonnet", "haiku", "other"]

    private func split(_ period: Period) -> String {
        let parts = Self.families.compactMap { family in period.families[family].map { "\(family.capitalized) \(Format.money($0))" } }
        return parts.count > 1 ? "\n" + parts.joined(separator: " · ") : ""
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(Self.families.filter { family in periods.contains { $0.families[family] != nil } }, id: \.self) { family in
                HStack(spacing: 5) { ModelDot(family: family); Text(family.capitalized) }
            }
        }
        .font(Theme.caption).foregroundStyle(Theme.secondary)
    }

    private func short(_ period: Period) -> String {
        let day = period.start.formatted(.dateTime.day().month(.abbreviated).locale(Format.locale))
        switch unit {
        case .day: return day
        case .week: return "Week of " + day
        case .month: return period.start.formatted(.dateTime.month(.abbreviated).year().locale(Format.locale))
        }
    }

    private func title(_ period: Period) -> String {
        switch unit {
        case .day: period.start.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Format.locale))
        case .week: "Week of " + period.start.formatted(.dateTime.day().month(.wide).locale(Format.locale))
        case .month: period.start.formatted(.dateTime.month(.wide).year().locale(Format.locale))
        }
    }

    private func move(_ offset: Int) {
        guard let current = selected, let index = periods.firstIndex(of: current), periods.indices.contains(index + offset) else { return }
        let target = periods[index + offset]
        picked = target.start
        if target.start < scrollX || target.end > scrollX.addingTimeInterval(visible) { scrollX = target.start.addingTimeInterval(-visible / 2) }
    }

    @ViewBuilder private func detail(_ period: Period) -> some View {
        let index = periods.firstIndex(of: period) ?? 0
        let before = index > 0 ? periods[index - 1] : nil
        let titles = Dictionary(model.snapshot.sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                arrow("chevron.left", "Earlier", enabled: index > 0) { move(-1) }
                Text(title(period)).font(Theme.cardTitle)
                arrow("chevron.right", "Later", enabled: index < periods.count - 1) { move(1) }
                Spacer()
                Text(Format.money(period.cost)).font(Theme.mono(20, .semibold))
            }
            HStack(spacing: 16) {
                Text("\(period.sessions.count) \(period.sessions.count == 1 ? "session" : "sessions")")
                if let before {
                    Text("previous \(unit.rawValue) \(Format.money(before.cost))" + (before.cost > 0
                        ? String(format: " (%+.0f%%)", (period.cost / before.cost - 1) * 100) : ""))
                }
            }
            .font(Theme.callout).foregroundStyle(Theme.secondary)
            ForEach(period.sessions.prefix(6), id: \.session) { share in
                if let session = titles[share.session] {
                    Button { model.open(session: session.id) } label: {
                        HStack {
                            Text(session.title).lineLimit(1)
                            Spacer()
                            Text(Format.money(share.cost)).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.accentText)
                            Image(systemName: "chevron.right").font(Theme.caption2).foregroundStyle(Theme.secondary)
                        }
                        .padding(.vertical, 3).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if period.sessions.count > 6 {
                Text("and \(period.sessions.count - 6) more").font(Theme.caption).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(Theme.caption.weight(.bold)).foregroundStyle(Theme.secondary)
                .frame(width: 24, height: 24).background(Theme.card, in: Circle()).overlay(Circle().stroke(Theme.border))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.3).disabled(!enabled).accessibilityLabel(label)
    }
}
