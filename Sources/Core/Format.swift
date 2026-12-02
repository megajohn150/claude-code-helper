import Foundation

public enum Format {
    public static func money(_ value: Double) -> String {
        value > 0 && value < 0.01 ? "<$0.01" : String(format: "$%.2f", value)
    }
    public static func tokens(_ value: Int) -> String {
        value >= 1_000_000 ? String(format: "%.1fM", Double(value) / 1e6) : value >= 1000 ? "\(value / 1000)k" : "\(value)"
    }
    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        return minutes >= 60 ? "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m" : "\(minutes)m"
    }
    public static let locale = Locale(identifier: "en_GB")
    public static func date(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale))
    }
    /// The largest unit only, for a tight menu bar.
    public static func shortDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        return minutes >= 1440 ? "\(minutes / 1440)d" : minutes >= 60 ? "\(minutes / 60)h" : "\(minutes)m"
    }
    public static func shortMoney(_ value: Double) -> String { value >= 1 ? String(format: "$%.0f", value) : money(value) }
    public static func clock(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().locale(locale)) }
}
