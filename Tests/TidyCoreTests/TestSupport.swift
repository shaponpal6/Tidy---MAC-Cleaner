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

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(relative).path)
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
