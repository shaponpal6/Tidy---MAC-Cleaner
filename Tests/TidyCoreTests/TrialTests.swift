import Foundation
import XCTest
@testable import TidyCore

final class TrialTests: XCTestCase {
    var box: Sandbox!
    var suite = ""
    override func setUpWithError() throws { box = try Sandbox(); suite = "tidy.test.\(UUID().uuidString)" }
    override func tearDown() { UserDefaults.standard.removePersistentDomain(forName: suite); box.cleanup() }

    func testDeletingTheTrialFileDoesNotStartANewTrial() throws {
        let store = LicenseStore(env: box.env, preferencesSuite: suite)
        XCTAssertEqual(store.state(), .trial(daysLeft: LicenseStore.trialDays))
        try FileManager.default.removeItem(at: store.trialFile)
        let later = Date().addingTimeInterval(Double(LicenseStore.trialDays + 1) * 86_400)
        XCTAssertEqual(store.state(now: later), .trialEnded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.trialFile.path))
    }
}
