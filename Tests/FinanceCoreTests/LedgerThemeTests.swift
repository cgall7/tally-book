import XCTest
@testable import FinanceCore

final class LedgerThemeTests: XCTestCase {
    func testNamedMarksAreStableAndReservedColorsStaySeparate() {
        let ids = ["housing", "groceries", "dining", "transport", "shopping",
                   "family", "health", "travel", "subscriptions", "giving"]
        let marks = ids.map(LedgerTheme.categoryID)
        XCTAssertEqual(marks, ids.indices.map(LedgerTheme.series))
        XCTAssertEqual(ids.sorted(), Category.defaults.filter { !$0.isIncome }.map(\.id).sorted())
        XCTAssertEqual(LedgerTheme.category(nil), LedgerTheme.ochre)
        let all = marks + [LedgerTheme.ochre, LedgerTheme.combined]
        XCTAssertEqual(Set(all.map(\.light)).count, all.count)
        XCTAssertEqual(Set(all.map(\.dark)).count, all.count)
        XCTAssertEqual(LedgerTheme.categoryID("custom-001"), marks[4])
        var custom = Category(id: "custom-001", name: "Custom")
        let before = LedgerTheme.category(custom)
        custom.name = "Renamed"
        XCTAssertEqual(LedgerTheme.category(custom), before)
        XCTAssertEqual(LedgerTheme.series(Int.min), marks[Int(Int.min.magnitude % 10)])
    }

    func testRankChangesAndGroupingPreserveTheUnderlyingColors() throws {
        let account = Account(id: "bank", name: "Everyday")
        let categories = Category.defaults.filter { !$0.isIncome }
        let purchases = categories.enumerated().map { i, category in
            Transaction(accountID: account.id, date: "2026-12-01", merchant: "Test", amount: Decimal(i + 1), categoryID: category.id)
        }
        var book = FinanceState(accounts: [account], categories: categories, transactions: purchases)
        book.transactions.append(.init(accountID: account.id, date: "2026-12-01", merchant: "Review", amount: 5))
        let home = SpendingHome(state: book, today: "2026-12-14")
        let bands = home.bands()
        XCTAssertEqual(bands.count, 5)
        XCTAssertEqual(bands.last?.tone, LedgerTheme.ochre)
        XCTAssertEqual(bands.flatMap(\.slices).map(\.id), home.slices.map(\.id))
        XCTAssertEqual(bands.reduce(Decimal.zero) { $0 + $1.amount }, home.total)
        let group = try XCTUnwrap(bands.first { $0.slices.count > 1 })
        XCTAssertEqual(group.tone, LedgerTheme.combined)
        XCTAssertTrue(group.slices.allSatisfy { $0.tone != group.tone })
        let colors = Dictionary(uniqueKeysWithValues: home.slices.map { ($0.id, $0.tone) })
        book.transactions[0].amount = 100
        let reordered = SpendingHome(state: book, today: "2026-12-14")
        XCTAssertNotEqual(home.slices.first?.id, reordered.slices.first?.id)
        for slice in reordered.slices { XCTAssertEqual(slice.tone, colors[slice.id]) }
        for band in reordered.bands() where band.slices.count == 1 {
            XCTAssertEqual(band.tone, band.slices.first?.tone)
        }
    }

    func testContrastInBothAppearances() {
        func luminance(_ rgb: UInt32) -> Double {
            func linear(_ channel: UInt32) -> Double {
                let v = Double(channel & 255) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        }
        func check(_ fg: LedgerTheme.Tone, _ bg: LedgerTheme.Tone, minimum: Double) {
            for (a, b) in [(fg.light, bg.light), (fg.dark, bg.dark)] {
                let x = luminance(a), y = luminance(b)
                XCTAssertGreaterThanOrEqual((max(x,y) + 0.05) / (min(x,y) + 0.05), minimum, "\(fg) on \(bg)")
            }
        }
        for surface in [LedgerTheme.canvas, LedgerTheme.surface] {
            for mark in (0..<10).map(LedgerTheme.series) + [LedgerTheme.combined, LedgerTheme.ochre] {
                check(mark, surface, minimum: 3.8)
            }
            for text in [LedgerTheme.ink, LedgerTheme.secondary, LedgerTheme.forest] {
                check(text, surface, minimum: 4.5)
            }
        }
        check(LedgerTheme.onAccent, LedgerTheme.forest, minimum: 4.5)
    }
}
