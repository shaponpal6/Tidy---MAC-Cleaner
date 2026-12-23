import Foundation
import XCTest
@testable import TidyCore

final class CleanTotalsTests: XCTestCase {
    private func entry(_ date: Date, dryRun: Bool = false, freed: Int64 = 0, trashed: Int64 = 0, restored: Bool = false) -> HistoryEntry {
        let items = trashed > 0 ? [HistoryItem(title: "a", originalPath: "/a", trashPath: "/t/a", mode: .trash,
                                               bytes: trashed, category: nil, restored: restored)] : []
        return HistoryEntry(date: date, origin: .smartScan, dryRun: dryRun, items: items,
                            freedPermanently: freed, movedToTrash: trashed, measuredFreeChange: nil, skippedCount: 0)
    }

    func testMonthAndAllTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000) // January 2027, mid month
        let old = now.addingTimeInterval(-60 * 86_400)
        let entries = [entry(now, freed: 100, trashed: 10), entry(old, freed: 5),
                       entry(now, dryRun: true, freed: 1_000), entry(now, trashed: 50, restored: true)]
        let month = CleanTotals.thisMonth(entries, now: now, calendar: calendar)
        XCTAssertEqual(month.freed, 100)
        XCTAssertEqual(month.trashed, 10)
        XCTAssertEqual(month.cleans, 1)
        XCTAssertEqual(CleanTotals(entries).freed, 105)
        XCTAssertEqual(CleanTotals(entries).cleans, 2)
    }
}
