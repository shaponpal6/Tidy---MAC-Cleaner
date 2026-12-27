import Foundation
import XCTest
@testable import TidyCore

/// A throwaway fake Mac inside the temp folder. Every scan and delete test
/// runs here, never against the real home folder.
final class Sandbox {
    let root: URL
    let env: TidyEnvironment

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TidyTests-\(UUID().uuidString)", isDirectory: true)
        env = TidyEnvironment.sandbox(root: root)
        for dir in [env.home, env.userTempDirectory, env.userCacheDirectory] + env.applicationFolders {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    var home: URL { env.home }

    @discardableResult
    func file(_ relative: String, bytes: Int = 4096, modified: Date? = nil) throws -> URL {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        return url
    }

    @discardableResult
    func dir(_ relative: String) throws -> URL {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Sets the modification date of a file or folder and everything inside
    /// it, so rules that wait for idle items can be tested.
    func age(_ relative: String, to date: Date) throws {
        let fm = FileManager.default
        let url = home.appendingPathComponent(relative)
        var all: [URL] = []
        if let walker = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let child as URL in walker { all.append(child) }
        }
        // Deepest first, so setting a child's date does not refresh its parent.
        for child in all.sorted(by: { $0.path.count > $1.path.count }) + [url] {
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: child.path)
        }
    }

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(relative).path)
    }

    /// A fake app in the Applications folder, so its blueprint entry applies.
    func install(_ name: String, _ bundleID: String) throws {
        let contents = env.applicationFolders[0].appendingPathComponent("\(name).app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: NSDictionary = ["CFBundleIdentifier": bundleID]
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }

    deinit { cleanup() }
}

extension XCTestCase {
    func XCTAssertViolation(_ expected: PathViolation, _ body: () throws -> Void,
                            file: StaticString = #filePath, line: UInt = #line) {
        do {
            try body()
            XCTFail("Expected \(expected), but the path was allowed", file: file, line: line)
        } catch let error as PathViolation {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }

    func XCTAssertLocked(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        do {
            try body()
            XCTFail("Expected a Locked violation, but the path was allowed", file: file, line: line)
        } catch let error as PathViolation {
            if case .locked = error { return }
            XCTFail("Expected Locked, got \(error)", file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }
}
