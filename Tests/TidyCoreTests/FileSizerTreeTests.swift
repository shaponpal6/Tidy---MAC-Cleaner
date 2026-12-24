import Foundation
import XCTest
@testable import TidyCore

final class FileSizerTreeTests: XCTestCase {
    func testDeepTreeIsCountedCompletelyAndLinksAreNotFollowed() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("sizer-\(UUID().uuidString)")
        let outside = fm.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: outside) }
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(count: 5_000_000).write(to: outside.appendingPathComponent("big"))
        // Enough folders and names for several batches and several threads.
        for folder in 0..<40 {
            let dir = root.appendingPathComponent("a\(folder)/b/c")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in 0..<20 { try Data(count: 10).write(to: dir.appendingPathComponent("ফাইল-\(file)")) }
        }
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)

        var expected: Int64 = 0
        var info = stat()
        for folder in 0..<40 {
            for file in 0..<20 {
                XCTAssertEqual(lstat(root.appendingPathComponent("a\(folder)/b/c/ফাইল-\(file)").path, &info), 0)
                expected += Int64(info.st_blocks) * 512
            }
        }
        let measured = FileSizer.measure(root)
        XCTAssertEqual(measured.fileCount, 801) // 800 files and the link itself
        XCTAssertEqual(measured.bytes, expected)
        XCTAssertEqual(measured.unreadable, 0)
    }
}
