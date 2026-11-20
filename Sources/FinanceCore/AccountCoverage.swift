import Foundation

public struct StatementPeriod: Sendable, Equatable {
    public let start: String
    public let end: String
}

public struct AccountCoverage: Sendable {
    public let unverifiedPeriods: [StatementPeriod]
    public let latestReconciliation: Reconciliation?
    public let balanceEvidenceDate: String?
    public let statementReconciliationIDs: [String]
}

extension FinanceEngine {
    /// Reports inclusive gaps in the requested interval. For manual valuations,
    /// only balance evidence applies. Invalid ranges are programmer errors.
    public static func accountCoverage(_ account: Account, in state: FinanceState, from start: String, through end: String) -> AccountCoverage {
        accountCoverage(account, in: state, from: start, through: end, evidenceThrough: end)
    }

    static func accountCoverage(_ account: Account, in state: FinanceState, from start: String,
                                through end: String, evidenceThrough: String) -> AccountCoverage {
        precondition(FinanceDate.date(start) != nil && FinanceDate.date(end) != nil && start <= end)
        let ordered = state.reconciliations
            .filter { $0.accountID == account.id && $0.date <= evidenceThrough }
            .sorted { $0.date < $1.date }
        var seen = Set<String>()
        let latestByDate = ordered.reversed().filter { seen.insert($0.date).inserted }
        let latest = latestByDate.first
        let matched = latestByDate.filter { !$0.isStale && $0.difference == 0 }
        if account.valuationMode == .manual {
            let valuation = (state.valuations.filter { $0.accountID == account.id }.map(\.date) +
                [account.valuationDate].compactMap { $0 }).filter { $0 <= end }.max()
            return AccountCoverage(unverifiedPeriods: [], latestReconciliation: latest, balanceEvidenceDate: valuation, statementReconciliationIDs: [])
        }
        let periods = matched.compactMap { record -> (period: StatementPeriod, id: String)? in
            guard let opening = record.statementStartDate, opening <= record.date, opening <= end, record.date >= start else { return nil }
            return (StatementPeriod(start: max(start, opening), end: min(end, record.date)), record.id)
        }.sorted { $0.period.start < $1.period.start }
        func adjacentDay(_ day: String, offset: Int) -> String {
            FinanceDate.string(FinanceDate.calendar.date(byAdding: .day, value: offset, to: FinanceDate.date(day)!)!)
        }
        var gaps: [StatementPeriod] = []
        var cursor = start
        var evidenceIDs: [String] = []
        for (period, id) in periods {
            guard period.end >= cursor else { continue }
            if period.start > cursor {
                gaps.append(StatementPeriod(start: cursor, end: adjacentDay(period.start, offset: -1)))
            }
            evidenceIDs.append(id)
            if period.end == end {
                return AccountCoverage(unverifiedPeriods: gaps, latestReconciliation: latest, balanceEvidenceDate: matched.first?.date, statementReconciliationIDs: evidenceIDs)
            }
            cursor = adjacentDay(period.end, offset: 1)
        }
        gaps.append(StatementPeriod(start: cursor, end: end))
        return AccountCoverage(unverifiedPeriods: gaps, latestReconciliation: latest, balanceEvidenceDate: matched.first?.date, statementReconciliationIDs: evidenceIDs)
    }
}
