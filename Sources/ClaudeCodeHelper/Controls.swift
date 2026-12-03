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
            LazyVStack(alignment: .leading, spacing: 14) {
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
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(primary ? Color(.sRGB, red: 0.1, green: 0.09, blue: 0.08) : Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(primary ? Theme.accent : Theme.card, in: Capsule())
            .overlay(Capsule().stroke(primary ? .clear : Theme.border))
            .opacity(configuration.isPressed ? 0.7 : 1)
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
                    Text(title).font(.callout.weight(.medium)).lineLimit(1)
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

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.0 == selection }?.1 ?? allTitle ?? "").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityLabel(label)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ScrollView {
                LazyVStack(spacing: 2) {
                    if let allTitle { row(nil, allTitle) }
                    ForEach(options, id: \.0) { row($0.0, $0.1) }
                }
                .padding(8)
            }
            .frame(width: width, height: min(CGFloat(options.count + (allTitle == nil ? 0 : 1)) * 38 + 16, 360))
            .foregroundStyle(Theme.text)
            .background(Theme.background)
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
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Theme.accentText)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "expanded" : "collapsed")
            if open {
                Text(detail).font(.callout).foregroundStyle(Theme.secondary).textSelection(.enabled)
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
            Circle().stroke(Theme.border, lineWidth: 12)
            Circle().trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(fraction >= 0.85 ? Theme.danger : Theme.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(text).font(Theme.mono(24, .semibold))
        }
        .frame(width: 92, height: 92).padding(4)
    }
}

/// Two views side by side in the ratio first:second, as tall as the taller one.
struct Split: Layout {
    var first: CGFloat, second: CGFloat, spacing: CGFloat

    private func widths(_ total: CGFloat) -> (CGFloat, CGFloat) {
        let room = max(0, total - spacing)
        return (room * first / (first + second), room * second / (first + second))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2, let total = proposal.width else { return .zero }
        let w = widths(total)
        let height = max(subviews[0].sizeThatFits(ProposedViewSize(width: w.0, height: nil)).height,
                         subviews[1].sizeThatFits(ProposedViewSize(width: w.1, height: nil)).height)
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let w = widths(bounds.width)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: w.0, height: bounds.height))
        subviews[1].place(at: CGPoint(x: bounds.minX + w.0 + spacing, y: bounds.minY), proposal: ProposedViewSize(width: w.1, height: bounds.height))
    }
}
