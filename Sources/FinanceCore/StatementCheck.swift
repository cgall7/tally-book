import Foundation

/// A Home check requires period evidence and a matching closing balance.
/// The account editor can still record a comparison with a difference.
public struct StatementCheck: Sendable {
    public let account: Account
    public let start: String
    public let end: String
    public let closing: Decimal
    public let confirmed: Bool

    public init(account: Account, start: String, end: String, closing: Decimal, confirmed: Bool) {
        self.account = account
        self.start = start
        self.end = end
        self.closing = closing
        self.confirmed = confirmed
    }

    public func record(in state: inout FinanceState, today: String = FinanceDate.today) throws {
        guard confirmed, !account.isArchived, account.valuationMode == .ledger,
              state.accounts.contains(account), ImportEngine.isISODate(start), ImportEngine.isISODate(end),
              start >= account.openingDate, start <= end, end <= today else {
            throw FinanceError.invalid("Check the account and statement dates, then confirm that all entries are recorded.")
        }
        let ledger = FinanceEngine.balance(account, in: state, asOf: end)
        guard ledger == closing else {
            throw FinanceError.invalid("The closing balance differs from your book. Check the statement entries first.")
        }
        let record = Reconciliation(accountID: account.id, date: end, statementBalance: closing,
                                    ledgerBalance: ledger, statementStartDate: start)
        // Only the last reconciliation per closing date counts. Never silently
        // shorten a matched period when adding coverage from the Home screen.
        if let last = state.reconciliations.last(where: { $0.accountID == account.id && $0.date == end }),
           !last.isStale, last.difference == 0, let oldStart = last.statementStartDate, oldStart <= start {
            throw FinanceError.invalid("This period is already matched. Check the dates on your statement.")
        }
        state.reconciliations.append(record)
    }
}
