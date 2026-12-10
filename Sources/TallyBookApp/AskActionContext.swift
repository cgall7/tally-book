import FinanceCore

@MainActor
struct AskActionContext {
    let execute: @MainActor (String,[String:JSONValue]) async throws -> JSONValue
    let isValid: @MainActor () -> Bool
    var historicalMerchantAliases: [HistoricalMerchantAlias] = []
}
