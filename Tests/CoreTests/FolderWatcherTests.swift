import XCTest
@testable import Core

final class FolderWatcherTests: XCTestCase {
    func testReportsAChangeInsideTheFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let seen = expectation(description: "change reported")
        seen.assertForOverFulfill = false
        let watcher = FolderWatcher(path: dir.resolvingSymlinksInPath().path) { seen.fulfill() }
        XCTAssertNotNil(watcher)
        try Data("x".utf8).write(to: dir.appendingPathComponent("a.jsonl"))
        wait(for: [seen], timeout: 10)
        withExtendedLifetime(watcher) {}
    }
}
