import Core
import SwiftUI

enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }
    static let background = dynamic(0xf5f0eb, 0x1a1a1a)
    static let card = dynamic(0xfffdfa, 0x262220)
    static let sidebar = dynamic(0xede5da, 0x141312)
    static let border = dynamic(0xe4ddcf, 0x3a3633)
    static let text = dynamic(0x22201c, 0xf5f0eb)
    static let secondary = dynamic(0x6b645f, 0xa8a29e)
    static let accent = Color(.sRGB, red: 0xd9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    /// Darker orange for small text on the light background, to keep it readable.
    static let accentText = dynamic(0xa34a2e, 0xd97757)
    /// One colour per model family, on every chart and list.
    static func model(_ family: String) -> Color {
        switch family {
        case "opus": accentText
        case "sonnet": dynamic(0x2f7480, 0x6fb3c0)
        case "haiku": dynamic(0x9a7b1c, 0xe0b94f)
        default: secondary
        }
    }
    static func modelColor(forModel id: String) -> Color { model(Pricing.family(id)) }
    static let danger = dynamic(0xb3261e, 0xf2867e)

    /// Text size and density come from Settings; the main window is rebuilt when they change.
    static var scale: CGFloat { ["small": 0.9, "large": 1.15][UserDefaults.standard.string(forKey: Keys.textSize) ?? ""] ?? 1 }
    static var compact: Bool { UserDefaults.standard.string(forKey: Keys.density) == "compact" }
    static var gap: CGFloat { compact ? 10 : 14 }

    static func serif(_ size: CGFloat) -> Font { .system(size: size * scale, weight: .semibold, design: .serif) }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size * scale, weight: weight, design: .monospaced) }
    /// Card and section titles (15) and the smaller headings inside a card (13).
    static var cardTitle: Font { serif(15) }
    static var subtitle: Font { serif(13) }
    static var body: Font { .system(size: 13 * scale) }
    static var callout: Font { .system(size: 12 * scale) }
    static var caption: Font { .system(size: 10 * scale) }
    static var caption2: Font { .system(size: 10 * scale) }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.compact ? 6 : 8) { content }
            .padding(Theme.compact ? 11 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

/// Coloured dot that marks a model family.
struct ModelDot: View {
    var family: String
    var body: some View { Circle().fill(Theme.model(family)).frame(width: 8, height: 8).accessibilityHidden(true) }
}

struct Bar: View {
    var fraction: Double
    var color: Color?
    var warns = true   // false for cost shares, where "nearly full" is not a warning
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.border)
                Capsule().fill(color ?? (warns && fraction >= 0.85 ? Theme.danger : Theme.accent))
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 8)
    }
}
