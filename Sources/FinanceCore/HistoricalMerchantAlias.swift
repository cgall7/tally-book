import Foundation

/// An explicit, vault-local approval to include one exact ledger descriptor.
public struct HistoricalMerchantAlias: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let merchant: String
    public let alias: String
    public let accountID: String
    public let startMonth: String
    public let endMonth: String
    public let approvedAt: String

    init(merchant: String, alias: String, accountID: String, startMonth: String, endMonth: String) {
        self.id = UUID().uuidString
        self.merchant = merchant
        self.alias = alias
        self.accountID = accountID
        self.startMonth = startMonth
        self.endMonth = endMonth
        self.approvedAt = FinanceDate.timestamp()
    }

    var evidence: JSONValue {
        .object(["id": .string(id), "merchant": .string(merchant), "alias": .string(alias),
                 "account_id": .string(accountID), "start_month": .string(startMonth),
                 "end_month": .string(endMonth), "approved_at": .string(approvedAt)])
    }
}

extension VaultStore {
    public func revokeHistoricalMerchantAlias(id: String) throws {
        guard document.historicalMerchantAliases.contains(where: { $0.id == id }) else { return }
        try replaceMetadata { $0.historicalMerchantAliases.removeAll { $0.id == id } }
    }

    public func approveHistoricalMerchantAlias(merchant: String, alias: String, accountID: String,
                                               startMonth: String, endMonth: String) throws {
        func same(_ left: String, _ right: String) -> Bool {
            left.caseInsensitiveCompare(right) == .orderedSame
        }
        guard startMonth.count == 7, endMonth.count == 7,
              FinanceDate.date(startMonth + "-01") != nil, FinanceDate.date(endMonth + "-01") != nil,
              startMonth <= endMonth, !same(merchant, alias),
              !merchant.isEmpty, merchant.count <= 200, !alias.isEmpty, alias.count <= 200,
              document.state.accounts.contains(where: { $0.id == accountID }),
              document.state.transactions.contains(where: { same($0.merchant, merchant) }),
              document.state.transactions.contains(where: { $0.accountID == accountID && same($0.merchant, alias) }) else {
            throw FinanceError.invalid("Select two distinct ledger merchant names, an account containing the alias, and an ordered month range.")
        }
        let overlaps = document.historicalMerchantAliases.filter {
            $0.accountID == accountID && $0.startMonth <= endMonth && startMonth <= $0.endMonth && same($0.alias, alias)
        }
        guard overlaps.allSatisfy({ same($0.merchant, merchant) }) else {
            throw FinanceError.invalid("This descriptor already has an overlapping approval for another merchant.")
        }
        guard !overlaps.contains(where: { $0.startMonth == startMonth && $0.endMonth == endMonth }) else { return }
        let approval = HistoricalMerchantAlias(merchant: merchant, alias: alias, accountID: accountID,
                                               startMonth: startMonth, endMonth: endMonth)
        try replaceMetadata { $0.historicalMerchantAliases.append(approval) }
    }
}
