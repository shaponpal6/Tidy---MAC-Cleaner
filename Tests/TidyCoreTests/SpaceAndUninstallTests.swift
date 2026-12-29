import Foundation
import XCTest
@testable import TidyCore

final class SpaceAndUninstallTests: XCTestCase {
    func testUnlistedAppsCachesAreFoundButNotTheirData() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        try box.file("Library/Application Support/Some Tool/GPUCache/a")
        try box.file("Library/Application Support/Some Tool/Cache/Cache_Data/a")
        try box.file("Library/Application Support/Some Tool/Cache/notes.txt")
        try box.file("Library/Application Support/Some Tool/data.db")
        let report = try await ScanEngine(env: box.env).scan(settings: TidySettings(), processes: .empty, openFiles: .empty)
        XCTAssertEqual(Set(report.items.map(\.url.lastPathComponent)), ["GPUCache", "Cache_Data"])
    }

    func testTheSpacePageOffersRemovalOnlyForCaches() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        try box.file("Library/Caches/com.example.a/f", bytes: 2_000_000)
        try box.file("Library/Application Support/Thing/data.db", bytes: 2_000_000)
        try box.file("Projects/site/big.bin", bytes: 2_000_000)
        let map = SpaceMap(env: box.env)
        XCTAssertFalse(map.places.contains { $0.path.contains("Projects") })
        let support = await map.items(in: box.home.appendingPathComponent("Library/Application Support"))
        XCTAssertEqual(support.count, 1)
        XCTAssertNil(support.first?.cache)
    }

    func testUninstallTakesTheAppAndItsCachesOnly() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        try box.install("Thing", "com.example.thing")
        try box.install("Safari", "com.apple.Safari")
        try box.file("Library/Caches/com.example.thing/f")
        try box.file("Library/Application Support/Thing/data.db")
        let tool = Uninstaller(env: box.env, history: HistoryStore(env: box.env))
        let apps = tool.apps()
        XCTAssertEqual(apps.map(\.name), ["Thing"])
        var s = TidySettings()
        s.dryRun = true
        let entry = try await tool.uninstall(apps[0], settings: s, processes: .empty)
        XCTAssertEqual(entry.items.count, 2)
        for item in entry.items { XCTAssertFalse(item.originalPath.contains("Application Support")) }
        XCTAssertTrue(box.exists("Library/Caches/com.example.thing/f"))
    }

    func testARunningAppIsNotUninstalled() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        try box.install("Thing", "com.example.thing")
        let tool = Uninstaller(env: box.env, history: HistoryStore(env: box.env))
        let running = ProcessSnapshot(executableNames: [], bundleIdentifiers: ["com.example.thing"], bundleNames: [])
        do {
            _ = try await tool.uninstall(tool.apps()[0], settings: TidySettings(), processes: running)
            XCTFail("A running app was removed")
        } catch {
            XCTAssertEqual(error as? UninstallError, .running)
        }
    }
}

final class ToolCacheTests: XCTestCase {
    func testTempAndCacheFolderCachesAreFoundAndNothingElseThere() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        let cache = box.env.userCacheDirectory, temp = box.env.userTempDirectory
        for url in [cache.appendingPathComponent("clang/ModuleCache/a"),
                    cache.appendingPathComponent("com.google.Chrome.helper/com.apple.metal/a"),
                    temp.appendingPathComponent("node-compile-cache/a")] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        let report = try await ScanEngine(env: box.env).scan(settings: TidySettings(), processes: .empty, openFiles: .empty)
        XCTAssertEqual(Set(report.items.map(\.url.lastPathComponent)), ["ModuleCache", "com.apple.metal", "node-compile-cache"])
        XCTAssertFalse(CacheGuard.permits(cache.appendingPathComponent("com.other.app/data"), env: box.env))
        XCTAssertFalse(CacheGuard.permits(temp.appendingPathComponent("someones-file"), env: box.env))
        XCTAssertFalse(CacheGuard.permits(box.home.appendingPathComponent(
            "Library/Application Support/Google/Chrome-headless/Default"), env: box.env))
    }
}
