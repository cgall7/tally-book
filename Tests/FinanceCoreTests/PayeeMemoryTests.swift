import XCTest
@testable import FinanceCore

final class PayeeMemoryTests: XCTestCase {
    private func state() -> FinanceState {
        FinanceState(
            accounts: [
                Account(id: "checking", name: "Checking", kind: .checking, openingBalance: 1000),
                Account(id: "hvac", name: "HVAC Loan", kind: .loan, openingBalance: -5000),
                Account(id: "auto", name: "Auto Loan", kind: .loan, openingBalance: -9000)
            ],
            categories: [
                Category(id: "utilities", name: "Utilities"),
                Category(id: "hvac-cat", name: "Home repair")
            ]
        )
    }

    private func row(_ merchant: String, _ amount: Decimal? = nil, date: String = "2026-10-15", source: String = "csv:a:1", selected: Bool = true) -> ImportRow {
        ImportRow(date: date, merchant: merchant, signedAmount: amount, sourceID: source, sourceRow: 1, isSelected: selected)
    }

    // MARK: Normalization

    func testNormalizeStripsProcessorNoiseAndReferences() {
        XCTAssertEqual(PayeeMemory.normalize("POS DEBIT ACME HARDWARE 10/14 CARD XXXX1234"), "ACME HARDWARE")
        XCTAssertEqual(PayeeMemory.normalize("ACH DEBIT WF FL PAYMENT 000123456789"), "WF FL")
        XCTAssertEqual(PayeeMemory.normalize("franklin mint fc #1234"), "FRANKLIN MINT FC")
        XCTAssertEqual(PayeeMemory.normalize("PURCHASE AUTHORIZED ON 10/02 WHOLE FOODS MARKET SEATTLE WA"), "WHOLE FOODS MARKET")
    }

    func testNormalizeKeepsSameKeyAcrossMonthlyVariants() {
        let october = PayeeMemory.normalize("FRANKLIN MINT FC PMT 10/02 REF 8842190")
        let november = PayeeMemory.normalize("FRANKLIN MINT FC PMT 11/02 REF 9903117")
        XCTAssertEqual(october, november)
        XCTAssertEqual(october, "FRANKLIN MINT FC")
    }

    func testNormalizeFallsBackForDigitsOnlyDescriptors() {
        XCTAssertFalse(PayeeMemory.normalize("000123456789").isEmpty)
        XCTAssertEqual(PayeeMemory.normalize("ACH DEBIT"), "ACH DEBIT")
    }

    func testDisplayNameIsReadable() {
        XCTAssertEqual(PayeeMemory.displayName("FRANKLIN MINT FC #1234"), "Franklin Mint FC")
        XCTAssertEqual(PayeeMemory.displayName("ACME HARDWARE 10/14"), "Acme Hardware")
        XCTAssertEqual(PayeeMemory.displayName("   "), "Unnamed payee")
    }

    // MARK: Profile lookup

    func testProfilePrefersAccountScopedThenHousehold() {
        var s = state()
        s.payees = [
            Payee(id: "wide", key: "FRANKLIN MINT FC", displayName: "Franklin Mint", categoryID: "utilities"),
            Payee(id: "narrow", key: "FRANKLIN MINT FC", displayName: "Franklin Mint", kind: .transfer, destinationAccountID: "auto", accountID: "checking")
        ]
        let found = PayeeMemory.profile(for: "FRANKLIN MINT FC PMT 11/02", accountID: "checking", in: s)
        XCTAssertEqual(found?.id, "narrow")
        let other = PayeeMemory.profile(for: "FRANKLIN MINT FC PMT 11/02", accountID: "savings", in: s)
        XCTAssertEqual(other?.id, "wide")
    }

    func testProfileIgnoresUnassignedOrDisabledPayees() {
        var s = state()
        s.payees = [
            Payee(id: "empty", key: "WF FL", displayName: "WF FL"),
            Payee(id: "off", key: "WF FL", displayName: "WF FL", categoryID: "utilities", autoApply: false)
        ]
        XCTAssertNil(PayeeMemory.profile(for: "WF FL PAYMENT", accountID: nil, in: s))
    }

    func testProfileMatchesTokenPrefix() {
        var s = state()
        s.payees = [Payee(id: "p", key: "FRANKLIN MINT", displayName: "Franklin Mint", categoryID: "utilities")]
        XCTAssertEqual(PayeeMemory.profile(for: "FRANKLIN MINT FC PMT", accountID: nil, in: s)?.id, "p")
        XCTAssertNil(PayeeMemory.profile(for: "FRANKLIN", accountID: nil, in: s))
    }

    func testExactKeyBeatsLongerPrefix() {
        var s = state()
        s.payees = [
            Payee(id: "prefix", key: "ACME", displayName: "Acme", categoryID: "utilities"),
            Payee(id: "exact", key: "ACME HARDWARE", displayName: "Acme Hardware", categoryID: "hvac-cat")
        ]
        XCTAssertEqual(PayeeMemory.profile(for: "ACME HARDWARE", accountID: nil, in: s)?.id, "exact")
    }

    // MARK: Applying memory

    func testApplyMemoryFillsUnknownsWithoutOverwritingReviewer() {
        var s = state()
        s.payees = [Payee(id: "p", key: "WF FL", displayName: "WF FL", categoryID: "hvac-cat", kind: .expense)]
        var preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "wf.csv", fileHash: "h", format: "CSV", rows: [
            row("WF FL PAYMENT 10/02"),
            row("WF FL PAYMENT 10/03", source: "csv:a:2")
        ])
        preview.rows[1].kindOverride = .adjustment
        preview.rows[1].categoryHint = "Utilities"
        PayeeMemory.applyMemory(to: &preview, in: s)
        XCTAssertEqual(preview.rows[0].payeeID, "p")
        XCTAssertEqual(preview.rows[0].payeeName, "WF FL")
        XCTAssertEqual(preview.rows[0].categoryHint, "Home repair")
        XCTAssertEqual(preview.rows[1].kindOverride, .adjustment)
        XCTAssertEqual(preview.rows[1].categoryHint, "Utilities")
    }

    func testApplyMemoryTurnsRememberedTransferIntoTransfer() {
        var s = state()
        s.payees = [Payee(id: "p", key: "FRANKLIN MINT", displayName: "Franklin Mint", kind: .transfer, destinationAccountID: "auto")]
        var preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "wf.csv", fileHash: "h", format: "CSV", rows: [row("FRANKLIN MINT FC PMT")])
        PayeeMemory.applyMemory(to: &preview, in: s)
        XCTAssertEqual(preview.rows[0].kindOverride, .transfer)
        XCTAssertEqual(preview.rows[0].destinationAccountID, "auto")
    }

    func testApplyMemorySkipsDeletedDestination() {
        var s = state()
        s.payees = [Payee(id: "p", key: "FRANKLIN MINT", displayName: "Franklin Mint", kind: .transfer, destinationAccountID: "gone")]
        var preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "wf.csv", fileHash: "h", format: "CSV", rows: [row("FRANKLIN MINT FC PMT")])
        PayeeMemory.applyMemory(to: &preview, in: s)
        XCTAssertNil(preview.rows[0].destinationAccountID)
    }

    // MARK: Grouping

    func testGroupsCollapseRowsByPayeeAndSkipExcluded() {
        let s = state()
        var remembered = Payee(key: "FRANKLIN MINT FC", displayName: "Franklin Mint", categoryID: "hvac-cat")
        remembered.id = "p"
        var s2 = s
        s2.payees = [remembered]
        var preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "wf.csv", fileHash: "h", format: "CSV", rows: [
            row("FRANKLIN MINT FC PMT 10/02", -416, source: "csv:a:1"),
            row("FRANKLIN MINT FC PMT 10/03", -416, source: "csv:a:2"),
            row("ACME HARDWARE", -40, source: "csv:a:3", selected: false)
        ])
        PayeeMemory.applyMemory(to: &preview, in: s2)
        let groups = PayeeMemory.groups(of: preview.rows, in: s2)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].key, "FRANKLIN MINT FC")
        XCTAssertEqual(groups[0].count, 2)
        XCTAssertEqual(groups[0].total, -832)
        XCTAssertEqual(groups[0].payeeID, "p")
        XCTAssertTrue(groups[0].isRemembered)
        XCTAssertEqual(groups[0].categoryID, "hvac-cat")
    }

    func testGroupsCanIncludeExcludedRowsForReview() {
        let s = state()
        let rows = [
            row("ACME HARDWARE", -40, source: "csv:a:1"),
            row("ACME HARDWARE", -60, source: "csv:a:2", selected: false)
        ]
        XCTAssertEqual(PayeeMemory.groups(of: rows, in: s)[0].count, 1)
        let all = PayeeMemory.groups(of: rows, in: s, includeExcluded: true)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].count, 2)
        XCTAssertEqual(all[0].total, -100)
    }

    // MARK: Learning from edits

    func testLearnedProfileRequiresClassificationChange() {
        let s = state()
        let original = Transaction(accountID: "checking", date: "2026-10-02", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .expense, originalDescription: "FRANKLIN MINT FC PMT 10/02")
        var noteOnly = original
        noteOnly.notes = "car loan"
        XCTAssertNil(PayeeMemory.learnedProfile(from: original, edited: noteOnly, in: s))
    }

    func testLearnedProfileCapturesTransferAndDestination() {
        let s = state()
        let original = Transaction(accountID: "checking", date: "2026-10-02", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .expense, originalDescription: "FRANKLIN MINT FC PMT 10/02")
        var edited = original
        edited.kind = .transfer
        edited.destinationAccountID = "auto"
        edited.categoryID = nil
        let payee = PayeeMemory.learnedProfile(from: original, edited: edited, in: s)
        XCTAssertEqual(payee?.key, "FRANKLIN MINT FC")
        XCTAssertEqual(payee?.kind, .transfer)
        XCTAssertEqual(payee?.destinationAccountID, "auto")
        XCTAssertEqual(payee?.source, .learned)
        XCTAssertTrue(payee?.autoApply ?? false)
    }

    func testUpsertMergesSameKeyAndScope() {
        var s = state()
        s.payees = [Payee(id: "keep", key: "WF FL", displayName: "WF FL", timesSeen: 4, source: .manual)]
        var incoming = Payee(key: "WF FL", displayName: "WF FL", categoryID: "hvac-cat", source: .learned)
        incoming.timesSeen = 1
        PayeeMemory.upsert(incoming, into: &s)
        XCTAssertEqual(s.payees.count, 1)
        XCTAssertEqual(s.payees[0].id, "keep")
        XCTAssertEqual(s.payees[0].categoryID, "hvac-cat")
        XCTAssertEqual(s.payees[0].timesSeen, 4)
        XCTAssertEqual(s.payees[0].source, .learned)
    }

    func testUpsertReplacesByIdentity() {
        var s = state()
        s.payees = [Payee(id: "same", key: "OLD KEY", displayName: "Old")]
        PayeeMemory.upsert(Payee(id: "same", key: "NEW KEY", displayName: "New"), into: &s)
        XCTAssertEqual(s.payees.count, 1)
        XCTAssertEqual(s.payees[0].key, "NEW KEY")
    }

    // MARK: Recording an import

    func testRecordBumpsRememberedPayeeAndIgnoresDefaults() {
        var s = state()
        s.payees = [Payee(id: "p", key: "FRANKLIN MINT FC", displayName: "Franklin Mint", kind: .transfer, destinationAccountID: "auto")]
        var preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "wf.csv", fileHash: "h", format: "CSV", rows: [
            row("FRANKLIN MINT FC PMT 10/02", -416, source: "csv:a:1"),
            row("COFFEE SHOP", -6, source: "csv:a:2")
        ])
        preview.rows[0].payeeID = "p"
        let imported = [
            Transaction(accountID: "checking", date: "2026-10-02", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .transfer, destinationAccountID: "auto", sourceID: "csv:a:1"),
            Transaction(accountID: "checking", date: "2026-10-04", merchant: "COFFEE SHOP", amount: 6, kind: .expense, categoryID: "utilities", sourceID: "csv:a:2")
        ]
        PayeeMemory.record(imported: imported, from: preview, into: &s)
        XCTAssertEqual(s.payees.count, 1)
        XCTAssertEqual(s.payees[0].timesSeen, 1)
        XCTAssertEqual(s.payees[0].lastSeen, "2026-10-02")
    }

    func testRecordLearnsExplicitReviewDecision() {
        var s = state()
        var preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "wf.csv", fileHash: "h", format: "CSV", rows: [
            row("ACME HARDWARE", -52, source: "csv:a:1")
        ])
        preview.rows[0].kindOverride = .expense
        let imported = [Transaction(accountID: "checking", date: "2026-10-15", merchant: "ACME HARDWARE", amount: 52, kind: .expense, categoryID: "hvac-cat", sourceID: "csv:a:1")]
        PayeeMemory.record(imported: imported, from: preview, into: &s)
        XCTAssertEqual(s.payees.count, 1)
        XCTAssertEqual(s.payees[0].key, "ACME HARDWARE")
        XCTAssertEqual(s.payees[0].categoryID, "hvac-cat")
        XCTAssertEqual(s.payees[0].source, .learned)
    }

    func testRecordAppliesAnExplicitOverrideToARememberedPayee() {
        var s = state()
        s.payees = [Payee(id: "p", key: "WF FL", displayName: "WF FL", categoryID: "utilities", kind: .expense)]
        var preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "wf.csv", fileHash: "h", format: "CSV", rows: [
            row("WF FL PMT 10/02", -416, source: "csv:a:1")
        ])
        preview.rows[0].payeeID = "p"
        preview.rows[0].kindOverride = .transfer
        preview.rows[0].destinationAccountID = "hvac"
        let imported = [Transaction(accountID: "checking", date: "2026-10-02", merchant: "WF FL PMT", amount: 416, kind: .transfer, destinationAccountID: "hvac", sourceID: "csv:a:1")]
        PayeeMemory.record(imported: imported, from: preview, into: &s)
        XCTAssertEqual(s.payees.count, 1)
        XCTAssertEqual(s.payees[0].kind, .transfer)
        XCTAssertEqual(s.payees[0].destinationAccountID, "hvac")
        XCTAssertNil(s.payees[0].categoryID)
        XCTAssertEqual(s.payees[0].timesSeen, 1)
        XCTAssertEqual(s.payees[0].source, .learned)
    }

    // MARK: Layer 4 duplicate detection

    func testProbableRepeatMatchesSamePayeeAmountAndWindow() {
        let existing = [Transaction(accountID: "checking", date: "2026-10-30", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .expense, sourceID: "institution:abc")]
        let candidate = row("FRANKLIN MINT FC PMT 11/01", -416, date: "2026-11-01", source: "csv:x:1")
        XCTAssertEqual(PayeeMemory.probableRepeat(of: candidate, accountID: "checking", existing: existing)?.sourceID, "institution:abc")
    }

    func testProbableRepeatRejectsFarDatesWrongSignAndOtherAccounts() {
        let existing = [Transaction(accountID: "checking", date: "2026-10-01", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .expense, sourceID: "institution:abc")]
        let far = row("FRANKLIN MINT FC PMT", -416, date: "2026-10-20")
        XCTAssertNil(PayeeMemory.probableRepeat(of: far, accountID: "checking", existing: existing))
        let inflow = row("FRANKLIN MINT FC PMT", 416, date: "2026-10-02")
        XCTAssertNil(PayeeMemory.probableRepeat(of: inflow, accountID: "checking", existing: existing))
        let elsewhere = row("FRANKLIN MINT FC PMT", -416, date: "2026-10-02")
        XCTAssertNil(PayeeMemory.probableRepeat(of: elsewhere, accountID: "hvac", existing: existing))
    }

    func testProbableRepeatIgnoresSameSource() {
        let existing = [Transaction(accountID: "checking", date: "2026-10-30", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .expense, sourceID: "csv:x:1")]
        let candidate = row("FRANKLIN MINT FC PMT", -416, date: "2026-10-31", source: "csv:x:1")
        XCTAssertNil(PayeeMemory.probableRepeat(of: candidate, accountID: "checking", existing: existing))
    }

    func testProbableRepeatPicksNearestDate() {
        let existing = [
            Transaction(accountID: "checking", date: "2026-10-25", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .expense, sourceID: "a"),
            Transaction(accountID: "checking", date: "2026-10-30", merchant: "FRANKLIN MINT FC PMT", amount: 416, kind: .expense, sourceID: "b")
        ]
        let candidate = row("FRANKLIN MINT FC PMT", -416, date: "2026-10-31")
        XCTAssertEqual(PayeeMemory.probableRepeat(of: candidate, accountID: "checking", existing: existing)?.sourceID, "b")
    }

    // MARK: File signatures

    func testSignatureIsStableAcrossMonths() throws {
        func preview(_ name: String) throws -> ImportPreview {
            try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Cafe,-4.50\n", fileName: name, accountID: "checking", environmentID: "a")
        }
        let october = try preview("chase-oct.csv")
        let november = try preview("chase-nov.csv")
        XCTAssertEqual(PayeeMemory.signature(for: october), PayeeMemory.signature(for: november))
    }

    func testSignatureDistinguishesLayouts() throws {
        let a = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Cafe,-4.50\n", fileName: "chase.csv", accountID: "checking", environmentID: "a")
        let b = try ImportEngine.previewCSV(text: "Posted,Payee,Value\n2026-10-01,Cafe,-4.50\n", fileName: "chase.csv", accountID: "checking", environmentID: "a")
        XCTAssertNotEqual(PayeeMemory.signature(for: a), PayeeMemory.signature(for: b))
    }

    func testProfileForFileSignature() throws {
        var s = state()
        let preview = try ImportEngine.previewCSV(text: "Date,Description,Amount\n2026-10-01,Cafe,-4.50\n", fileName: "wf-oct.csv", accountID: "checking", environmentID: "a")
        let signature = PayeeMemory.signature(for: preview)
        s.importProfiles = [ImportProfile(key: signature, accountID: "checking", fileName: "wf-oct.csv")]
        XCTAssertEqual(PayeeMemory.profile(forFileSignature: signature, in: s)?.accountID, "checking")
        XCTAssertNotNil(ImportProfile.matches(URL(fileURLWithPath: "/tmp/wf-oct.csv"), in: s))
    }

    func testSignatureFallsBackWithoutStoredValue() {
        let preview = ImportPreview(environmentID: "a", accountID: "checking", fileName: "Known.csv", fileHash: "h", format: "PDF")
        XCTAssertEqual(PayeeMemory.signature(for: preview), "file:known.csv")
    }

    // MARK: Validation and undo integration

    func testValidateRejectsTransferPayeeWithoutDestination() {
        var s = state()
        s.payees = [Payee(key: "FRANKLIN MINT", displayName: "Franklin Mint", kind: .transfer)]
        XCTAssertThrowsError(try FinanceEngine.validate(s))
    }

    func testValidateRejectsDanglingPayeeReferences() {
        var s = state()
        s.payees = [Payee(key: "K", displayName: "K", categoryID: "missing")]
        XCTAssertThrowsError(try FinanceEngine.validate(s))
        var t = state()
        t.payees = [Payee(key: "K", displayName: "K", kind: .transfer, destinationAccountID: "missing")]
        XCTAssertThrowsError(try FinanceEngine.validate(t))
        var u = state()
        u.importProfiles = [ImportProfile(key: "csv:x", accountID: "missing")]
        XCTAssertThrowsError(try FinanceEngine.validate(u))
        XCTAssertNoThrow(try FinanceEngine.validate(state()))
    }

    func testPayeeChangesAreAuditableAndUndoable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-payee-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try VaultStore(url: directory.appendingPathComponent("vault.sqlite"), environmentID: "environment-a", key: Data(repeating: 71, count: 32), initial: state())
        let result = try store.mutate(label: "Create payee") { s in
            PayeeMemory.upsert(Payee(key: "FRANKLIN MINT FC", displayName: "Franklin Mint", kind: .transfer, destinationAccountID: "auto"), into: &s)
        }
        XCTAssertEqual(store.document.state.payees.count, 1)
        try store.undo(changeID: result.changeID)
        XCTAssertTrue(store.document.state.payees.isEmpty)
        try FileManager.default.removeItem(at: directory)
    }

    func testClassifyingGroupDoesNotResolveRowWarnings() {
        var payment = row("Transfer", -31)
        payment.issues = [ImportRow.paymentIssue]
        payment.reviewed = true
        XCTAssertFalse(payment.isReady)
        payment.classify(.transfer, categoryName: nil, destination: "auto")
        XCTAssertTrue(payment.isReady)
        for issue in ["Check OCR amount", "Possible overlapping-statement duplicate"] {
            var suspect = row("Utilities", -21)
            suspect.issues = [ImportRow.paymentIssue, issue]
            suspect.classify(.expense, categoryName: "Utilities", destination: nil)
            XCTAssertFalse(suspect.isReady)
            suspect.reviewed = true
            XCTAssertTrue(suspect.isReady)
        }
    }

    func testIncomingTransferLearnsOtherAccountAndRespectsCorrection() throws {
        var s = state()
        var item = row("Franklin Mint", 20)
        item.classify(.transfer, categoryName: "Utilities", destination: "auto")
        var p = ImportPreview(environmentID: "a", accountID: "checking", fileName: "sample.csv", fileHash: "h", format: "CSV", rows: [item])
        let tx = try ImportEngine.transactions(from: p, in: s, environmentID: "a")
        XCTAssertEqual(tx.first?.accountID, "auto")
        XCTAssertEqual(tx.first?.destinationAccountID, "checking")
        XCTAssertNil(tx.first?.categoryID)
        PayeeMemory.record(imported: tx, from: p, into: &s)
        XCTAssertEqual(s.payees.first?.destinationAccountID, "auto")
        p.rows = [row("Franklin Mint", 34)]
        p = ImportEngine.review(p, in: s)
        XCTAssertEqual(p.rows.first?.destinationAccountID, "auto")
        p.rows[0].classify(.adjustment, categoryName: nil, destination: nil)
        p = ImportEngine.review(p, in: s)
        XCTAssertNil(p.rows[0].destinationAccountID)
        XCTAssertNil(try ImportEngine.transactions(from: p, in: s, environmentID: "a").first?.destinationAccountID)
    }

    func testInvalidRememberedTransfersAreBlockedInPreviewAndAtCommit() {
        var s = state()
        s.accounts[1].isArchived = true
        s.accounts[2].currency = "EUR"
        for other in ["checking", "auto", "hvac", "missing"] {
            var item = row("Franklin Mint", -31)
            item.classify(.transfer, categoryName: nil, destination: other)
            let p = ImportPreview(environmentID: "a", accountID: "checking", fileName: "test.csv", fileHash: "x", format: "CSV", rows: [item])
            XCTAssertEqual(ImportEngine.review(p, in: s).unresolvedCount, 1)
            XCTAssertThrowsError(try ImportEngine.transactions(from: p, in: s, environmentID: "a"))
        }
    }
}
