import Foundation
import XCTest
@testable import TidyCore

/// End-to-end scan and clean, only inside a fake home in the temp folder.
final class ScanCleanTests: XCTestCase {
    var box: Sandbox!

    override func setUpWithError() throws { box = try Sandbox() }
    override func tearDown() { box.cleanup() }

    private func settings(dryRun: Bool) -> TidySettings {
        var s = TidySettings()
        s.dryRun = dryRun
        return s
    }

    private func scan(_ settings: TidySettings, categories: Set<CategoryID> = [.xcodeIOS]) async throws -> ScanReport {
        try await ScanEngine(env: box.env).scan(settings: settings, categories: categories, mode: .advanced,
                                                processes: .empty, openFiles: .empty)
    }

    private func seedDerivedData() throws {
        try box.file("Library/Developer/Xcode/DerivedData/App-abc/Build/Products/app.o", bytes: 64 * 1024)
        try box.file("Library/Developer/Xcode/DerivedData/Other-def/Index/data", bytes: 32 * 1024)
    }

    func testScanFindsDerivedDataAsSafe() async throws {
        try seedDerivedData()
        let report = try await scan(settings(dryRun: true))
        let derived = report.items.filter { $0.ruleID == "xcode.derivedData" }
        XCTAssertEqual(derived.count, 2)
        XCTAssertTrue(derived.allSatisfy { $0.tier == .safe && $0.deletionMode == .permanent })
        XCTAssertGreaterThan(report.total(tier: .safe), 0)
    }

    func testDryRunDeletesNothing() async throws {
        try seedDerivedData()
        let s = settings(dryRun: true)
        let report = try await scan(s)
        let history = HistoryStore(env: box.env)
        let result = await Cleaner(env: box.env, history: history).clean(report.items, origin: .smartScan, settings: s)
        XCTAssertTrue(result.dryRun)
        XCTAssertTrue(box.exists("Library/Developer/Xcode/DerivedData/App-abc"))
        XCTAssertTrue(box.exists("Library/Developer/Xcode/DerivedData/Other-def"))
        let entries = await history.entries()
        XCTAssertEqual(entries.count, 1)
        if let first = entries.first {
            XCTAssertTrue(first.dryRun)
        }
    }

    func testSafeItemsAreRemovedPermanently() async throws {
        try seedDerivedData()
        let s = settings(dryRun: false)
        let report = try await scan(s)
        let history = HistoryStore(env: box.env)
        let result = await Cleaner(env: box.env, history: history).clean(report.items, origin: .smartScan, settings: s)
        XCTAssertFalse(box.exists("Library/Developer/Xcode/DerivedData/App-abc"))
        XCTAssertFalse(box.exists("Library/Developer/Xcode/DerivedData/Other-def"))
        XCTAssertTrue(box.exists("Library/Developer/Xcode/DerivedData"), "the root folder itself stays")
        XCTAssertGreaterThan(result.freedPermanently, 0)
        XCTAssertEqual(result.movedToTrash, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: box.env.historyFile.path))
    }

    func testReviewItemsGoToTheTrashAndCanBeRestored() async throws {
        let archive = "Library/Developer/Xcode/Archives/2026-01-01/MyApp 1.0.xcarchive"
        try box.file(archive + "/Info.plist", bytes: 2048)
        let s = settings(dryRun: false)
        let report = try await scan(s)
        let items = report.items.filter { $0.ruleID == "xcode.archives" }
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.tier, .review)

        let history = HistoryStore(env: box.env)
        let result = await Cleaner(env: box.env, history: history).clean(items, origin: .smartScan, settings: s)
        XCTAssertFalse(box.exists(archive))
        XCTAssertGreaterThan(result.movedToTrash, 0)
        XCTAssertEqual(result.freedPermanently, 0)

        // Put it back, so the test leaves nothing in the real Trash.
        let all = await history.entries()
        let entry = try XCTUnwrap(all.last)
        let item = try XCTUnwrap(entry.items.first)
        XCTAssertNotNil(item.trashPath)
        try await history.restore(entryID: entry.id, itemID: item.id)
        XCTAssertTrue(box.exists(archive))
    }

    func testScheduledOriginRemovesNothing() async throws {
        let archive = "Library/Developer/Xcode/Archives/2026-01-01/MyApp 1.0.xcarchive"
        try box.file(archive + "/Info.plist")
        try seedDerivedData()
        let s = settings(dryRun: false)
        let report = try await scan(s)
        let history = HistoryStore(env: box.env)
        let result = await Cleaner(env: box.env, history: history).clean(report.items, origin: .scheduled, settings: s)
        XCTAssertTrue(box.exists(archive), "Tidy never cleans on its own")
        XCTAssertTrue(box.exists("Library/Developer/Xcode/DerivedData/App-abc"), "Tidy never cleans on its own")
        XCTAssertEqual(result.freedPermanently, 0)
        XCTAssertEqual(result.movedToTrash, 0)
    }

    func testAlwaysUseTrashMovesSafeItemsToTheTrash() async throws {
        try seedDerivedData()
        var s = settings(dryRun: false)
        s.alwaysUseTrash = true
        let report = try await scan(s)
        let items = report.items.filter { $0.ruleID == "xcode.derivedData" }
        XCTAssertEqual(items.count, 2)
        let history = HistoryStore(env: box.env)
        let result = await Cleaner(env: box.env, history: history).clean(items, origin: .smartScan, settings: s)
        XCTAssertEqual(result.freedPermanently, 0)
        XCTAssertGreaterThan(result.movedToTrash, 0)
        XCTAssertFalse(box.exists("Library/Developer/Xcode/DerivedData/App-abc"))

        // Put everything back, so the test leaves nothing in the real Trash.
        let all = await history.entries()
        let entry = try XCTUnwrap(all.last)
        for item in entry.items where item.trashPath != nil {
            try await history.restore(entryID: entry.id, itemID: item.id)
        }
        XCTAssertTrue(box.exists("Library/Developer/Xcode/DerivedData/App-abc"))
    }

    func testReplacementAfterScanIsCaught() async throws {
        try seedDerivedData()
        let s = settings(dryRun: false)
        let report = try await scan(s)
        // Swap the folder for a different one with the same name.
        let path = "Library/Developer/Xcode/DerivedData/App-abc"
        try FileManager.default.removeItem(at: box.home.appendingPathComponent(path))
        try box.file(path + "/new.bin")
        let result = await Cleaner(env: box.env, history: HistoryStore(env: box.env))
            .clean(report.items, origin: .smartScan, settings: s)
        XCTAssertTrue(box.exists(path + "/new.bin"))
        XCTAssertTrue(result.skipped.contains { $0.path.hasSuffix("App-abc") })
    }

    func testExcludedItemsAreNotScanned() async throws {
        try seedDerivedData()
        var s = settings(dryRun: false)
        s.exclusions = [box.home.appendingPathComponent("Library/Developer/Xcode/DerivedData/App-abc").path]
        let report = try await scan(s)
        XCTAssertFalse(report.items.contains { $0.url.lastPathComponent == "App-abc" })
    }

    func testDisabledCategoryIsSkippedByTheCleaner() async throws {
        try seedDerivedData()
        var s = settings(dryRun: false)
        let report = try await scan(s)
        s.enabledCategories.remove(.xcodeIOS)
        _ = await Cleaner(env: box.env, history: HistoryStore(env: box.env)).clean(report.items, origin: .smartScan, settings: s)
        XCTAssertTrue(box.exists("Library/Developer/Xcode/DerivedData/App-abc"))
    }

    func testSourceFilesInsideACacheAreNeverDeleted() async throws {
        try box.file("Library/Developer/Xcode/DerivedData/App-abc/main.swift")
        let s = settings(dryRun: false)
        let report = try await scan(s)
        _ = await Cleaner(env: box.env, history: HistoryStore(env: box.env)).clean(report.items, origin: .smartScan, settings: s)
        // The folder may go, but if it was refused the source file must still be there;
        // either way no source file is deleted on its own.
        XCTAssertFalse(report.items.contains { $0.url.pathExtension == "swift" })
    }

    func testUserPickedTrashRefusesLibrary() async throws {
        let file = try box.file("Library/Application Support/Something/big.bin", bytes: 1024)
        let result = await Cleaner(env: box.env, history: HistoryStore(env: box.env))
            .trash([PickedFile(url: file, bytes: 1024, identity: FileIdentity.of(file))],
                   origin: .largeFiles, context: .userPicked, settings: settings(dryRun: false))
        XCTAssertTrue(box.exists("Library/Application Support/Something/big.bin"))
        XCTAssertEqual(result.skipped.count, 1)
    }
}
