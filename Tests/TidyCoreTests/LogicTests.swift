import Foundation
import XCTest
@testable import TidyCore

final class AutoCleanPolicyTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let gb: Int64 = 1_000_000_000

    func testWeeklyWhenNeverRun() {
        XCTAssertEqual(AutoCleanPolicy.decide(settings: TidySettings(), now: now, availableBytes: 200 * gb), .weekly)
    }

    func testNothingWhenRecentAndPlentyOfSpace() {
        var s = TidySettings()
        s.lastAutoClean = now.addingTimeInterval(-86_400)
        XCTAssertNil(AutoCleanPolicy.decide(settings: s, now: now, availableBytes: 200 * gb))
    }

    func testLowSpaceTriggersAfterCooldown() {
        var s = TidySettings()
        s.lastAutoClean = now.addingTimeInterval(-7 * 3600)
        XCTAssertEqual(AutoCleanPolicy.decide(settings: s, now: now, availableBytes: 10 * gb), .lowSpace)
        s.lastAutoClean = now.addingTimeInterval(-3600)
        XCTAssertNil(AutoCleanPolicy.decide(settings: s, now: now, availableBytes: 10 * gb))
    }

    func testDisabled() {
        var s = TidySettings()
        s.autoCleanEnabled = false
        XCTAssertNil(AutoCleanPolicy.decide(settings: s, now: now, availableBytes: 1 * gb))
    }
}

final class SettingsTests: XCTestCase {
    func testDefaultsAreSafe() {
        let s = TidySettings()
        XCTAssertTrue(s.dryRun, "first runs must be dry runs")
        XCTAssertEqual(s.lowSpaceThresholdGB, 30)
        XCTAssertEqual(s.autoCleanIntervalDays, 7)
    }

    func testOldSettingsFileStillLoads() throws {
        let json = Data(#"{"dryRun": false}"#.utf8)
        let s = try JSONDecoder().decode(TidySettings.self, from: json)
        XCTAssertFalse(s.dryRun)
        XCTAssertEqual(s.enabledCategories, Set(CategoryID.allCases))
    }

    func testRoundTrip() throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        let store = SettingsStore(env: box.env)
        var s = TidySettings()
        s.exclusions = ["/Users/someone/Keep"]
        s.dryRun = false
        store.save(s)
        XCTAssertEqual(store.load(), s)
    }
}

final class DuplicateSelectionTests: XCTestCase {
    func group(_ paths: [String]) -> DuplicateGroup {
        DuplicateGroup(id: "h", files: paths.enumerated().map { i, p in
            DuplicateFile(url: URL(fileURLWithPath: p), bytes: 10,
                          modified: Date(timeIntervalSince1970: Double(i)), identity: nil)
        })
    }

    func testCannotSelectEveryCopy() {
        let g = group(["/Users/a/1", "/Users/a/2"])
        XCTAssertThrowsError(try DuplicateFinder.validate(selection: Set(g.files.map(\.url)), groups: [g]))
        XCTAssertNoThrow(try DuplicateFinder.validate(selection: [g.files[1].url], groups: [g]))
    }

    func testOldestIsSuggestedKeeper() {
        let g = group(["/Users/a/old", "/Users/a/new"])
        XCTAssertEqual(g.suggestedKeeper?.url.path, "/Users/a/old")
        XCTAssertEqual(g.reclaimable, 10)
    }

    func testDuplicateScanFindsIdenticalFiles() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        try box.file("Documents/a.bin", bytes: 200_000)
        try box.file("Documents/copy/a.bin", bytes: 200_000)
        try box.file("Documents/different.bin", bytes: 199_999)
        let groups = try await DuplicateFinder(env: box.env)
            .scan(roots: [box.home.appendingPathComponent("Documents")], minimumBytes: 1, exclusions: [])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.files.count, 2)
    }
}

final class PathPatternTests: XCTestCase {
    func testGlobMatchingIsCaseInsensitive() {
        XCTAssertTrue(PathPattern.match("*.xcarchive", "MyApp.XCARCHIVE"))
        XCTAssertFalse(PathPattern.match("*.xcarchive", "MyApp.zip"))
    }

    func testHiddenFilesNeedAnExplicitDot() {
        XCTAssertFalse(PathPattern.match("*", ".git"))
    }

    func testTildeExpands() throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        try box.dir("Library/Caches/one")
        try box.dir("Library/Caches/two")
        let urls = PathPattern("~/Library/Caches/*").expand(box.env)
        XCTAssertEqual(Set(urls.map(\.lastPathComponent)), ["one", "two"])
    }
}

final class TreemapTests: XCTestCase {
    func testLayoutFillsTheRectangle() {
        let rect = TreemapRect(x: 0, y: 0, width: 400, height: 300)
        let values: [Double] = [50, 25, 12, 8, 5]
        let rects = Treemap.layout(values: values, in: rect)
        XCTAssertEqual(rects.count, values.count)
        let area = rects.reduce(0) { $0 + $1.width * $1.height }
        XCTAssertEqual(area, 400 * 300, accuracy: 1)
        for r in rects {
            XCTAssertGreaterThanOrEqual(r.x, -0.001)
            XCTAssertLessThanOrEqual(r.x + r.width, 400.001)
        }
    }

    func testEmpty() {
        XCTAssertTrue(Treemap.layout(values: [], in: TreemapRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
    }
}

final class HistoryStoreTests: XCTestCase {
    func testAppendAndReload() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        let store = HistoryStore(env: box.env)
        let entry = HistoryEntry(date: Date(), origin: .smartScan, dryRun: true, items: [],
                                 freedPermanently: 0, movedToTrash: 0, measuredFreeChange: nil, skippedCount: 0)
        try await store.append(entry)
        let reloaded = await HistoryStore(env: box.env).entries()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.id, entry.id)
    }

    func testRestoringAPermanentDeleteFails() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        let store = HistoryStore(env: box.env)
        let item = HistoryItem(title: "x", originalPath: "/Users/x/y", trashPath: nil, mode: .permanent, bytes: 1, category: nil)
        let entry = HistoryEntry(date: Date(), origin: .smartScan, dryRun: false, items: [item],
                                 freedPermanently: 1, movedToTrash: 0, measuredFreeChange: nil, skippedCount: 0)
        try await store.append(entry)
        do {
            try await store.restore(entryID: entry.id, itemID: item.id)
            XCTFail("expected notInTrash")
        } catch let error as RestoreError {
            XCTAssertEqual(error, .notInTrash)
        }
    }
}
