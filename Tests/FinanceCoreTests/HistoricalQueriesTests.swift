import XCTest
@testable import FinanceCore

final class HistoricalQueriesTests: XCTestCase {
    func testRefundsZeroMonthsAndPagination() throws {
        var state=FinanceState()
        state.transactions=[Transaction(id:"a",accountID:"visible",date:"2026-01-02",merchant:"Kimberton",amount:100,kind:.expense),Transaction(id:"b",accountID:"visible",date:"2026-01-03",merchant:"Kimberton",amount:-20,kind:.expense),Transaction(id:"c",accountID:"visible",date:"2026-03-01",merchant:"Kimberton",amount:900,kind:.transfer)]
        let args:[String:JSONValue]=["start_month":.string("2026-01"),"end_month":.string("2026-03")]
        let result=try HistoricalQueries.execute(tool:"get_monthly_spending",arguments:args,state:state).objectValue!
        XCTAssertEqual(result["net"]?.stringValue,"80")
        XCTAssertEqual(result["denominator"]?.intValue,3)
        let rows=result["months"]!.arrayValue!
        XCTAssertEqual(rows[0].objectValue?["refunds"]?.stringValue,"20")
        XCTAssertEqual(rows[1].objectValue?["net"]?.stringValue,"0")
        var page=args;page["limit"] = .number(1)
        let details=try HistoricalQueries.execute(tool:"get_supporting_transactions",arguments:page,state:state).objectValue!
        XCTAssertEqual(details["total"]?.intValue,2)
        XCTAssertEqual(details["next_offset"]?.intValue,1)
    }
    func testAliasesRemainCandidatesAndInvalidRangesFail() throws {
        var state=FinanceState();state.transactions=[Transaction(accountID:"a",date:"2026-01-01",merchant:"Kimberton #123",amount:1,kind:.expense)]
        let found=try HistoricalQueries.execute(tool:"resolve_merchants",arguments:["query":.string("Kimberton")],state:state)
        XCTAssertEqual(found.objectValue?["total"]?.intValue,1)
        XCTAssertThrowsError(try HistoricalQueries.execute(tool:"get_monthly_spending",arguments:["start_month":.string("2026-13")],state:state))
        XCTAssertThrowsError(try HistoricalQueries.execute(tool:"get_history_coverage",arguments:["unexpected":.bool(true)],state:state))
    }
    func testCurrencyAndPaginationValidation() throws {
        var state=FinanceState(accounts:[Account(id:"eur",name:"Euro",currency:"EUR")])
        state.transactions=[Transaction(accountID:"eur",date:"2026-01-01",merchant:"Shop",amount:10,kind:.expense)]
        for tool in ["get_monthly_spending","get_supporting_transactions"] {
            XCTAssertThrowsError(try HistoricalQueries.execute(tool:tool,arguments:[:],state:state))
        }
        state.accounts[0].currency="USD"
        for bad:JSONValue in [.string("1"),.number(1.5),.number(0),.number(101),.bool(true)] {
            XCTAssertThrowsError(try HistoricalQueries.execute(tool:"get_supporting_transactions",arguments:["limit":bad],state:state))
        }
        XCTAssertThrowsError(try HistoricalQueries.execute(tool:"get_supporting_transactions",arguments:["offset":.number(-1)],state:state))
        let page=try HistoricalQueries.execute(tool:"get_supporting_transactions",arguments:["offset":.number(100)],state:state)
        XCTAssertEqual(page["transactions"]?.arrayValue?.count,0)
        XCTAssertEqual(page["total"]?.intValue,1)
    }
}
