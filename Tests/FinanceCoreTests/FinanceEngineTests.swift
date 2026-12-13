import XCTest
@testable import FinanceCore

final class FinanceEngineTests: XCTestCase {
    let day = "2026-10-29"
    let month = "2026-10"
    func basicState() -> FinanceState {
        FinanceState(accounts: [.init(id:"checking",name:"Checking",openingBalance:1000),.init(id:"savings",name:"Savings",kind:.savings),.init(id:"card",name:"Card",kind:.creditCard)], categories:[.init(id:"food",name:"Groceries"),.init(id:"home",name:"Household"),.init(id:"pay",name:"Pay",isIncome:true)])
    }
    func testPositiveAmountOwedBecomesDebtForEveryLiabilityKind() {
        for kind in [AccountKind.creditCard, .loan, .mortgage] {
            for entry in [Decimal(4000), Decimal(-4000)] {
                let debt = FinanceEngine.enteredAccountBalance(entry, kind: kind)
                let account = Account(id: "debt", name: "Debt", kind: kind, openingBalance: debt)
                let result = FinanceEngine.overview(FinanceState(accounts: [account]), asOf: day)
                XCTAssertEqual(result.assets, 0)
                XCTAssertEqual(result.liabilities, 4000)
                XCTAssertEqual(result.netWorth, -4000)
            }
        }
        XCTAssertEqual(FinanceEngine.enteredAccountBalance(-25, kind: .checking), -25)
        XCTAssertEqual(FinanceEngine.enteredAccountBalance(25, kind: .creditCard, isCreditBalance: true), 25)
    }
    func testDebtPurchaseAndPaymentWithOpeningAmountOwed() {
        let card = Account(id: "card", name: "Card", kind: .creditCard,
                           openingBalance: FinanceEngine.enteredAccountBalance(4000, kind: .creditCard))
        var state = FinanceState(accounts: [Account(id: "cash", name: "Cash", openingBalance: 5000), card])
        state.transactions = [.init(accountID: "card", date: day, merchant: "Purchase", amount: 100)]
        XCTAssertEqual(FinanceEngine.overview(state, asOf: day).liabilities, 4100)
        let before = FinanceEngine.overview(state, asOf: day).netWorth
        state.transactions.append(.init(accountID: "cash", date: day, merchant: "Payment", amount: 500, kind: .transfer, destinationAccountID: "card"))
        XCTAssertEqual(FinanceEngine.overview(state, asOf: day).liabilities, 3600)
        XCTAssertEqual(FinanceEngine.overview(state, asOf: day).netWorth, before)
        XCTAssertEqual(FinanceEngine.monthlySpending(state, month: month), 100)
    }
    func testCardPurchaseAndPaymentPreserveEconomicTotals() throws {
        var state=basicState()
        state.transactions=[.init(id:"purchase",accountID:"card",date:day,merchant:"Grocer",amount:100,categoryID:"food")]
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,900)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),100)
        state.transactions.append(.init(id:"payment",accountID:"checking",date:day,merchant:"Card payment",amount:100,kind:.transfer,destinationAccountID:"card"))
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,900)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),100)
        XCTAssertEqual(FinanceEngine.balance(state.accounts[2],in:state,asOf:day),0)
    }
    func testTransferIsNeitherIncomeNorSpending() throws {
        var state=basicState()
        state.transactions=[.init(accountID:"checking",date:day,merchant:"Savings",amount:500,kind:.transfer,destinationAccountID:"savings")]
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.balance(state.accounts[0],in:state,asOf:day),500)
        XCTAssertEqual(FinanceEngine.balance(state.accounts[1],in:state,asOf:day),500)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,1000)
        XCTAssertEqual(FinanceEngine.monthlyIncome(state,month:month),0)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),0)
    }
    func testMortgageSeparatesPrincipalInterestAndCash() throws {
        var state=basicState();state.accounts[0].openingBalance=5000
        state.accounts.append(.init(id:"mortgage",name:"Mortgage",kind:.mortgage,openingBalance:-100000))
        state.transactions=[.init(accountID:"checking",date:day,merchant:"Principal",amount:1500,kind:.transfer,destinationAccountID:"mortgage"),.init(accountID:"checking",date:day,merchant:"Interest",amount:500,categoryID:"home")]
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.balance(state.accounts[0],in:state,asOf:day),3000)
        XCTAssertEqual(FinanceEngine.balance(state.accounts[3],in:state,asOf:day),-98500)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),500)
    }
    func testSplitAndRefundRemainExact() throws {
        var state=basicState()
        state.transactions=[.init(accountID:"checking",date:day,merchant:"Store",amount:100,splits:[.init(categoryID:"food",amount:70),.init(categoryID:"home",amount:30)]),.init(accountID:"checking",date:day,merchant:"Refund",amount:-20,categoryID:"food")]
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),80)
        XCTAssertEqual(FinanceEngine.categorySpending(state,categoryID:"food",month:month),50)
        XCTAssertEqual(FinanceEngine.categorySpending(state,categoryID:"home",month:month),30)
        state.transactions[0].splits[0].amount=71
        XCTAssertThrowsError(try FinanceEngine.validate(state))
    }
    func testBatchedMonthlyActivityPreservesRoundingAndCoverage() throws {
        var state = basicState()
        state.accounts.append(.init(id: "eur", name: "Euro", currency: "EUR"))
        state.exchangeRates = [.init(currency: "EUR", rateToBase: 0.5, date: "2026-09-10")]
        state.transactions = [
            .init(accountID: "eur", date: "2026-09-15", merchant: "Split purchase", amount: 0.09,
                  splits: [.init(categoryID: "food", amount: 0.03), .init(categoryID: "food", amount: 0.03),
                           .init(categoryID: "home", amount: 0.03)]),
            .init(accountID: "eur", date: "2026-09-16", merchant: "Refund", amount: -0.02, categoryID: "food"),
            .init(accountID: "eur", date: "2026-09-05", merchant: "Pay before FX coverage", amount: 100, kind: .income),
            .init(accountID: "checking", date: "2026-09-20", merchant: "Pay", amount: 60, kind: .income),
            .init(accountID: "checking", date: "2026-09-20", merchant: "Pending", amount: 50, categoryID: "food", status: .pending),
            .init(accountID: "checking", date: "2026-08-20", merchant: "Transfer", amount: 50, kind: .transfer, destinationAccountID: "savings"),
            .init(accountID: "checking", date: "2026-09-30", merchant: "Later expense", amount: 10, categoryID: "home")
        ]
        try FinanceEngine.validate(state)
        let september = "2026-09"
        let spending = FinanceEngine.categorySpendingByMonth(state, months: ["2026-08", september])
        XCTAssertEqual(spending[september]?["food"], Decimal(string: "0.02"))
        for category in state.categories {
            XCTAssertEqual(spending[september]?[category.id] ?? 0,
                           FinanceEngine.categorySpending(state, categoryID: category.id, month: september))
        }
        let overview = FinanceEngine.overview(state, asOf: "2026-09-25")
        XCTAssertEqual(overview.spending, Decimal(string: "0.04"))
        XCTAssertEqual(overview.income, 60)
        XCTAssertFalse(overview.incomeKnown)
        XCTAssertTrue(overview.warnings.contains { $0.contains("dated currency conversions") })
        let proposal = FinanceEngine.budgetProposal(state, asOf: day)
        XCTAssertEqual(proposal.lines.first { $0.categoryID == "home" }?.sampleMonths, 2)
        XCTAssertNil(proposal.income, "Missing dated FX makes the observed income incomplete")
    }
    func testPendingItemsDoNotAffectPostedBalances() {
        var state=basicState()
        state.transactions=[.init(accountID:"checking",date:day,merchant:"Pending",amount:100,status:.pending)]
        XCTAssertEqual(FinanceEngine.balance(state.accounts[0],in:state,asOf:day),1000)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),0)
    }
    func testBrokerageCashAndReplacementSnapshotAreNotDuplicated() throws {
        var state=FinanceState(accounts:[.init(id:"broker",name:"Brokerage",kind:.brokerage,openingBalance:2000,valuationMode:.holdings)],holdings:[.init(id:"old",accountID:"broker",symbol:"ABC",name:"Fund",quantity:100,price:180,priceDate:"2026-09-30"),.init(id:"new",accountID:"broker",symbol:"ABC",name:"Fund",quantity:100,price:180,priceDate:day)])
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,20000)
        state.holdings[1].quantity=105
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,20900)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:"2026-09-30").netWorth,20000)
    }
    func testInvestmentBuyAndSplitDoNotFabricateGains() throws {
        var state=FinanceState(accounts:[.init(id:"broker",name:"Brokerage",kind:.brokerage,openingBalance:1000,valuationMode:.holdings)],holdings:[.init(id:"h",accountID:"broker",symbol:"ABC",name:"Fund",quantity:10,price:100,priceDate:"2026-10-01")])
        state.investmentActivities=[.init(accountID:"broker",symbol:"ABC",date:"2026-10-02",kind:.buy,quantity:5,price:100,amount:500)]
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,2000)
        state.investmentActivities.append(.init(accountID:"broker",symbol:"ABC",date:"2026-10-03",kind:.split,quantity:2))
        XCTAssertEqual(FinanceEngine.currentHoldings(state,asOf:day).first?.quantity,30)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,2000)
    }
    func testGoalsDoNotDoubleReserveSameFunds() {
        var state=basicState();state.accounts[1].openingBalance=10000
        state.goals=[.init(id:"one",name:"One",targetAmount:8000,targetDate:"2027-10-29",allocations:[.init(accountID:"savings",amount:8000)]),.init(id:"two",name:"Two",targetAmount:8000,targetDate:"2027-10-29",allocations:[.init(accountID:"savings",amount:8000)])]
        let first=FinanceEngine.goalProjection(state.goals[0],in:state,asOf:day)
        let second=FinanceEngine.goalProjection(state.goals[1],in:state,asOf:day)
        XCTAssertEqual(first.funded,5000);XCTAssertEqual(second.funded,5000)
        XCTAssertFalse(first.warnings.isEmpty)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,11000)
        XCTAssertEqual(FinanceEngine.availableForGoals(state,asOf:day),1000)
    }
    func testRetirementIsNotAutomaticallyEligibleForHouse() {
        var state=FinanceState(accounts:[.init(id:"ira",name:"IRA",kind:.retirement,openingBalance:100000)])
        state.goals=[.init(name:"House",kind:.house,targetAmount:20000,targetDate:"2027-10-29",allocations:[.init(accountID:"ira",amount:20000)])]
        XCTAssertThrowsError(try FinanceEngine.validate(state))
        XCTAssertEqual(FinanceEngine.goalProjection(state.goals[0],in:state,asOf:day).funded,0)
        state.goals[0].eligibleAccountIDs=["ira"]
        XCTAssertNoThrow(try FinanceEngine.validate(state))
    }
    func testZeroGrowthGoalAndZeroRateMortgage() {
        var state=basicState();state.accounts[1].openingBalance=6000
        let goal=Goal(name:"Reserve",targetAmount:12000,targetDate:"2027-10-29",monthlyContribution:500,allocations:[.init(accountID:"savings",amount:6000)])
        state.goals=[goal]
        let projection=FinanceEngine.goalProjection(goal,in:state,asOf:day)
        XCTAssertEqual(projection.monthsRemaining,12)
        XCTAssertEqual(projection.monthlyRequired,500)
        XCTAssertEqual(projection.projectedAmount,12000)
        XCTAssertEqual(projection.shortfall,0)
        XCTAssertEqual(FinanceEngine.mortgagePayment(principal:60000,annualRate:0,years:10),500)
        XCTAssertEqual(FinanceEngine.mortgagePayment(principal:300000,annualRate:6,years:30),Decimal(string:"1798.65"))
    }
    func testExpenseOnlyDataCannotInventIncome() {
        var state=basicState()
        state.transactions=[.init(accountID:"checking",date:"2026-09-05",merchant:"Grocer",amount:100,categoryID:"food")]
        let proposal=FinanceEngine.budgetProposal(state,asOf:day)
        XCTAssertNil(proposal.income)
        XCTAssertFalse(FinanceEngine.overview(state,asOf:day).incomeKnown)
        XCTAssertNil(FinanceEngine.overview(state,asOf:day).savingsRate)
        XCTAssertTrue(proposal.warnings.contains { $0.contains("No income") })
    }
    func testBudgetMedianIncludesZeroCategoryMonths() {
        var state=basicState()
        state.transactions=[.init(accountID:"checking",date:"2026-07-05",merchant:"Grocer",amount:100,categoryID:"food"),.init(accountID:"checking",date:"2026-08-05",merchant:"Home",amount:50,categoryID:"home"),.init(accountID:"checking",date:"2026-09-05",merchant:"Grocer",amount:300,categoryID:"food")]
        let proposal=FinanceEngine.budgetProposal(state,asOf:day)
        XCTAssertEqual(proposal.lines.first { $0.categoryID == "food" }?.amount,100)
    }
    func testForecastDoesNotRepeatMatchedActualPayment() {
        var state=basicState()
        state.recurring=[.init(id:"bill",name:"Internet",accountID:"checking",amount:79,categoryID:"home",dayOfMonth:30,isConfirmed:true)]
        state.transactions=[.init(accountID:"checking",date:"2026-10-28",merchant:"Internet monthly",amount:79,categoryID:"home")]
        XCTAssertTrue(FinanceEngine.upcoming(state,asOf:day,days:3).isEmpty)
    }
    func testFutureSnapshotsDoNotBackfillPastAndFXUnknownIsVisible() {
        let state=FinanceState(accounts:[.init(id:"property",name:"Property",kind:.asset,openingDate:"2026-10-01",valuationMode:.manual,manualValue:500000,valuationDate:"2026-10-20"),.init(id:"euro",name:"Euro",currency:"EUR",openingBalance:1000)])
        XCTAssertEqual(FinanceEngine.balance(state.accounts[0],in:state,asOf:"2026-09-01"),0)
        let summary=FinanceEngine.overview(state,asOf:day)
        XCTAssertEqual(summary.netWorth,500000)
        XCTAssertTrue(summary.warnings.contains { $0.contains("Missing EUR") })
    }
    func testDecimalMathAndBalancedPostings() throws {
        var state=basicState()
        state.transactions=(1...10).map { .init(id:"t\($0)",accountID:"checking",date:day,merchant:"Small",amount:Decimal(string:"0.10")!,categoryID:"food") }
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),1)
        XCTAssertEqual(FinanceEngine.postings(for:state.transactions[0]).reduce(Decimal(0)){$0+$1.amount},0)
    }
    func testDatesValidateLeapYears() {
        XCTAssertNil(FinanceDate.date("2026-02-29"));XCTAssertNotNil(FinanceDate.date("2028-02-29"))
        XCTAssertEqual(FinanceDate.endOfMonth("2028-02"),"2028-02-29")
    }
    func testDemoIsValidDeterministicAndCoherent() throws {
        let state=DemoData.makeState(asOf:day)
        try FinanceEngine.validate(state)
        XCTAssertGreaterThan(state.transactions.count,250)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,847320)
        XCTAssertEqual(FinanceEngine.netWorthHistory(state,asOf:day).count,12)
        XCTAssertTrue(FinanceEngine.netWorthHistory(state,asOf:day).first!.value < 847320)
        XCTAssertTrue(state.goals.allSatisfy { FinanceEngine.goalProjection($0,in:state,asOf:day).funded > 0 })
    }
    func testNewPurchaseEstablishesPositionWithoutPriorSnapshot() throws {
        var state=FinanceState(accounts:[.init(id:"broker",name:"Brokerage",kind:.brokerage,openingBalance:1000,valuationMode:.holdings)])
        state.investmentActivities=[.init(accountID:"broker",symbol:"NEW",date:day,kind:.buy,quantity:5,price:100,amount:500)]
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.currentHoldings(state,asOf:day).first?.quantity,5)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,1000)
    }
    func testSameDayActivityRequiresExplicitSnapshotAnchor() throws {
        var state=FinanceState(accounts:[.init(id:"broker",name:"Brokerage",kind:.brokerage,openingBalance:1000,valuationMode:.holdings)],holdings:[.init(id:"snapshot",accountID:"broker",symbol:"ABC",name:"Fund",quantity:10,price:100,priceDate:day,recordedAt:"2026-10-29T09:00:00Z")])
        state.investmentActivities=[.init(id:"buy",accountID:"broker",symbol:"ABC",date:day,kind:.buy,quantity:5,price:100,amount:500)]
        XCTAssertThrowsError(try FinanceEngine.validate(state))
        state.investmentActivities[0].afterSnapshotID="snapshot"
        state.investmentActivities[0].afterSnapshotRevision=1
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.currentHoldings(state,asOf:day).first?.quantity,15)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,2000)
        state.holdings.append(.init(id:"new-snapshot",accountID:"broker",symbol:"ABC",name:"Fund",quantity:15,price:100,priceDate:day,recordedAt:"2026-10-29T17:00:00Z"))
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.currentHoldings(state,asOf:day).first?.quantity,15)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,2000)
    }
    func testLinkedInvestmentCashIsNotDeductedTwice() throws {
        var state=FinanceState(accounts:[.init(id:"broker",name:"Brokerage",kind:.brokerage,openingBalance:1000,valuationMode:.holdings)])
        state.transactions=[.init(id:"cash",accountID:"broker",date:day,merchant:"Buy stock",amount:-500,kind:.adjustment)]
        state.investmentActivities=[.init(accountID:"broker",symbol:"NEW",date:day,kind:.buy,quantity:5,price:100,amount:500,linkedTransactionID:"cash")]
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,1000)
        XCTAssertEqual(FinanceEngine.monthlySpending(state,month:month),0)
    }
    func testInvalidHouseAssumptionsAreRejected() {
        var state=basicState()
        state.goals=[.init(name:"House",kind:.house,targetAmount:100000,targetDate:"2028-10-29",housePlan:.init(downPaymentPercent:120))]
        XCTAssertThrowsError(try FinanceEngine.validate(state))
        state.goals[0].housePlan?.downPaymentPercent=20
        state.goals[0].housePlan?.mortgageYears=0
        XCTAssertThrowsError(try FinanceEngine.validate(state))
    }
    func testFuturePostedItemsDoNotPolluteAsOfOverview() {
        var state=basicState()
        state.transactions=[.init(accountID:"checking",date:"2026-10-31",merchant:"Future pay",amount:5000,kind:.income,categoryID:"pay")]
        let summary=FinanceEngine.overview(state,asOf:day)
        XCTAssertEqual(summary.netWorth,1000)
        XCTAssertEqual(summary.income,0)
        XCTAssertFalse(summary.incomeKnown)
    }

    func testHundredThousandTransactionStressFixture() throws {
        var state=basicState();state.accounts[0].openingBalance=100000
        let amount=Decimal(string:"0.01")!
        state.transactions=(0..<100000).map { index in .init(id:"stress-\(index)",accountID:"checking",date:"2026-10-"+String(format:"%02d",index%28+1),merchant:"Merchant \(index%100)",amount:amount,categoryID:"food") }
        let validationStart=Date();try FinanceEngine.validate(state);let validationTime=Date().timeIntervalSince(validationStart)
        let overviewStart=Date();let summary=FinanceEngine.overview(state,asOf:day);let overviewTime=Date().timeIntervalSince(overviewStart)
        let searchStart=Date();let matched=state.transactions.filter { $0.merchant == "Merchant 42" };let searchTime=Date().timeIntervalSince(searchStart)
        XCTAssertEqual(summary.spending,1000)
        XCTAssertEqual(summary.netWorth,99000)
        XCTAssertEqual(matched.count,1000)
        print(String(format:"TALLYBOOK_STRESS 100000 rows: validation %.3fs; overview %.3fs; exact merchant filter %.3fs; logical CPUs %d",validationTime,overviewTime,searchTime,ProcessInfo.processInfo.processorCount))
    }

    func testArchivingOnlyHidesAccountWithoutRewritingWealth() {
        var state=basicState();let before=FinanceEngine.overview(state,asOf:day).netWorth
        state.accounts[0].isArchived=true
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,before)
        state.accounts[0].includedInNetWorth=false
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,0)
    }
    func testHistoryOmitsUnknownPeriodsRatherThanInventingZero() {
        let state=FinanceState(accounts:[.init(id:"a",name:"Checking",openingBalance:1000,openingDate:"2026-10-01")])
        let history=FinanceEngine.netWorthHistory(state,months:12,asOf:day)
        XCTAssertEqual(history.count,1);XCTAssertEqual(history[0].value,1000)
        XCTAssertTrue(FinanceEngine.overview(state,asOf:"2026-09-30").warnings.contains{$0.contains("coverage")})
    }
    func testHistoryMatchesPointInTimeBalancesAcrossValuationModes() {
        var state = basicState()
        state.accounts[1].currency = "EUR"
        state.accounts[1].openingBalance = 100
        state.accounts.append(.init(id: "house", name: "House", kind: .asset, valuationMode: .manual))
        state.accounts.append(.init(id: "broker", name: "Brokerage", kind: .brokerage, valuationMode: .holdings))
        state.valuations = [.init(accountID: "house", date: "2026-09-01", value: 500)]
        state.exchangeRates = [.init(currency: "EUR", rateToBase: 1.5, date: "2026-09-01")]
        state.holdings = [.init(accountID: "broker", symbol: "ABC", name: "Fund", quantity: 2, price: 50, priceDate: "2026-09-01")]
        state.transactions = [
            .init(accountID: "checking", date: "2026-10-20", merchant: "Payment", amount: 30, kind: .transfer, destinationAccountID: "card"),
            .init(accountID: "card", date: "2026-09-20", merchant: "Purchase", amount: 50),
            .init(accountID: "checking", date: "2026-09-15", merchant: "Pending", amount: 40, status: .pending),
            .init(accountID: "checking", date: "2026-10-30", merchant: "Future", amount: 100, kind: .income)
        ]
        let history = FinanceEngine.netWorthHistory(state, months: 3, asOf: day)
        XCTAssertEqual(history.map(\.date), ["2026-09-30", day])
        XCTAssertEqual(history.map(\.value), [1700, 1700])
        XCTAssertEqual(history.map(\.value), history.map { FinanceEngine.overview(state, asOf: $0.date).netWorth })
    }
    func testLaterClosingSnapshotCanAbsorbPreviouslyRecordedActivity() throws {
        var state=FinanceState(accounts:[.init(id:"a",name:"Broker",kind:.brokerage,openingBalance:1000,valuationMode:.holdings)],investmentActivities:[.init(id:"buy",accountID:"a",symbol:"ABC",date:day,kind:.buy,quantity:5,price:100,amount:500,recordedAt:"2026-10-29T09:00:00Z")])
        try FinanceEngine.validate(state)
        state.holdings=[.init(id:"closing",accountID:"a",symbol:"ABC",name:"ABC",quantity:5,price:100,priceDate:day,recordedAt:"2026-10-29T17:00:00Z")]
        try FinanceEngine.validate(state)
        XCTAssertEqual(FinanceEngine.currentHoldings(state,asOf:day).first?.quantity,5)
        XCTAssertEqual(FinanceEngine.overview(state,asOf:day).netWorth,1000)
    }
    func testInvalidProvenanceReferencesAndFinancialValuesReject() {
        var state=basicState();state.valuations=[.init(accountID:"missing",date:day,value:100)]
        XCTAssertThrowsError(try FinanceEngine.validate(state))
        state.valuations=[];state.rules=[.init(contains:"merchant",categoryID:"missing")]
        XCTAssertThrowsError(try FinanceEngine.validate(state))
        state.rules=[];state.holdings=[.init(accountID:"checking",symbol:"BAD",name:"Bad basis",quantity:1,price:2,priceDate:day,costBasis:-1)]
        XCTAssertThrowsError(try FinanceEngine.validate(state))
    }

}
