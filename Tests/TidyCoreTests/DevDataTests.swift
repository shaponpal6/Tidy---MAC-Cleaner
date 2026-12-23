import Foundation
import XCTest
@testable import TidyCore

final class DevDataTests: XCTestCase {
    var box: Sandbox!
    override func setUpWithError() throws { box = try Sandbox() }
    override func tearDown() { box.cleanup() }

    func testBinaryLogNames() {
        XCTAssertTrue(DevDataTracker.isBinaryLog("binlog.000012"))
        XCTAssertTrue(DevDataTracker.isBinaryLog("mysql-bin.000001"))
        XCTAssertFalse(DevDataTracker.isBinaryLog("binlog.index"))
        XCTAssertFalse(DevDataTracker.isBinaryLog("mysql.ibd"))
        XCTAssertFalse(DevDataTracker.isBinaryLog("undo_001"))
    }

    func testLogsAndDatabaseAreCountedApartAndGrowthIsShown() throws {
        try box.file("_system/opt/homebrew/var/mysql/binlog.000001", bytes: 64 * 1024)
        try box.file("_system/opt/homebrew/var/mysql/mysql.ibd", bytes: 32 * 1024)
        let tracker = DevDataTracker(env: box.env)
        let start = Date().addingTimeInterval(-86_400)
        let first = tracker.measure(now: start, minimumBytes: 1)
        XCTAssertEqual(first.map(\.id), ["mysql.binlog", "mysql.data"])
        XCTAssertNil(first[0].change)

        try box.file("_system/opt/homebrew/var/mysql/binlog.000002", bytes: 64 * 1024)
        let second = tracker.measure(minimumBytes: 1)
        let logs = try XCTUnwrap(second.first { $0.id == "mysql.binlog" })
        XCTAssertGreaterThan(try XCTUnwrap(logs.change), 0)
        XCTAssertEqual(second.first { $0.id == "mysql.data" }?.change, 0)
        XCTAssertTrue(box.exists("_system/opt/homebrew/var/mysql/binlog.000001"))
    }
}
