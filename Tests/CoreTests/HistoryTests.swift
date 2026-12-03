import XCTest
@testable import Core

final class HistoryTests: XCTestCase {
    func testPeriodsIncludeEmptyOnesAndSplitBySession() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00Z")! }
        func entry(_ day: String, _ cost: Double, _ session: String) -> Entry {
            Entry(date: at(day), cost: cost, model: "m", onSonnet: 0, session: session, tokens: Tokens(), sidechain: false, advisor: false)
        }
        var snapshot = Snapshot()
        snapshot.timeline = [entry("2026-10-30", 1, "a"), entry("2026-10-31", 2, "b"), entry("2026-10-31", 3, "a"), entry("2026-12-02", 4, "c")]

        let months = snapshot.periods(.month, now: at("2026-12-02"), calendar: calendar)
        XCTAssertEqual(months.map(\.cost), [6, 0, 4], "October, an empty November, December")
        XCTAssertEqual(months[0].sessions, [.init(session: "a", cost: 4), .init(session: "b", cost: 2)])

        let weeks = snapshot.periods(.week, now: at("2026-12-02"), calendar: calendar)
        XCTAssertEqual(weeks.first?.cost, 6)
        XCTAssertEqual(weeks.last?.cost, 4)
        XCTAssertEqual(weeks.reduce(0) { $0 + $1.cost }, 10)
        XCTAssertEqual(snapshot.periods(.day, now: at("2026-12-02"), calendar: calendar).count, 34)
        XCTAssertEqual(snapshot.cost(from: at("2026-10-31"), to: at("2026-12-02")), 5, "end excluded")
        XCTAssertEqual(Snapshot().periods(.day, now: Date()), [])
    }

    func testFamiliesSplitAPeriodByModel() {
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00Z")! }
        func entry(_ cost: Double, _ model: String) -> Entry {
            Entry(date: at("2026-12-02"), cost: cost, model: model, onSonnet: 0, session: "a", tokens: Tokens(), sidechain: false, advisor: false)
        }
        var snapshot = Snapshot()
        snapshot.timeline = [entry(3, "claude-opus-5-5"), entry(1, "claude-opus-4-1"), entry(2, "claude-haiku-5-5"), entry(1, "mystery")]
        let day = snapshot.periods(.day, now: at("2026-12-02")).last!
        XCTAssertEqual(day.families, ["opus": 4, "haiku": 2, "other": 1])
        XCTAssertEqual(Pricing.family("claude-sonnet-5-5"), "sonnet")
    }
}
