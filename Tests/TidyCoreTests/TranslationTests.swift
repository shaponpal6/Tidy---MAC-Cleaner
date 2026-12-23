import Foundation
import XCTest
@testable import TidyCore

/// The Bengali file must cover the plain names shown in lists and must never
/// ask for a value the English text does not supply (that would crash).
final class TranslationTests: XCTestCase {
    private func bengali() throws -> [String: String] {
        let file = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
            .appendingPathComponent("../../Resources/bn.lproj/Localizable.strings").standardized
        let data = try Data(contentsOf: file)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: String])
    }

    private func placeholders(_ text: String) -> [String] {
        let plain = text.replacingOccurrences(of: "%%", with: "")
        let pattern = try! NSRegularExpression(pattern: "%(\\d+\\$)?(@|lld)")
        return pattern.matches(in: plain, range: NSRange(plain.startIndex..., in: plain))
            .map { String(plain[Range($0.range(at: 2), in: plain)!]) }
            .sorted()
    }

    func testPlaceholdersMatch() throws {
        for (english, translated) in try bengali() {
            XCTAssertEqual(placeholders(translated), placeholders(english), file: #filePath, line: #line)
        }
    }

    func testEveryPlainNameIsTranslated() throws {
        let table = try bengali()
        for entry in Array(PlainLanguage.rules.values) + Array(PlainLanguage.folders.values) {
            XCTAssertNotNil(table[entry.title])
            XCTAssertNotNil(table[entry.why])
        }
        for category in CategoryID.allCases {
            XCTAssertNotNil(table[category.displayName])
            XCTAssertNotNil(table[category.summary])
        }
    }
}
