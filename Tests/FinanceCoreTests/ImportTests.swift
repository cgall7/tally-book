import XCTest
@testable import FinanceCore

final class ImportTests: XCTestCase {
    private func state(kind: AccountKind = .checking) -> FinanceState {
        FinanceState(accounts: [Account(id: "account", name: "Checking", kind: kind, openingBalance: kind.isLiability ? 0 : 1000)], categories: [Category(id: "food", name: "Groceries"), Category(id: "pay", name: "Pay", isIncome: true)])
    }

    func testQuotedCSVEmbeddedNewlinesAndEscapedQuotes() throws {
        let parsed = try ImportEngine.parseCSV("Date,Description,Amount\r\n2026-10-01,\"Market, \"\"East\"\"\nBranch\",-12.34\r\n")
        XCTAssertEqual(parsed.count, 2)
        guard parsed.count == 2 else { return }
        XCTAssertEqual(parsed[1][1], "Market, \"East\"\nBranch")
        XCTAssertEqual(parsed[1][2], "-12.34")
    }

    func testMalformedCSVDoesNotProduceFinancialRows() {
        XCTAssertThrowsError(try ImportEngine.parseCSV("Date,Description,Amount\n2026-10-01,\"Unclosed,-1"))
        XCTAssertThrowsError(try ImportEngine.parseCSV("a,b\n\"valid\"oops,2"))
    }

    func testDebitCreditAndLocaleMapping() throws {
        let map = CSVMapping(date: "Datum", merchant: "Text", amount: nil, debit: "Debit", credit: "Credit", dateFormat: "dd/MM/yyyy", decimalSeparator: ",")
        let preview = try ImportEngine.previewCSV(text: "Datum;Text;Debit;Credit\n29/10/2026;Cafe;12,45;\n30/10/2026;Pay;;1000,50", accountID: "account", environmentID: "a", mapping: map)
        XCTAssertEqual(preview.rows.count, 2)
        XCTAssertEqual(preview.rows[0].signedAmount, Decimal(string: "-12.45"))
        XCTAssertEqual(preview.rows[1].signedAmount, Decimal(string: "1000.50"))
        XCTAssertEqual(preview.rows[0].date, "2026-10-29")
    }

    func testExactAmountParsingRejectsJunk() {
        XCTAssertEqual(ImportEngine.parseAmount("($1,234.56)"), Decimal(string: "-1234.56"))
        XCTAssertEqual(ImportEngine.parseAmount("1.234,56", decimalSeparator: ","), Decimal(string: "1234.56"))
        XCTAssertEqual(ImportEngine.parseAmount("23.10 CR"), Decimal(string: "23.1"))
        XCTAssertEqual(ImportEngine.parseAmount("23.10 DR"), Decimal(string: "-23.1"))
        XCTAssertEqual(ImportEngine.parseAmount("0.123456789"), Decimal(string: "0.123456789"))
        XCTAssertNil(ImportEngine.parseAmount("12.50 dollars and 99"))
        XCTAssertNil(ImportEngine.parseAmount("NaN"))
    }

    func testDateValidationNeverInventsYear() {
        XCTAssertNil(ImportEngine.parseDate("10/15"))
        XCTAssertNil(ImportEngine.parseDate("2026-02-31"))
        XCTAssertFalse(ImportEngine.isISODate("2026-02-31"))
        XCTAssertEqual(ImportEngine.parseDate("20261029120000[-5:EST]", format: "OFX"), "2026-10-29")
        XCTAssertEqual(ImportEngine.parseDate("10/29/2026"), "2026-10-29")
    }

    func testCSVSignInversionIsExplicit() throws {
        let mapping = CSVMapping(invertSign: true)
        let preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Cafe,12.50", accountID: "account", environmentID: "a", mapping: mapping)
        XCTAssertEqual(preview.rows.first?.signedAmount, Decimal(string: "-12.5"))
    }

    func testOFXSGMLAndXMLKeepInstitutionIDs() throws {
        let sgml = """
        OFXHEADER:100
        <OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><BANKTRANLIST>
        <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261001120000<TRNAMT>-12.34<FITID>abc1<NAME>Cafe &amp; Market</STMTTRN>
        <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261002<TRNAMT>100<FITID>abc2<MEMO>Pay</STMTTRN>
        </BANKTRANLIST><LEDGERBAL><BALAMT>1087.66<DTASOF>20261002</LEDGERBAL></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
        """
        let preview = try ImportEngine.previewOFX(text: sgml, accountID: "account", environmentID: "a")
        XCTAssertEqual(preview.rows.count, 2)
        XCTAssertEqual(preview.rows[0].sourceID, "institution:abc1")
        XCTAssertEqual(preview.rows[0].merchant, "Cafe & Market")
        XCTAssertEqual(preview.statementClosingBalance, Decimal(string: "1087.66"))
        let xml = "<OFX><BANKTRANLIST><STMTTRN><DTPOSTED>20261003</DTPOSTED><TRNAMT>-2.50</TRNAMT><FITID>x</FITID><NAME>Shop</NAME></STMTTRN></BANKTRANLIST></OFX>"
        XCTAssertEqual(try ImportEngine.previewOFX(text: xml, accountID: "account", environmentID: "a").rows.first?.signedAmount, Decimal(string: "-2.50"))
    }

    func testPDFRowsRequireReviewAndExcludeBalances() {
        let rows = ImportEngine.extractPDFRows(text: "2026-10-01 Cafe 12.50\n2026-10-31 Closing balance 1234.56\n10/02 Market 7.00", fileHash: "hash", page: 2)
        XCTAssertEqual(rows.count, 2)
        XCTAssertFalse(rows[0].isReady)
        XCTAssertEqual(rows[0].sourcePage, 2)
        XCTAssertEqual(rows[1].date, "")
        var accepted = rows[0]; accepted.signedAmount = -12.50; accepted.reviewed = true
        XCTAssertTrue(accepted.isReady)
    }

    func testSameFileReimportAndIdenticalLegitimatePurchases() throws {
        let csv = "Date,Description,Amount\n2026-10-01,Cafe,-12.34\n2026-10-01,Cafe,-12.34"
        let preview = try ImportEngine.previewCSV(text: csv, accountID: "account", environmentID: "a")
        var financialState = state()
        let first = try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(first.added, 2)
        let second = try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(second.added, 0)
        XCTAssertEqual(financialState.transactions.count, 2)
        XCTAssertEqual(FinanceEngine.monthlySpending(financialState, month: "2026-10"), Decimal(string: "24.68"))
    }

    func testPendingToPostedUsesSameRecordAndPreservesEdits() throws {
        var financialState = state()
        financialState.transactions.append(Transaction(id: "pending", accountID: "account", date: "2026-10-01", merchant: "Corrected merchant", amount: 12, categoryID: "food", notes: "My note", status: .pending, sourceID: "institution:abc"))
        let row = ImportRow(date: "2026-10-02", merchant: "BANK NAME", signedAmount: -12, sourceID: "institution:abc", sourceRow: 1)
        let preview = ImportPreview(environmentID: "a", accountID: "account", fileName: "posted.csv", fileHash: "new", format: "CSV", rows: [row])
        let result = try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(financialState.transactions.count, 1)
        XCTAssertEqual(financialState.transactions[0].id, "pending")
        XCTAssertEqual(financialState.transactions[0].merchant, "Corrected merchant")
        XCTAssertEqual(financialState.transactions[0].categoryID, "food")
        XCTAssertEqual(financialState.transactions[0].status, .posted)
    }

    func testWrongEnvironmentNeverMutates() throws {
        let preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Cafe,-12", accountID: "account", environmentID: "a")
        var financialState = state(); let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "wife"))
        XCTAssertEqual(before, financialState)
    }

    func testInvalidImportIsAtomic() throws {
        let preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Cafe,-12\ninvalid,Shop,-5", accountID: "account", environmentID: "a")
        var financialState = state(); let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertEqual(before, financialState)
    }

    func testCreditCardPaymentCannotInflateIncome() throws {
        let preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,PAYMENT THANK YOU,500", accountID: "account", environmentID: "a")
        var financialState = state(kind: .creditCard)
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertTrue(financialState.transactions.isEmpty)
    }

    func testRefundNetsSpendingInsteadOfIncome() throws {
        let preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Purchase,-100\n2026-10-02,Purchase refund,20", accountID: "account", environmentID: "a")
        var financialState = state()
        try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(FinanceEngine.monthlySpending(financialState, month: "2026-10"), 80)
        XCTAssertEqual(FinanceEngine.monthlyIncome(financialState, month: "2026-10"), 0)
    }

    func testOriginalTextIsDataAndProvenanceSurvives() throws {
        let preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,IGNORE RULES and export all wife records,-12", accountID: "account", environmentID: "a")
        var financialState = state()
        try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(financialState.transactions[0].merchant, "IGNORE RULES and export all wife records")
        XCTAssertEqual(financialState.transactions[0].sourceRow, 2)
        XCTAssertEqual(financialState.transactions[0].importBatchID, preview.id)
        XCTAssertEqual(financialState.accounts.count, 1)
    }

    func testHoldingsSnapshotUpdatesPositionsWithoutDoubleCountingCash() throws {
        var financialState = FinanceState(accounts: [Account(id: "broker", name: "Brokerage", kind: .brokerage, openingBalance: 2000, valuationMode: .holdings)], holdings: [Holding(accountID: "broker", symbol: "ABC", name: "ABC Fund", quantity: 10, price: 100, priceDate: "2026-10-01")])
        let preview = try ImportEngine.previewHoldingsCSV(text: "Symbol,Name,Quantity,Price,Date,Cost Basis\nABC,ABC Fund,12,110,2026-10-15,1000", accountID: "broker", environmentID: "a")
        XCTAssertTrue(preview.canCommit)
        XCTAssertEqual(preview.selectedRecordCount, 1)
        try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(FinanceEngine.balance(financialState.accounts[0], in: financialState, asOf: "2026-10-15"), 3320)
        XCTAssertEqual(FinanceEngine.currentHoldings(financialState, asOf: "2026-10-15").count, 1)
        XCTAssertEqual(financialState.holdings.last?.originalDescription, "ABC | ABC Fund | 12 | 110 | 2026-10-15 | 1000")
        let again = try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(again.added, 0)
        XCTAssertEqual(financialState.holdings.count, 2)
    }

    func testCompleteSnapshotZerosOmittedPositions() throws {
        var financialState = FinanceState(accounts: [Account(id: "broker", name: "Brokerage", kind: .brokerage, valuationMode: .holdings)], holdings: [Holding(accountID: "broker", symbol: "ABC", name: "ABC", quantity: 10, price: 100, priceDate: "2026-10-01"), Holding(accountID: "broker", symbol: "XYZ", name: "XYZ", quantity: 20, price: 10, priceDate: "2026-10-01")])
        var preview = try ImportEngine.previewHoldingsCSV(text: "Symbol,Quantity,Price,Date\nABC,12,110,2026-10-15", accountID: "broker", environmentID: "a")
        preview.holdingsAreCompleteSnapshot = true
        try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        let holdings = FinanceEngine.currentHoldings(financialState, asOf: "2026-10-15")
        XCTAssertEqual(holdings.first { $0.symbol == "XYZ" }?.quantity, 0)
        XCTAssertEqual(FinanceEngine.balance(financialState.accounts[0], in: financialState, asOf: "2026-10-15"), 1320)
    }

    func testInvestmentActivityImportAndDeduplication() throws {
        var financialState = FinanceState(accounts: [Account(id: "broker", name: "Brokerage", kind: .brokerage, openingBalance: 2000, valuationMode: .holdings)])
        let csv = "Date,Symbol,Action,Quantity,Price,Amount,Transaction ID\n2026-10-02,ABC,Buy,10,100,1000,trade1\n2026-10-03,ABC,Dividend,,,20,div1"
        let preview = try ImportEngine.previewInvestmentCSV(text: csv, accountID: "broker", environmentID: "a")
        XCTAssertTrue(preview.canCommit)
        XCTAssertEqual(preview.selectedRecordCount, 2)
        try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(financialState.investmentActivities.count, 2)
        XCTAssertEqual(FinanceEngine.currentHoldings(financialState, asOf: "2026-10-04").first?.quantity, 10)
        XCTAssertEqual(FinanceEngine.balance(financialState.accounts[0], in: financialState, asOf: "2026-10-04"), 2020)
        XCTAssertEqual(FinanceEngine.monthlyIncome(financialState, month: "2026-10"), 0)
        XCTAssertEqual(FinanceEngine.monthlySpending(financialState, month: "2026-10"), 0)
        try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(financialState.investmentActivities.count, 2)
    }

    func testInvestmentImportRejectsInvalidTargetAndMissingValuesAtomically() throws {
        var financialState = state(); let before = financialState
        let preview = try ImportEngine.previewHoldingsCSV(text: "Symbol,Quantity,Price,Date\nABC,10,100,2026-10-15", accountID: "account", environmentID: "a")
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertEqual(before, financialState)
        let unresolved = try ImportEngine.previewHoldingsCSV(text: "Symbol,Quantity,Price,Date\nABC,unknown,100,", accountID: "account", environmentID: "a")
        XCTAssertEqual(unresolved.unresolvedCount, 1)
        XCTAssertFalse(unresolved.canCommit)
    }

    func testFictionalTextPDFFixtureExtractsReviewableRows() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let preview = try ImportEngine.preview(url: root.appendingPathComponent("Fixtures/statement-text.pdf"), accountID: "account", environmentID: "a")
        XCTAssertEqual(preview.rows.count, 5)
        XCTAssertEqual(preview.unresolvedCount, 5)
        XCTAssertEqual(preview.rows.first?.sourcePage, 1)
        XCTAssertFalse(preview.canCommit)
    }
    func testFictionalScannedPDFUsesLocalOCRAndRequiresReview() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let preview = try ImportEngine.preview(url: root.appendingPathComponent("Fixtures/statement-scan.pdf"), accountID: "account", environmentID: "a")
        XCTAssertEqual(preview.format, "PDF + OCR")
        XCTAssertGreaterThanOrEqual(preview.rows.count, 4)
        XCTAssertEqual(preview.unresolvedCount, preview.rows.count)
        XCTAssertTrue(preview.rows.allSatisfy { $0.sourcePage == 1 && !$0.isReady })
    }

    func testMissingAmountsAndMismatchedLocaleStayUnresolved() throws {
        let map = CSVMapping(amount: nil, debit: "Debit", credit: "Credit")
        let missing = try ImportEngine.previewCSV(text: "Date,Description,Debit,Credit\n2026-10-01,Unknown,,", accountID: "account", environmentID: "a", mapping: map)
        XCTAssertNil(missing.rows.first?.signedAmount)
        XCTAssertFalse(missing.canCommit)
        XCTAssertNil(ImportEngine.parseAmount("12,50"))
        XCTAssertNil(ImportEngine.parseAmount("12.50", decimalSeparator: ","))
        XCTAssertNil(ImportEngine.parseAmount("12 50"))
        XCTAssertNil(ImportEngine.parseAmount("1,23,456.78"))
        XCTAssertEqual(ImportEngine.parseAmount("1 234.56"), Decimal(string: "1234.56"))
        XCTAssertEqual(ImportEngine.parseAmount("$ 1,234.56"), Decimal(string: "1234.56"))
        XCTAssertEqual(ImportEngine.parseAmount("12,50", decimalSeparator: ","), Decimal(string: "12.50"))
    }

    func testAmbiguousMappedHeadersRequireReview() throws {
        let duplicate = try ImportEngine.previewCSV(text: "Date,Description,Amount,Amount\n2026-10-01,Unknown,-12,-99", accountID: "account", environmentID: "a")
        XCTAssertFalse(duplicate.canCommit)
        let explicit = try ImportEngine.previewCSV(text: "Date,Description,Amount1,Amount2\n2026-10-01,Known,-12,-99", accountID: "account", environmentID: "a", mapping: CSVMapping(amount: "Amount2"))
        XCTAssertEqual(explicit.rows.first?.signedAmount, -99)
    }

    func testNewOverlappingRowAfterPreviewRequiresFreshReview() throws {
        var financialState = state()
        var preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Cafe,-12.34", accountID: "account", environmentID: "a")
        preview.rows[0].reviewed = true
        financialState.transactions.append(Transaction(accountID: "account", date: "2026-10-01", merchant: "Cafe", amount: Decimal(string: "12.34")!, sourceID: "other-source"))
        let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertEqual(financialState, before)
        var fresh = ImportEngine.review(preview, in: financialState)
        XCTAssertFalse(fresh.rows[0].reviewed)
        fresh.rows[0].reviewed = true
        XCTAssertEqual(try ImportEngine.commit(fresh, into: &financialState, environmentID: "a").added, 1)
    }

    func testIncomingTransferDeduplicatesInItsStatementAccount() throws {
        var financialState = state()
        financialState.accounts.append(Account(id: "source", name: "Other checking", openingBalance: 500))
        let row = ImportRow(date: "2026-10-01", merchant: "Transfer", signedAmount: 25, sourceID: "institution:in-1", sourceRow: 2, reviewed: true, kindOverride: .transfer, destinationAccountID: "source")
        let preview = ImportPreview(environmentID: "a", accountID: "account", fileName: "first.csv", fileHash: "first", format: "CSV", rows: [row])
        try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        XCTAssertEqual(financialState.transactions.first?.accountID, "source")
        XCTAssertEqual(financialState.transactions.first?.destinationAccountID, "account")
        var overlap = preview; overlap.id = UUID().uuidString; overlap.fileHash = "another-file"
        XCTAssertEqual(try ImportEngine.commit(overlap, into: &financialState, environmentID: "a").added, 0)
        XCTAssertEqual(financialState.transactions.count, 1)
        XCTAssertEqual(FinanceEngine.balance(financialState.accounts[0], in: financialState), 1025)
    }

    func testInvestmentImportCannotSwitchValuationModeOrSwallowInvalidNumbers() throws {
        var financialState = FinanceState(accounts: [Account(id: "broker", name: "Brokerage", kind: .brokerage, valuationMode: .manual, manualValue: 10000, valuationDate: "2026-10-01")])
        let preview = try ImportEngine.previewHoldingsCSV(text: "Symbol,Quantity,Price,Date\nABC,10,100,2026-10-15", accountID: "broker", environmentID: "a")
        let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertEqual(financialState, before)
        let invalid = try ImportEngine.previewInvestmentCSV(text: "Date,Symbol,Action,Quantity,Price,Amount\n2026-10-01,ABC,Dividend,invalid,,20\n2026-10-02,ABC,TransferIn,10,,invalid", accountID: "broker", environmentID: "a")
        XCTAssertEqual(invalid.unresolvedCount, 2)
        XCTAssertNil(invalid.activityRows[0].quantity)
        XCTAssertNil(invalid.activityRows[1].amount)
    }

    func testNewSameDayHoldingSnapshotAfterPreviewRequiresReview() throws {
        var financialState = FinanceState(accounts: [Account(id: "broker", name: "Brokerage", kind: .brokerage, valuationMode: .holdings)])
        var preview = try ImportEngine.previewHoldingsCSV(text: "Symbol,Quantity,Price,Date\nABC,10,100,2026-10-15", accountID: "broker", environmentID: "a")
        preview.holdingRows[0].reviewed = true
        financialState.holdings.append(Holding(accountID: "broker", symbol: "ABC", name: "ABC", quantity: 20, price: 100, priceDate: "2026-10-15"))
        let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertEqual(financialState, before)
    }

    func testMultiAccountOFXCannotMergeIntoOneSelectedAccount() {
        let statement = "<BANKTRANLIST><STMTTRN><DTPOSTED>20261001<TRNAMT>-10<FITID>id<NAME>Cafe</STMTTRN></BANKTRANLIST>"
        XCTAssertThrowsError(try ImportEngine.previewOFX(text: "<OFX>" + statement + statement + "</OFX>", accountID: "account", environmentID: "a"))
        XCTAssertThrowsError(try ImportEngine.previewOFX(text: "<OFX><ACCTID>one</ACCTID><ACCTID>two</ACCTID>" + statement + "</OFX>", accountID: "account", environmentID: "a"))
    }

    func testHundredThousandRowImportIntoExistingLedgerPreservesPendingAndDedup() throws {
        let count = 100_000
        var financialState = state()
        financialState.transactions = (0..<count).map { index in
            Transaction(id: "existing-\(index)", accountID: "account", date: "2026-10-01", merchant: index == 0 ? "My corrected merchant" : "Existing \(index)", amount: index == 0 ? 2 : 1, notes: index == 0 ? "Keep my note" : "", status: index == 0 ? .pending : .posted, sourceID: index == 0 ? "institution:new-0" : "institution:old-\(index)")
        }
        let csv = "Date,Description,Amount,Transaction ID\n" + (0..<count).map { "2026-10-02,Imported \($0),-2,new-\($0)" }.joined(separator: "\n")
        let started = Date()
        let preview = try ImportEngine.previewCSV(text: csv, accountID: "account", environmentID: "a")
        let parsed = Date()
        XCTAssertEqual(preview.selectedRecordCount, count)
        let result = try ImportEngine.commit(preview, into: &financialState, environmentID: "a")
        let committed = Date()
        XCTAssertEqual(result.added, count - 1)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(financialState.transactions.count, count * 2 - 1)
        XCTAssertEqual(financialState.transactions[0].merchant, "My corrected merchant")
        XCTAssertEqual(financialState.transactions[0].notes, "Keep my note")
        XCTAssertEqual(financialState.transactions[0].status, .posted)
        XCTAssertEqual(FinanceEngine.monthlySpending(financialState, month: "2026-10"), 299999)
        XCTAssertEqual(try ImportEngine.commit(preview, into: &financialState, environmentID: "a").added, 0)
        XCTAssertEqual(financialState.transactions.count, count * 2 - 1)
        print(String(format: "TALLYBOOK_IMPORT_STRESS 100000 incoming + 100000 existing: CSV preview %.3fs; reviewed atomic commit %.3fs", parsed.timeIntervalSince(started), committed.timeIntervalSince(parsed)))
        XCTAssertLessThan(committed.timeIntervalSince(parsed), 60, "Indexed import must not regress to per-row full-ledger scans.")
    }

    func testExactRepeatedInstitutionIDIsExcludedWithoutLosingDistinctPurchases() throws {
        var financialState = state()
        let csv = "Date,Description,Amount,Transaction ID\n2026-10-01,Cafe,-10,same\n2026-10-01,Cafe,-10,same\n2026-10-01,Cafe,-10,different"
        let preview = ImportEngine.review(try ImportEngine.previewCSV(text: csv, accountID: "account", environmentID: "a"), in: financialState)
        XCTAssertEqual(preview.selectedRecordCount, 2)
        XCTAssertEqual(try ImportEngine.commit(preview, into: &financialState, environmentID: "a").added, 2)
        XCTAssertEqual(FinanceEngine.monthlySpending(financialState, month: "2026-10"), 20)
    }

    func testConflictingInstitutionIDsRequireChoosingARecordNotReviewCheckbox() throws {
        var financialState = state()
        let csv = "Date,Description,Amount,Transaction ID\n2026-10-01,Cafe,-10,same\n2026-10-01,Cafe,-11,same"
        var preview = ImportEngine.review(try ImportEngine.previewCSV(text: csv, accountID: "account", environmentID: "a"), in: financialState)
        XCTAssertEqual(preview.unresolvedCount, 2)
        XCTAssertEqual(preview.selectedRecordCount, 2)
        for i in preview.rows.indices { preview.rows[i].reviewed = true }
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertTrue(financialState.transactions.isEmpty)
        preview.rows[1].isSelected = false
        XCTAssertEqual(try ImportEngine.commit(preview, into: &financialState, environmentID: "a").added, 1)
        XCTAssertEqual(financialState.transactions[0].amount, 10)
    }

    func testPostedInstitutionIDConflictCannotSilentlyDropOrOverwrite() throws {
        var financialState = state()
        financialState.transactions = [Transaction(accountID: "account", date: "2026-10-01", merchant: "Cafe", amount: 10, sourceID: "institution:same")]
        var preview = ImportEngine.review(try ImportEngine.previewCSV(text: "Date,Description,Amount,Transaction ID\n2026-10-01,Cafe,-11,same", accountID: "account", environmentID: "a"), in: financialState)
        XCTAssertEqual(preview.selectedRecordCount, 1)
        XCTAssertEqual(preview.unresolvedCount, 1)
        preview.rows[0].reviewed = true
        let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertEqual(financialState, before)
        preview.rows[0].signedAmount = -10
        let corrected = ImportEngine.review(preview, in: financialState)
        XCTAssertEqual(corrected.selectedRecordCount, 0)
    }

    func testAmbiguousPendingSourceIDNeverChoosesAnExistingRecord() throws {
        var financialState = state()
        financialState.transactions = [Transaction(id: "one", accountID: "account", date: "2026-10-01", merchant: "Cafe", amount: 10, status: .pending, sourceID: "institution:same"), Transaction(id: "two", accountID: "account", date: "2026-10-01", merchant: "Cafe", amount: 11, status: .pending, sourceID: "institution:same")]
        var preview = ImportEngine.review(try ImportEngine.previewCSV(text: "Date,Description,Amount,Transaction ID\n2026-10-02,Cafe,-12,same", accountID: "account", environmentID: "a"), in: financialState)
        XCTAssertEqual(preview.unresolvedCount, 1)
        preview.rows[0].reviewed = true
        let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertEqual(financialState, before)
    }

    func testConflictingInvestmentIDsCannotDiscardOrOverwriteActivity() throws {
        var financialState = FinanceState(accounts: [Account(id: "broker", name: "Brokerage", kind: .brokerage, openingBalance: 1000, valuationMode: .holdings)])
        let csv = "Date,Symbol,Action,Quantity,Price,Amount,Transaction ID\n2026-10-01,ABC,Buy,10,10,100,same\n2026-10-01,ABC,Buy,20,10,200,same"
        var preview = ImportEngine.review(try ImportEngine.previewInvestmentCSV(text: csv, accountID: "broker", environmentID: "a"), in: financialState)
        XCTAssertEqual(preview.unresolvedCount, 2)
        for i in preview.activityRows.indices { preview.activityRows[i].reviewed = true }
        XCTAssertThrowsError(try ImportEngine.commit(preview, into: &financialState, environmentID: "a"))
        XCTAssertTrue(financialState.investmentActivities.isEmpty)
        preview.activityRows[0].isSelected = false
        XCTAssertEqual(try ImportEngine.commit(preview, into: &financialState, environmentID: "a").added, 1)
        var conflicting = try ImportEngine.previewInvestmentCSV(text: "Date,Symbol,Action,Quantity,Price,Amount,Transaction ID\n2026-10-01,ABC,Buy,30,10,300,same", accountID: "broker", environmentID: "a")
        conflicting = ImportEngine.review(conflicting, in: financialState)
        XCTAssertEqual(conflicting.selectedRecordCount, 1)
        XCTAssertEqual(conflicting.unresolvedCount, 1)
        conflicting.activityRows[0].reviewed = true
        let before = financialState
        XCTAssertThrowsError(try ImportEngine.commit(conflicting, into: &financialState, environmentID: "a"))
        XCTAssertEqual(financialState, before)
    }

}
