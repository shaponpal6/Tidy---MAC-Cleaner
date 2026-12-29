import Foundation
import XCTest
@testable import TidyCore

/// The promise: caches only. Real files are never listed and never removed.
final class BlueprintTests: XCTestCase {
    private let realFiles = [
        "Documents/report.pages", "Desktop/photo.jpg", "Downloads/app.aab", "Movies/clip.mp4",
        "mobile app/build/app.apk", "Projects/site/node_modules/x/index.js", "AI-Python/tool/.venv/lib/a.py",
        "Local Sites/blog/app/public/index.php", "Library/Android/sdk/platforms/android.jar",
        "Library/Application Support/BraveSoftware/Brave-Browser/Default/Bookmarks",
        "Library/Application Support/Google/Chrome/Default/Login Data",
        "Library/Application Support/Claude/settings.json",
        "Library/Containers/com.docker.docker/Data/vms/disk.raw",
        "Library/Preferences/com.google.Chrome.plist", ".gradle/gradle.properties", ".npm/notes.txt"
    ]

    func testTheBlueprintLoads() {
        XCTAssertGreaterThan(Blueprint.bundled.entries.count, 30)
    }

    func testEveryBlueprintPlacePassesTheGuardAndCanBeCleaned() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        for (n, id) in Blueprint.bundled.entries.flatMap(\.apps).enumerated() { try box.install("App\(n)", id) }
        for pattern in Blueprint.bundled.entries.flatMap(\.patterns) {
            // Home, or macOS's per-user cache and temp folders. Nothing else.
            let bases = ["~/": box.home, "$CACHEDIR/": box.env.userCacheDirectory, "$TMPDIR/": box.env.userTempDirectory]
            let base = try XCTUnwrap(bases.first { pattern.hasPrefix($0.key) })
            let path = String(pattern.dropFirst(base.key.count)).replacingOccurrences(of: "*", with: "x")
            let url = base.value.appendingPathComponent(path)
            XCTAssertTrue(CacheGuard.permits(url, env: box.env), file: #filePath, line: #line)
            let file = path.hasSuffix(".log") ? url : url.appendingPathComponent("f")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        var s = TidySettings()
        s.dryRun = true
        let report = try await ScanEngine(env: box.env).scan(settings: s, processes: .empty, openFiles: .empty)
        XCTAssertGreaterThan(report.items.count, 100)
        let result = await Cleaner(env: box.env, history: HistoryStore(env: box.env))
            .clean(report.items, origin: .smartScan, settings: s)
        for skipped in result.skipped { XCTFail("\(skipped.path): \(skipped.reason)") }
    }

    func testRealFilesAreNeverListed() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        for (n, id) in Blueprint.bundled.entries.flatMap(\.apps).enumerated() { try box.install("App\(n)", id) }
        for file in realFiles { try box.file(file) }
        let report = try await ScanEngine(env: box.env).scan(settings: TidySettings(), processes: .empty, openFiles: .empty)
        for item in report.items { XCTFail("listed a real file: \(item.url.path)") }
        for file in realFiles {
            XCTAssertFalse(CacheGuard.permits(box.home.appendingPathComponent(file), env: box.env), file: #filePath, line: #line)
        }
    }

    func testABadRuleStillCannotRemoveARealFile() async throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        for file in realFiles { try box.file(file) }
        let bad = PathRule(id: "bad", category: .appCaches, title: "Bad", tier: .safe,
                           explanation: Explanation(what: "", ifDeleted: "", recreation: .automatically),
                           patterns: ["~/*", "~/*/*", "~/Library/*/*"])
        var s = TidySettings()
        s.dryRun = false
        let engine = ScanEngine(env: box.env, rules: [bad])
        let report = try await engine.scan(settings: s, processes: .empty, openFiles: .empty)
        _ = await Cleaner(env: box.env, rules: [bad], history: HistoryStore(env: box.env))
            .clean(report.items, origin: .smartScan, settings: s)
        for file in realFiles { XCTAssertTrue(box.exists(file), file: #filePath, line: #line) }
    }

    func testOtherInstalledAppsGetTheirStandardCacheFolders() throws {
        let box = try Sandbox()
        defer { box.cleanup() }
        try box.install("Thing", "com.example.thing")
        let found = Blueprint.bundled.entries(installed: Blueprint.installedApps(env: box.env))
        XCTAssertNotNil(found.first { $0.id == "com.example.thing" })
        XCTAssertNil(found.first { $0.id == "chrome" })
    }
}
