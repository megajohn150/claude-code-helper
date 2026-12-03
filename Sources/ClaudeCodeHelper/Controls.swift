import Charts
import Core
import SwiftUI

// The app's own controls. All are built on Button/Toggle/TextField so VoiceOver and the keyboard still work.

struct PageTitle: View {
    var text: String
    var body: some View { Text(text).font(Theme.serif(28)).accessibilityAddTraits(.isHeader) }
}

/// A scrolling page with the standard margins.
struct Page<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.gap) {
                PageTitle(text: title)
                content
            }
            .padding(.horizontal, 28).padding(.top, 36).padding(.bottom, 28)
        }
    }
}

/// Rounded highlight behind a selectable row.
struct RowButtonStyle: ButtonStyle {
    var selected: Bool
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, selected: selected) }

    private struct Row: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hovering = false
        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(selected ? Theme.accent.opacity(0.18) : hovering || configuration.isPressed ? Theme.border.opacity(0.5) : .clear,
                            in: RoundedRectangle(cornerRadius: 10))
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .onHover { hovering = $0 }
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

struct PillButtonStyle: ButtonStyle {
    var primary = false
    var danger = false   // removes or reverts something: red text and outline
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.callout.weight(.semibold))
            .foregroundStyle(primary ? Color(.sRGB, red: 0.1, green: 0.09, blue: 0.08) : danger ? Theme.danger : Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(primary ? Theme.accent : Theme.card, in: Capsule())
            .overlay(Capsule().stroke(primary ? .clear : danger ? Theme.danger.opacity(0.6) : Theme.border))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
            .saturation(enabled ? 1 : 0)
    }
}

struct Segments<Value: Hashable>: View {
    var label: String
    @Binding var selection: Value
    var options: [(Value, String)]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.0) { value, title in
                Button { selection = value } label: {
                    Text(title).font(Theme.callout.weight(.medium)).lineLimit(1)
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .foregroundStyle(selection == value ? Theme.accentText : Theme.secondary)
                        .background(selection == value ? Theme.accent.opacity(0.18) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().stroke(Theme.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

struct SwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(configuration.isOn ? Theme.accent : Theme.border)
                    .frame(width: 34, height: 20)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(Color.white).padding(2)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A stepped slider; drag, click, arrow keys.
struct ValueSlider: View {
    var label: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var format: (Double) -> String
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    private let knob: CGFloat = 16

    private func set(_ new: Double) { value = min(max((new / step).rounded() * step, range.lowerBound), range.upperBound) }

    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { geometry in
                let track = geometry.size.width - knob
                let x = track * (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.border).frame(height: 6)
                    Capsule().fill(Theme.accent).frame(width: x + knob / 2, height: 6)
                    Circle().fill(Color.white).frame(width: knob, height: knob)
                        .overlay(Circle().stroke(focused ? Theme.accent : Theme.border, lineWidth: focused ? 3 : 1))
                        .offset(x: x)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    set(range.lowerBound + ($0.location.x - knob / 2) / track * (range.upperBound - range.lowerBound))
                })
            }
            .frame(width: 200, height: 22)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                if direction == .left || direction == .down { set(value - step) }
                if direction == .right || direction == .up { set(value + step) }
            }
            Text(format(value)).font(Theme.mono(13, .semibold)).lineLimit(1).frame(minWidth: 48, alignment: .trailing)
        }
        .opacity(enabled ? 1 : 0.45)
        .accessibilityRepresentation { Slider(value: $value, in: range, step: step) { Text(label) } }
    }
}

/// A drop-down with its list drawn in the app's style.
struct Dropdown: View {
    var label: String
    @Binding var selection: String?
    var allTitle: String? = nil   // nil: one of the options is always chosen
    var options: [(String, String)]
    var width: CGFloat = 280
    @State private var open = false
    @State private var query = ""
    @FocusState private var searching: Bool
    private static let searchFrom = 26   // hours and minutes (24 and fewer) need no search; sessions and projects do

    private var searchable: Bool { options.count >= Self.searchFrom }
    private var shown: [(String, String)] { OptionFilter.matching(options, query: query) }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.0 == selection }?.1 ?? allTitle ?? "").lineLimit(1)
                Image(systemName: "chevron.down").font(Theme.caption.weight(.bold))
            }
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityLabel(label)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                if searchable {
                    TextField("Search", text: $query)
                        .textFieldStyle(.plain).font(Theme.body).focused($searching)
                        .onSubmit { if let first = shown.first { (selection, open) = (first.0, false) } }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                        .padding([.horizontal, .top], 8)
                        .onAppear { searching = true }
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if let allTitle, query.isEmpty { row(nil, allTitle) }
                        ForEach(shown, id: \.0) { row($0.0, $0.1) }
                        if shown.isEmpty { Text("Nothing matches.").foregroundStyle(Theme.secondary).padding(8) }
                    }
                    .padding(8)
                }
            }
            .frame(width: width, height: searchable ? 360 : min(CGFloat(options.count + (allTitle == nil ? 0 : 1)) * 38 + 16, 360))
            .foregroundStyle(Theme.text)
            .background(Theme.background)
            .onDisappear { query = "" }
        }
    }

    private func row(_ value: String?, _ title: String) -> some View {
        Button(title) { (selection, open) = (value, false) }
            .buttonStyle(RowButtonStyle(selected: selection == value))
    }
}

/// A row that opens to show more text.
struct Expandable<Label: View>: View {
    var detail: String
    @ViewBuilder var label: Label
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(Theme.caption2.weight(.bold)).foregroundStyle(Theme.accentText)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "expanded" : "collapsed")
            if open {
                Text(detail).font(Theme.callout).foregroundStyle(Theme.secondary).textSelection(.enabled)
                    .padding(.leading, 18).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
    }
}

struct SpinnerStyle: ProgressViewStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 14) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                Circle().trim(from: 0, to: 0.7)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate * 360))
                    .frame(width: 28, height: 28)
            }
            configuration.label.foregroundStyle(Theme.secondary)
        }
    }
}

/// A limit as a ring with its figure inside; red from 85% like the bars.
struct RingGauge: View {
    var fraction: Double
    var text: String
    var body: some View {
        ZStack {
            Circle().stroke(Theme.border, lineWidth: 14)
            Circle().trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(fraction >= 0.85 ? Theme.danger : Theme.accent, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(text).font(Theme.mono(30, .semibold))
        }
        .frame(width: 128, height: 128).padding(4)
    }
}

/// A small "?" that opens a short explanation; keeps long notes off the page.
struct InfoButton: View {
    var text: String
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Text("?").font(Theme.caption.weight(.bold)).foregroundStyle(Theme.secondary)
                .frame(width: 20, height: 20).background(Theme.card, in: Circle()).overlay(Circle().stroke(Theme.border)).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More information").accessibilityHint(text)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Text(text).font(Theme.callout).fixedSize(horizontal: false, vertical: true)
                .padding(14).frame(width: 300, alignment: .leading)
                .foregroundStyle(Theme.text).background(Theme.background)
        }
    }
}

extension View {
    /// This control with a "?" explaining it beside it.
    func hint(_ text: String) -> some View {
        HStack(spacing: 8) { self; InfoButton(text: text) }
    }
}

/// Sits over a chart: reports the x value under the pointer (nil when it leaves) and, if given, the one clicked.
struct ChartHoverLayer<X: Plottable>: View {
    var proxy: ChartProxy
    @Binding var hovered: X?
    var onTap: ((X) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(.clear).contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let frame = proxy.plotFrame else { return }
                        hovered = proxy.value(atX: location.x - geometry[frame].origin.x)
                    case .ended: hovered = nil
                    }
                }
                .onTapGesture { location in
                    guard let frame = proxy.plotFrame, let x: X = proxy.value(atX: location.x - geometry[frame].origin.x) else { return }
                    onTap?(x)
                }
        }
    }
}

/// The small label that follows a hovered point on a chart.
struct ChartTag: View {
    var text: String
    var body: some View {
        Text(text).font(Theme.mono(11, .semibold)).foregroundStyle(Theme.text)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
    }
}
