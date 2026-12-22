import Foundation
import XCTest
@testable import TidyCore

/// The deeper rules added in Tidy 0.2, run only inside a fake home.
final class DeepRulesTests: XCTestCase {
    var box: Sandbox!
    let longAgo = Date().addingTimeInterval(-90 * 86_400)

    override func setUpWithError() throws { box = try Sandbox() }
    override func tearDown() { box.cleanup() }

    private func scan(_ categories: Set<CategoryID>,
                      processes: ProcessSnapshot = .empty) async throws -> ScanReport {
        var settings = TidySettings()
        settings.dryRun = true
        return try await ScanEngine(env: box.env).scan(settings: settings, categories: categories, mode: .advanced,
                                                       processes: processes, openFiles: .empty)
    }

    // MARK: Scan modes

    func testRegularScanLeavesProjectsToAdvancedScan() async throws {
        try box.file("Developer/shop/package.json", bytes: 200)
        try box.file("Developer/shop/node_modules/left-pad/index.js", bytes: 8 * 1024)
        try box.age("Developer/shop", to: longAgo)
        let report = try await ScanEngine(env: box.env).scan(settings: TidySettings(), mode: .regular,
                                                             processes: .empty, openFiles: .empty)
        XCTAssertFalse(report.items.contains { $0.ruleID == "projects.buildArtifacts" })
    }

    // MARK: Project build files

    func testIdleNodeModulesIsFoundForReview() async throws {
        try box.file("Developer/shop/package.json", bytes: 200)
        try box.file("Developer/shop/node_modules/left-pad/index.js", bytes: 8 * 1024)
        try box.age("Developer/shop", to: longAgo)
        let report = try await scan([.projects])
        let item = try XCTUnwrap(report.items.first { $0.ruleID == "projects.buildArtifacts" })
        XCTAssertEqual(item.url.lastPathComponent, "node_modules")
        XCTAssertEqual(item.tier, .review)
        XCTAssertEqual(item.deletionMode, .trash)
        XCTAssertNil(item.blockedReason)
    }

    func testRecentlyChangedProjectIsShownButNotCleanable() async throws {
        try box.file("Developer/live/package.json", bytes: 200)
        try box.file("Developer/live/node_modules/x/index.js", bytes: 1024)
        let report = try await scan([.projects])
        let item = try XCTUnwrap(report.items.first { $0.ruleID == "projects.buildArtifacts" })
        XCTAssertNotNil(item.blockedReason)
        XCTAssertFalse(item.isCleanable)
    }

    func testCommittedVendorFolderIsLeftAlone() async throws {
        // A WordPress plugin that commits its vendor folder: no .gitignore entry.
        try box.file("Sites/plugin/composer.json", bytes: 100)
        try box.file("Sites/plugin/vendor/autoload.php", bytes: 1024)
        try box.dir("Sites/plugin/.git")
        try box.age("Sites/plugin", to: longAgo)
        var report = try await scan([.projects])
        XCTAssertFalse(report.items.contains { $0.url.lastPathComponent == "vendor" })

        // Once .gitignore names it, it is a rebuildable folder.
        try box.file("Sites/plugin/.gitignore", bytes: 0)
        try "vendor/\n".write(to: box.home.appendingPathComponent("Sites/plugin/.gitignore"), atomically: true, encoding: .utf8)
        try box.age("Sites/plugin", to: longAgo)
        report = try await scan([.projects])
        XCTAssertTrue(report.items.contains { $0.url.lastPathComponent == "vendor" })
    }

    func testFolderWithoutProjectFileIsNotABuildFolder() async throws {
        try box.file("Developer/notes/build/report.pdf", bytes: 1024)
        try box.age("Developer/notes", to: longAgo)
        let report = try await scan([.projects])
        XCTAssertTrue(report.items.isEmpty)
    }

    // MARK: App caches

    func testContainerCachesAreFoundAndAppleIsSkipped() async throws {
        try box.file("Library/Containers/com.example.reader/Data/Library/Caches/images/a.bin", bytes: 16 * 1024)
        try box.file("Library/Containers/com.apple.Notes/Data/Library/Caches/x/a.bin", bytes: 16 * 1024)
        try box.age("Library/Containers", to: longAgo)
        let report = try await scan([.appCaches])
        let items = report.items.filter { $0.ruleID == "appCaches.containers" }
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.url.lastPathComponent, "images")
        XCTAssertEqual(items.first?.tier, .safe)
    }

    func testContainerCacheOfRunningAppIsBlockedAndNamesTheApp() async throws {
        try box.file("Library/Containers/com.example.reader/Data/Library/Caches/images/a.bin", bytes: 16 * 1024)
        try box.age("Library/Containers", to: longAgo)
        let running = ProcessSnapshot(executableNames: ["reader"], bundleIdentifiers: ["com.example.reader"],
                                      bundleNames: ["reader"])
        let report = try await scan([.appCaches], processes: running)
        let item = try XCTUnwrap(report.items.first { $0.ruleID == "appCaches.containers" })
        XCTAssertNotNil(item.blockedReason)
        XCTAssertEqual(item.blockedOwner, "com.example.reader")
        XCTAssertGreaterThan(report.blockedBytes, 0)
    }

    func testElectronCacheNeedsAChromiumProfile() async throws {
        try box.file("Library/Application Support/Notion/Preferences", bytes: 100)
        try box.file("Library/Application Support/Notion/Cache/Cache_Data/f_000001", bytes: 32 * 1024)
        try box.file("Library/Application Support/Notion/Local Storage/leveldb/000003.log", bytes: 1024)
        // Not a Chromium profile: a plain app folder that happens to have "Cache".
        try box.file("Library/Application Support/MyNotes/Cache/notes.db", bytes: 1024)
        try box.age("Library/Application Support", to: longAgo)
        let report = try await scan([.appCaches])
        let items = report.items.filter { $0.ruleID == "appCaches.electron" }
        XCTAssertEqual(items.map(\.title), ["Notion · Cache"])
    }

    // MARK: Leftovers

    func testLeftoversOfARemovedAppAreReviewOnly() async throws {
        try box.file("Library/Application Support/com.example.goneapp/data.db", bytes: 8 * 1024)
        try box.file("Library/Preferences/com.example.goneapp.plist", bytes: 512)
        try box.age("Library/Application Support/com.example.goneapp", to: longAgo)
        try box.age("Library/Preferences/com.example.goneapp.plist", to: longAgo)
        let report = try await scan([.leftovers])
        let items = report.items.filter { $0.ruleID == "leftovers.removedApps" }
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.tier == .review && $0.deletionMode == .trash })
    }

    func testRecentlyUsedLeftoverIsNotCleanable() async throws {
        try box.file("Library/Application Support/com.example.justused/data.db", bytes: 1024)
        let report = try await scan([.leftovers])
        let item = try XCTUnwrap(report.items.first { $0.ruleID == "leftovers.removedApps" })
        XCTAssertFalse(item.isCleanable)
    }

    // MARK: Owner matching

    func testOwnerMatch() {
        XCTAssertTrue(OwnerMatch.matches("Slack", bundleID: "com.tinyspeck.slackmacgap", name: "Slack", executable: "Slack"))
        XCTAssertTrue(OwnerMatch.matches("com.tinyspeck.slackmacgap", bundleID: "com.tinyspeck.slackmacgap", name: nil, executable: nil))
        XCTAssertTrue(OwnerMatch.matches("com.adobe.*", bundleID: "com.adobe.Photoshop", name: nil, executable: nil))
        XCTAssertTrue(OwnerMatch.matches("com.example.app.helper", bundleID: "com.example.app", name: nil, executable: nil))
        XCTAssertFalse(OwnerMatch.matches("Slack", bundleID: "com.spotify.client", name: "Spotify", executable: "Spotify"))
    }

    // MARK: Storage audit

    func testStorageAuditLabelsOwners() async throws {
        try box.file("Library/Application Support/com.example.goneapp/data.db", bytes: 2_000_000)
        try box.file("Library/Caches/com.apple.Safari/cache.db", bytes: 2_000_000)
        try box.file(".npm/_cacache/index", bytes: 2_000_000)
        let entries = try await StorageAudit(env: box.env).run()
        XCTAssertEqual(entries.first { $0.url.lastPathComponent == "com.example.goneapp" }?.status, .leftover)
        XCTAssertEqual(entries.first { $0.url.lastPathComponent == "com.apple.Safari" }?.status, .apple)
        XCTAssertEqual(entries.first { $0.url.lastPathComponent == ".npm" }?.status, .developer)
        // Read-only: everything is still there.
        XCTAssertTrue(box.exists("Library/Application Support/com.example.goneapp/data.db"))
    }
}
