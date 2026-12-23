import Foundation
import XCTest
@testable import TidyCore

/// Deep Scan's folder-name rule, its big downloads, and what Big Files may
/// list inside projects. All in a throwaway fake home folder.
final class DeepScanTests: XCTestCase {
    var box: Sandbox!
    let longAgo = Date().addingTimeInterval(-90 * 86_400)
    let support = "Library/Application Support"

    override func setUpWithError() throws { box = try Sandbox() }
    override func tearDown() { box.cleanup() }

    private func scan(mode: ScanMode = .advanced, processes: ProcessSnapshot = .empty) async throws -> [JunkItem] {
        var settings = TidySettings()
        settings.dryRun = true
        return try await ScanEngine(env: box.env).scan(settings: settings, mode: mode,
                                                       processes: processes, openFiles: .empty).items
    }

    private func names(_ items: [JunkItem], rule: String) -> [String] {
        items.filter { $0.ruleID == rule }.map { $0.url.lastPathComponent }.sorted()
    }

    // MARK: Folder-name rule

    func testDeepRuleListsOnlyAppMadeFoldersAndOnlyInDeepScan() async throws {
        try box.file("\(support)/Foo/Cache/a.bin")
        try box.file("\(support)/Foo/logs/a.txt")
        try box.file("\(support)/Foo/Projects/Cache/mine.bin")
        try box.file("\(support)/Foo/Documents/report.txt")
        try box.file("\(support)/MobileSync/Cache/backup.bin")
        try box.age("Library", to: longAgo)

        let deep = try await scan()
        XCTAssertEqual(names(deep, rule: "deep.caches"), ["Cache", "logs"])
        XCTAssertTrue(deep.filter { $0.ruleID == "deep.caches" }.allSatisfy { $0.tier == .review })

        let quick = try await scan(mode: .regular)
        XCTAssertEqual(names(quick, rule: "deep.caches"), [])
    }

    func testScratchAndLogFoldersHoldingADatabaseAreLeftAlone() async throws {
        try box.file("\(support)/Foo/tmp/state.sqlite")
        try box.file("\(support)/Bar/logs/CURRENT")
        try box.file("\(support)/Baz/tmp/scrap.bin")
        try box.age("Library", to: longAgo)
        let items = try await scan().filter { $0.ruleID == "deep.caches" }
        XCTAssertEqual(items.map { $0.url.deletingLastPathComponent().lastPathComponent }, ["Baz"])
    }

    func testScratchFilesChangedTodayCannotBeRemoved() async throws {
        let today = Date().addingTimeInterval(-3_600)
        try box.file("\(support)/Foo/tmp/scrap.bin")
        try box.age("Library", to: today)
        let found = try await scan().first { $0.ruleID == "deep.caches" }
        let item = try XCTUnwrap(found)
        XCTAssertFalse(item.isCleanable)
    }

    // MARK: Big downloads

    func testClaudeVirtualComputerIsBlockedWhileClaudeRuns() async throws {
        try box.file("\(support)/Claude/vm_bundles/claudevm.bundle/rootfs.img", bytes: 64 * 1024)
        try box.age("Library", to: longAgo)

        let idleFound = try await scan().first { $0.ruleID == "deep.claudeVM" }
        let idle = try XCTUnwrap(idleFound)
        XCTAssertEqual(idle.tier, .review)
        XCTAssertNil(idle.blockedReason)

        let running = ProcessSnapshot(executableNames: ["claude"], bundleIdentifiers: [], bundleNames: ["claude"])
        let busyFound = try await scan(processes: running).first { $0.ruleID == "deep.claudeVM" }
        let busy = try XCTUnwrap(busyFound)
        XCTAssertFalse(busy.isCleanable)
    }

    func testGradleJavaKitsSkipLockFiles() async throws {
        try box.file(".gradle/jdks/temurin-21/bin/java", bytes: 8 * 1024)
        try box.file(".gradle/jdks/temurin-21.reserved.lock")
        try box.file(".gradle/jdks/CACHEDIR.TAG")
        try box.age(".gradle", to: longAgo)
        let items = try await scan()
        XCTAssertEqual(names(items, rule: "deep.gradleJDKs"), ["temurin-21"])
    }

    // MARK: Big Files

    func testBigFilesShowsProjectLibrariesButNeverProjectFiles() async throws {
        try box.file("Developer/shop/package.json", bytes: 200)
        try box.file("Developer/shop/node_modules/pkg/big.bin", bytes: 64 * 1024)
        try box.file("Developer/shop/assets/intro.mp4", bytes: 64 * 1024)
        try box.file("Videos/holiday.mp4", bytes: 64 * 1024)
        let found = try await LargeFileScanner(env: box.env).scan(minimumBytes: 16 * 1024, exclusions: [])
        XCTAssertEqual(found.map { $0.url.lastPathComponent }.sorted(), ["holiday.mp4", "node_modules"])
    }

    func testBigFilesLeavesOutRunningPrograms() async throws {
        let tool = try box.file("Tools/server", bytes: 64 * 1024)
        let listed = try await LargeFileScanner(env: box.env).scan(minimumBytes: 1, exclusions: [], runningPrograms: [])
        let path = try XCTUnwrap(listed.first { $0.url.lastPathComponent == tool.lastPathComponent }).url.path.lowercased()
        let again = try await LargeFileScanner(env: box.env).scan(minimumBytes: 1, exclusions: [], runningPrograms: [path])
        XCTAssertFalse(again.contains { $0.url.lastPathComponent == "server" })
    }

    // MARK: Where the rest is

    func testBigPlacesMeasuresHomeFoldersAndSkipsSmallOnes() throws {
        try box.file("Work/data.bin", bytes: 64 * 1024)
        try box.file("Tiny/a.txt", bytes: 10)
        let places = BigPlaces.measure(env: box.env, minimumBytes: 32 * 1024)
        XCTAssertEqual(places.map { $0.url.lastPathComponent }, ["Work"])
    }
}
