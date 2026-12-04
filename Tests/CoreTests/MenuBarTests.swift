import XCTest
@testable import Core


final class MenuBarTests: XCTestCase {
    func testTitleDetailAndOrder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let data = MenuBarData(fiveHour: LimitWindow(percent: 3, resets: now + 4 * 3600 + 45 * 60, estimated: false),
                               week: LimitWindow(percent: nil, resets: nil, estimated: true),
                               today: 21.03, month: 400, window: 1, weekCost: 90, latest: nil, working: 1, waiting: 1, now: now)
        var config = MenuBarConfig.legacy(percent: true, countdown: true, cost: true)
        XCTAssertEqual(config.title(data), "3% · 4h 45m · $21.03", "the first version's look")
        config.set(.fiveHourReset) { $0.detail = .short }
        config.set(.todayCost) { $0.detail = .full }
        config.separator = .bar
        XCTAssertEqual(config.title(data), "3% | 4h | Today $21.03")
        config.move(.todayCost, by: -2)
        XCTAssertEqual(config.title(data), "Today $21.03 | 3% | 4h")
        config.set(.weekReset) { $0.on = true }   // unknown reset: skipped
        config.set(.sessionCost) { $0.on = true } // no session yet: skipped
        config.set(.activity) { $0.on = true; $0.detail = .full }
        XCTAssertEqual(config.title(data), "Today $21.03 | 3% | 4h | 1 working, 1 waiting")
    }

    func testNormalizeAndStorage() throws {
        var config = MenuBarConfig(items: [.init(.todayCost, on: true), .init(.todayCost)], left: 99, right: -3)
        XCTAssertEqual(config.items.count, MenuBarConfig.Kind.allCases.count)
        XCTAssertEqual([config.left, config.right], [MenuBarConfig.maxMargin, 0])
        config.move(.todayCost, by: -1)   // already first: no change
        XCTAssertEqual(config.items[0].kind, .todayCost)
        XCTAssertEqual(try JSONDecoder().decode(MenuBarConfig.self, from: JSONEncoder().encode(config)), config)
    }
}

final class FormatTests: XCTestCase {
    func testMoney() {
        XCTAssertEqual(Format.money(0), "$0.00")
        XCTAssertEqual(Format.money(0.004), "<$0.01")
        XCTAssertEqual(Format.money(1836.714), "$1,836.71")
        XCTAssertEqual(Format.money(1_234_567.5), "$1,234,567.50")
    }

    func testCompactMoney() {
        XCTAssertEqual(Format.compactMoney(0), "$0")
        XCTAssertEqual(Format.compactMoney(100), "$100")
        XCTAssertEqual(Format.compactMoney(999.4), "$999.40")
        XCTAssertEqual(Format.compactMoney(1000), "$1k")
        XCTAssertEqual(Format.compactMoney(1836), "$1.8k")
        XCTAssertEqual(Format.compactMoney(12_345), "$12.3k")
        XCTAssertEqual(Format.compactMoney(1_234_567), "$1.2M")
        XCTAssertEqual(Format.shortMoney(21.03), "$21")
        XCTAssertEqual(Format.shortMoney(1836), "$1.8k")
    }
}

final class LoadProgressTests: XCTestCase {
    private final class Seen: @unchecked Sendable {
        let lock = NSLock()
        var calls: [[Int]] = []
        func add(_ done: Int, _ total: Int) { lock.lock(); calls.append([done, total]); lock.unlock() }
    }

    func testProgressCountsFilesAndEndsAtTheTotal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cch-progress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for i in 0..<25 { try Data("{}\n".utf8).write(to: root.appendingPathComponent("s\(i).jsonl")) }
        let seen = Seen()
        _ = await TranscriptStore(root: root, cacheURL: nil).refresh(progress: { seen.add($0, $1) })
        XCTAssertEqual(seen.calls.map { $0[1] }, Array(repeating: 25, count: seen.calls.count))
        XCTAssertEqual(seen.calls.first, [0, 25])
        XCTAssertEqual(seen.calls.last, [25, 25])
        XCTAssertEqual(seen.calls.map { $0[0] }, seen.calls.map { $0[0] }.sorted())
    }
}

final class OptionFilterTests: XCTestCase {
    func testMatching() {
        let options = [("a", "12 Dec · Fix the Login"), ("b", "3 Dec · Zażółć"), ("c", "Statistics tabs")]
        XCTAssertEqual(OptionFilter.matching(options, query: "").count, 3)
        XCTAssertEqual(OptionFilter.matching(options, query: "login").map(\.0), ["a"])
        XCTAssertEqual(OptionFilter.matching(options, query: "dec fix").map(\.0), ["a"], "every word must match")
        XCTAssertEqual(OptionFilter.matching(options, query: "zazolc").map(\.0), ["b"], "accents are ignored")
        XCTAssertEqual(OptionFilter.matching(options, query: "nothing").count, 0)
    }
}

final class MenuBarIconTests: XCTestCase {
    func testRingIconRoundTrips() throws {
        var config = MenuBarConfig.legacy(percent: true, countdown: false, cost: false)
        config.icon = .ring
        XCTAssertEqual(try JSONDecoder().decode(MenuBarConfig.self, from: JSONEncoder().encode(config)).icon, .ring)
        XCTAssertNil(MenuBarConfig.Icon.ring.symbol)
    }

    func testFloatingDefault() {
        let config = MenuBarConfig.floatingDefault
        XCTAssertEqual(config.items.filter(\.on).map(\.kind), [.fiveHourPercent, .fiveHourReset, .weekPercent, .todayCost, .context])
        XCTAssertTrue(config.items.allSatisfy { $0.detail == .full })
    }

    func testOldIconNameStillLoads() throws {
        var config = MenuBarConfig.legacy(percent: true, countdown: false, cost: false)
        config.icon = .bolt
        let json = try String(decoding: JSONEncoder().encode(config), as: UTF8.self).replacingOccurrences(of: "\"bolt\"", with: "\"sparkle\"")
        XCTAssertEqual(try JSONDecoder().decode(MenuBarConfig.self, from: Data(json.utf8)).icon, .claude)
    }
}

final class WeekTodayTests: XCTestCase {
    func testTodayShare() {
        var data = MenuBarData(fiveHour: LimitWindow(percent: 1, resets: nil, estimated: false), week: LimitWindow(percent: 10, resets: nil, estimated: false),
                               today: 0, month: 0, window: 0, weekCost: 0, latest: nil, working: 0, waiting: 0, now: Date(), day: (10, 16))
        var config = MenuBarConfig(items: [.init(.weekToday, on: true, detail: .short)])
        XCTAssertEqual(config.title(data), "10/16%")
        config.set(.weekToday) { $0.detail = .full }
        XCTAssertEqual(config.title(data), "Today 10/16% of the weekly limit")
        data.day = nil
        XCTAssertEqual(config.title(data), "")
    }
}
