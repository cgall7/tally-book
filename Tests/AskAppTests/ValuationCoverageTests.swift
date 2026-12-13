import XCTest
import FinanceCore
@testable import TallyBookApp

final class ValuationCoverageTests: XCTestCase {
    private let day = "2026-12-12"
    private let euro = Account(id: "e", name: "Euro", kind: .brokerage, currency: "EUR", openingBalance: 80)
    private let dollar = Account(id: "d", name: "Checking", openingBalance: 50)

    func testUnconvertedBalanceStaysLocalAndOnlyAffectedGroupsLoseTotals() {
        let state = FinanceState(accounts: [euro, dollar])
        let amounts = AccountAmounts(state, asOf: day)
        XCTAssertEqual(amounts.local[euro.id], 80)
        XCTAssertNil(amounts.reporting[euro.id])
        XCTAssertEqual(amounts.missingRates(state.accounts), ["EUR"])
        XCTAssertNil(amounts.groupTotal([euro]))
        XCTAssertNil(amounts.groupTotal(state.accounts))
        XCTAssertEqual(amounts.groupTotal([dollar]), 50)
    }

    func testExcludedAccountDoesNotBlockNetWorthAndRealZeroIsShown() {
        var excluded = euro
        excluded.includedInNetWorth = false
        let zero = Account(name: "Cash")
        let state = FinanceState(accounts: [zero, excluded])
        let amounts = AccountAmounts(state, asOf: day)
        XCTAssertEqual(amounts.missingRates(state.accounts.filter(\.includedInNetWorth)), [])
        XCTAssertEqual(amounts.groupTotal([zero]), 0)
        XCTAssertNil(amounts.groupTotal([excluded]))
    }

    func testPortfolioRespectsSelectionAndRateDateBeforeShowingAllocationsOrGains() {
        var state = FinanceState(accounts: [euro, dollar])
        state.exchangeRates = [ExchangeRate(currency: "EUR", rateToBase: 1.25, date: day)]
        let foreign = Holding(accountID: euro.id, symbol: "A", name: "A", quantity: 2, price: 40, priceDate: "2026-12-01", costBasis: 60)
        let domestic = Holding(accountID: dollar.id, symbol: "B", name: "B", quantity: 1, price: 50, priceDate: "2026-12-01")
        let before = "2026-12-11"
        XCTAssertNil(PortfolioAmounts([foreign], in: state, asOf: before).totals)
        let mixed = PortfolioAmounts([foreign, domestic], in: state, asOf: before)
        XCTAssertEqual(mixed.missingRates, ["EUR"])
        XCTAssertNil(mixed.totals)
        XCTAssertEqual(PortfolioAmounts([domestic], in: state, asOf: before).totals?.total, 50)
        let complete = PortfolioAmounts([foreign, domestic], in: state, asOf: day)
        XCTAssertEqual(complete.missingRates, [])
        XCTAssertEqual(complete.totals?.total, 150)
        XCTAssertEqual(complete.totals?.byClass["Equity"], 150)
        XCTAssertEqual(complete.totals?.knownBasis, 75)
        XCTAssertEqual(complete.totals?.valueWithBasis, 100)
        XCTAssertEqual(AccountAmounts(state, asOf: day).groupTotal(state.accounts), 150)
    }
}
