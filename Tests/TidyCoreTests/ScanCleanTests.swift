import Foundation
import XCTest
@testable import TidyCore

/// End-to-end scan and clean, only inside a fake home in the temp folder.
final class ScanCleanTests: XCTestCase {
    var box: Sandbox!

    override func setUpWithError() throws {
        box = try Sandbox()
        try box.install("Google Chrome", "com.google.Chrome")
    }
    override func tearDown() { box.cleanup() }

    private let chrome = "Library/Caches/Google/Chrome/Default"
    private let gradle = ".gradle/caches/modules-2"

    private func settings(dryRun: Bool) -> TidySettings {
        var s = TidySettings()
        s.dryRun = dryRun
        return s
    }

    private func scan(_ settings: TidySettings, processes: ProcessSnapshot = .empty) async throws -> ScanReport {
        try await ScanEngine(env: box.env).scan(settings: settings, processes: processes, openFiles: .empty)
    }

    private func clean(_ items: [JunkItem], _ s: TidySettings, origin: CleanOrigin = .smartScan) async -> CleanResult {
        await Cleaner(env: box.env, history: HistoryStore(env: box.env)).clean(items, origin: origin, settings: s)
    }

    private func seed() throws {
        try box.file(chrome + "/data", bytes: 64 * 1024)
        try box.file(gradle + "/lib.jar", bytes: 32 * 1024)
    }

    func testCachesAreFoundAndBigDownloadsAreNotTicked() async throws {
        try seed()
        let report = try await scan(settings(dryRun: true))
        XCTAssertEqual(report.items.first { $0.ruleID == "chrome" }?.tier, .safe)
        XCTAssertEqual(report.items.first { $0.ruleID == "gradle" }?.tier, .review)
    }

    func testDryRunDeletesNothing() async throws {
        try seed()
        let s = settings(dryRun: true)
        let report = try await scan(s)
        let result = await clean(report.items, s)
        XCTAssertTrue(result.dryRun)
        XCTAssertTrue(box.exists(chrome + "/data"))
        XCTAssertTrue(box.exists(gradle + "/lib.jar"))
    }

    func testSafeGoesForGoodAndReviewGoesToTheTrash() async throws {
        try seed()
        let s = settings(dryRun: false)
        let report = try await scan(s)
        let history = HistoryStore(env: box.env)
        let result = await Cleaner(env: box.env, history: history).clean(report.items, origin: .smartScan, settings: s)
        XCTAssertFalse(box.exists(chrome))
        XCTAssertFalse(box.exists(gradle))
        XCTAssertTrue(box.exists("Library/Caches/Google/Chrome"), "the folder around it stays")
        XCTAssertGreaterThan(result.freedPermanently, 0)
        XCTAssertGreaterThan(result.movedToTrash, 0)

        // Put it back, so the test leaves nothing in the real Trash.
        let all = await history.entries()
        let entry = try XCTUnwrap(all.last)
        for item in entry.items where item.trashPath != nil {
            try await history.restore(entryID: entry.id, itemID: item.id)
        }
        XCTAssertTrue(box.exists(gradle + "/lib.jar"))
    }

    func testAlwaysUseTrashMovesSafeItemsToTheTrash() async throws {
        try box.file(chrome + "/data")
        var s = settings(dryRun: false)
        s.alwaysUseTrash = true
        let report = try await scan(s)
        let history = HistoryStore(env: box.env)
        let result = await Cleaner(env: box.env, history: history).clean(report.items, origin: .smartScan, settings: s)
        XCTAssertEqual(result.freedPermanently, 0)
        XCTAssertGreaterThan(result.movedToTrash, 0)
        let all = await history.entries()
        let entry = try XCTUnwrap(all.last)
        for item in entry.items where item.trashPath != nil {
            try await history.restore(entryID: entry.id, itemID: item.id)
        }
        XCTAssertTrue(box.exists(chrome + "/data"))
    }

    func testScheduledOriginRemovesNothing() async throws {
        try seed()
        let s = settings(dryRun: false)
        let report = try await scan(s)
        _ = await clean(report.items, s, origin: .scheduled)
        XCTAssertTrue(box.exists(chrome + "/data"), "Tidy never cleans on its own")
        XCTAssertTrue(box.exists(gradle + "/lib.jar"), "Tidy never cleans on its own")
    }

    func testReplacementAfterScanIsCaught() async throws {
        try seed()
        let s = settings(dryRun: false)
        let report = try await scan(s)
        try FileManager.default.removeItem(at: box.home.appendingPathComponent(chrome))
        try box.file(chrome + "/new.bin")
        let result = await clean(report.items, s)
        XCTAssertTrue(box.exists(chrome + "/new.bin"))
        XCTAssertGreaterThan(result.skipped.count, 0)
    }

    func testExcludedItemsAreNotScanned() async throws {
        try seed()
        var s = settings(dryRun: false)
        s.exclusions = [box.home.appendingPathComponent(chrome).path]
        let report = try await scan(s)
        XCTAssertFalse(report.items.contains { $0.ruleID == "chrome" })
    }

    func testDisabledCategoryIsSkippedByTheCleaner() async throws {
        try seed()
        var s = settings(dryRun: false)
        let report = try await scan(s)
        s.enabledCategories.remove(.browsersChat)
        _ = await clean(report.items, s)
        XCTAssertTrue(box.exists(chrome + "/data"))
    }

    func testARunningAppsCacheCannotBeRemoved() async throws {
        try seed()
        let running = ProcessSnapshot(executableNames: [], bundleIdentifiers: [], bundleNames: ["google chrome"])
        let report = try await scan(settings(dryRun: false), processes: running)
        let item = try XCTUnwrap(report.items.first { $0.ruleID == "chrome" })
        XCTAssertNotNil(item.blockedReason)
    }
}
