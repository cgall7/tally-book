import XCTest
@testable import FinanceCore

/// Teaching Tally Book from a sentence. The parser is deterministic, so these tests
/// pin both what becomes a rule and what deliberately does not.
final class RuleTeachingTests: XCTestCase {

    private func state() -> FinanceState {
        FinanceState(
            householdName: "Colin & Kat Family",
            accounts: [
                Account(id: "checking", name: "Strike Checking", kind: .checking, openingBalance: 4200),
                Account(id: "card", name: "Hood Credit Card", kind: .creditCard, openingBalance: -3000, openingDate: "2026-01-01")
            ],
            categories: [
                Category(id: "transport", name: "Transportation"),
                Category(id: "grocery", name: "Groceries"),
                Category(id: "housing", name: "Housing"),
                Category(id: "income", name: "Income", isIncome: true)
            ],
            transactions: [
                Transaction(id: "t1", accountID: "card", date: "2026-10-02", merchant: "SP+ PARKING GARAGE", amount: 18, kind: .expense, originalDescription: "SP+ PARKING GARAGE PHILA PA"),
                Transaction(id: "t2", accountID: "card", date: "2026-09-14", merchant: "PARKING METER 4412", amount: 4, kind: .expense, originalDescription: "PARKING METER 4412 PHILA"),
                Transaction(id: "t3", accountID: "checking", date: "2026-09-30", merchant: "Kimberton Whole Foods", amount: 128.44, kind: .expense, originalDescription: "KIMBERTON WHOLE FOODS 0412"),
                Transaction(id: "t4", accountID: "card", date: "2026-09-20", merchant: "Parking Refund", amount: 18, kind: .income, originalDescription: "PARKING CHARGE REFUND"),
                Transaction(id: "t5", accountID: "card", date: "2026-08-01", merchant: "Split Parking", amount: 40, kind: .expense, categoryID: "transport", splits: [TransactionSplit(categoryID: "transport", amount: 40)])
            ]
        )
    }

    // MARK: What becomes a rule

    func testParkingInTheLabelBecomesTransportation() throws {
        guard case .rule(let proposal) = RuleTeaching.parse("any transaction with parking in the label should be considered transportation", in: state()) else {
            return XCTFail("the sentence should parse as a rule")
        }
        XCTAssertEqual(proposal.phrase, "parking")
        XCTAssertEqual(proposal.categoryID, "transport")
        XCTAssertEqual(proposal.categoryName, "Transportation")
        XCTAssertEqual(proposal.affected.map(\.id), ["t1", "t2"], "both parking expenses, newest first")
        XCTAssertEqual(proposal.changes, 2)
    }

    func testAnythingFromKimbertonBecomesGroceries() throws {
        guard case .rule(let proposal) = RuleTeaching.parse("anything from kimberton should be groceries", in: state()) else {
            return XCTFail("the sentence should parse as a rule")
        }
        XCTAssertEqual(proposal.phrase, "kimberton")
        XCTAssertEqual(proposal.categoryID, "grocery")
        XCTAssertEqual(proposal.affected.map(\.id), ["t3"])
    }

    func testShortDeclarativeShapeAlsoWorks() throws {
        guard case .rule(let proposal) = RuleTeaching.parse("parking is transportation", in: state()) else {
            return XCTFail("a short declarative should parse")
        }
        XCTAssertEqual(proposal.phrase, "parking")
        XCTAssertEqual(proposal.categoryID, "transport")
    }

    func testSingularAndPluralCategoryNamesResolve() throws {
        guard case .rule(let proposal) = RuleTeaching.parse("anything saying kimberton belongs in the grocery category", in: state()) else {
            return XCTFail("singular category name should resolve")
        }
        XCTAssertEqual(proposal.categoryID, "grocery")
    }

    // MARK: What does not

    func testAQuestionIsNeverTurnedIntoARule() {
        for question in [
            "how much is transportation this year?",
            "how much is transportation this year",
            "what did I spend on groceries",
            "show me everything from kimberton",
            "tell me about parking in the label"
        ] {
            XCTAssertEqual(RuleTeaching.parse(question, in: state()), .notARule, question)
        }
    }

    func testUnknownCategoryIsReportedInsteadOfGuessed() {
        guard case .unknownCategory(let name) = RuleTeaching.parse("anything with parking should be transit", in: state()) else {
            return XCTFail("an unknown category should be reported, not invented")
        }
        XCTAssertEqual(name, "transit")
    }

    // MARK: Matching rules

    func testRulesOnlyTouchTheDirectionTheCategoryDescribes() {
        let matched = RuleTeaching.matches(phrase: "parking", categoryID: "transport", in: state())
        XCTAssertEqual(matched.map(\.id), ["t1", "t2"], "an income refund is not an expense rule's business")

        let income = RuleTeaching.matches(phrase: "parking", categoryID: "income", in: state())
        XCTAssertEqual(income.map(\.id), ["t4"])
    }

    func testRowsWithSplitsAreLeftAlone() {
        let matched = RuleTeaching.matches(phrase: "parking", categoryID: "transport", in: state())
        XCTAssertFalse(matched.contains { $0.id == "t5" }, "a split row was categorized on purpose; a rule must not flatten it")
    }

    func testThePhraseIsReadFromTheStatementLabelToo() {
        var fixture = state()
        fixture.transactions.append(Transaction(id: "t6", accountID: "card", date: "2026-07-04", merchant: "SQ *GARAGE", amount: 22, kind: .expense, originalDescription: "SQ *GARAGE PARKING LOT"))
        let matched = RuleTeaching.matches(phrase: "parking", categoryID: "transport", in: fixture)
        XCTAssertTrue(matched.contains { $0.id == "t6" }, "the original statement text counts as the label")
    }

    // MARK: Applying rules

    func testApplyingCreatesTheRuleAndReclassifiesExistingRows() {
        var fixture = state()
        let changed = RuleTeaching.apply(phrase: "parking", categoryID: "transport", reclassifyExisting: true, in: &fixture)
        XCTAssertEqual(changed, 2)
        XCTAssertEqual(fixture.rules.count, 1)
        XCTAssertEqual(fixture.rules[0].contains, "parking")
        XCTAssertEqual(fixture.rules[0].categoryID, "transport")
        XCTAssertEqual(fixture.transactions.first { $0.id == "t1" }?.categoryID, "transport")
        XCTAssertEqual(fixture.transactions.first { $0.id == "t1" }?.revision, 2, "a reclassified row is a new revision, so undo can see it")
        XCTAssertNil(fixture.transactions.first { $0.id == "t4" }?.categoryID, "the refund is untouched")
    }

    func testApplyingWithoutReclassifyingLeavesHistoryAlone() {
        var fixture = state()
        let changed = RuleTeaching.apply(phrase: "parking", categoryID: "transport", reclassifyExisting: false, in: &fixture)
        XCTAssertEqual(changed, 0)
        XCTAssertNil(fixture.transactions.first { $0.id == "t1" }?.categoryID)
        XCTAssertEqual(fixture.rules.count, 1, "the rule still applies to future imports")
    }

    func testTeachingTheSamePhraseAgainUpdatesInsteadOfDuplicating() {
        var fixture = state()
        RuleTeaching.apply(phrase: "parking", categoryID: "transport", reclassifyExisting: true, in: &fixture)
        RuleTeaching.apply(phrase: "Parking", categoryID: "grocery", reclassifyExisting: false, in: &fixture)
        XCTAssertEqual(fixture.rules.count, 1)
        XCTAssertEqual(fixture.rules[0].categoryID, "grocery")
    }

    func testARowAlreadyInTheRightCategoryIsNotCountedAsAChange() {
        var fixture = state()
        fixture.transactions[0].categoryID = "transport"
        guard case .rule(let proposal) = RuleTeaching.parse("anything with parking is transportation", in: fixture) else {
            return XCTFail("should parse")
        }
        XCTAssertEqual(proposal.affected.count, 2)
        XCTAssertEqual(proposal.alreadyCorrect, 1)
        XCTAssertEqual(proposal.changes, 1)
    }
}
