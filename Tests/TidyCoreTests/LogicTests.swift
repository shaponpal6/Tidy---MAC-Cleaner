import Foundation
import XCTest
@testable import TidyCore

final class ReminderPolicyTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let gb: Int64 = 1_000_000_000

    private func enabled() -> TidySettings {
        var s = TidySettings()
        s.remindersEnabled = true
        return s
    }

    func testOffByDefault() {
        XCTAssertNil(ReminderPolicy.decide(settings: TidySettings(), now: now, availableBytes: 1 * gb),
                     "reminders stay off until the user turns them on")
    }

    func testRemindsWhenNeverReminded() {
        XCTAssertEqual(ReminderPolicy.decide(settings: enabled(), now: now, availableBytes: 200 * gb), .weekly)
    }

    func testNothingWhenRecentAndPlentyOfSpace() {
        var s = enabled()
        s.lastReminder = now.addingTimeInterval(-86_400)
        XCTAssertNil(ReminderPolicy.decide(settings: s, now: now, availableBytes: 200 * gb))
    }

    func testLowSpaceAfterCooldown() {
        var s = enabled()
        s.lastReminder = now.addingTimeInterval(-25 * 3600)
        XCTAssertEqual(ReminderPolicy.decide(settings: s, now: now, availableBytes: 10 * gb), .lowSpace)
        s.lastReminder = now.addingTimeInterval(-3600)
        XCTAssertNil(ReminderPolicy.decide(settings: s, now: now, availableBytes: 10 * gb))
    }
}

final class SettingsTests: XCTestCase {
    func testDefaultsNeverActOnTheirOwn() {
        let s = TidySettings()
        XCTAssertFalse(s.remindersEnabled, "reminders are opt-in")
        XCTAssertFalse(s.alwaysUseTrash)
        XCTAssertEqual(s.lowSpaceThresholdGB, 30)
        XCTAssertEqual(s.reminderIntervalDays, 7)
        XCTAssertEqual(s.settingsVersion, TidySettings.currentVersion)
    }

    func testOldSettingsFileStillLoads() throws {
        let json = Data(#"{"dryRun": false}"#.utf8)
        let s = try JSONDecoder().decode(TidySettings.self, from: json)
        XCTAssertFalse(s.dryRun)
        XCTAssertEqual(s.enabledCategories, Set(CategoryID.allCases))
    }

    func testOldSettingsKeepPracticeModeAndGetNewCategories() throws {
        let json = Data(#"{"dryRun": true, "enabledCategories": ["general"], "autoCleanEnabled": true}"#.utf8)
        let s = try JSONDecoder().decode(TidySettings.self, from: json)
        XCTAssertTrue(s.dryRun, "a saved choice is kept")
        XCTAssertFalse(s.remindersEnabled, "the old automatic clean does not turn into anything")
        XCTAssertTrue(s.enabledCategories.contains(.general))
        XCTAssertTrue(CategoryID.addedInV2.isSubset(of: s.enabledCategories))
        XCTAssertFalse(s.enabledCategories.contains(.browsersChat), "a category the user turned off stays off")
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
