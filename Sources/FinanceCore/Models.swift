import Foundation

public enum FinanceError: LocalizedError, Equatable {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

public enum FinanceDate {
    public static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }
    public static var today: String { localDay(Date()) }

    /// The user's time zone determines the day. An alternate display calendar
    /// must not change the Gregorian year written into the ledger.
    public static func localDay(_ instant: Date, timeZone: TimeZone = .current) -> String {
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = timeZone
        let local = clock.dateComponents([.year, .month, .day], from: instant)
        return String(format: "%04d-%02d-%02d", local.year!, local.month!, local.day!)
    }
    public static var currentMonth: String { month(today) }
    public static func timestamp() -> String { let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds];return f.string(from:Date()) }
    public static func timestampDate(_ value:String?) -> Date? { guard let value else{return nil};let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds];if let date=f.date(from:value){return date};f.formatOptions=[.withInternetDateTime];return f.date(from:value) }
    public static func date(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let result = calendar.date(from: components) else { return nil }
        let actual = calendar.dateComponents([.year, .month, .day], from: result)
        guard actual.year == parts[0], actual.month == parts[1], actual.day == parts[2] else { return nil }
        return result
    }
    public static func string(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    public static func month(_ value: String) -> String { String(value.prefix(7)) }
    public static func addingMonths(_ value: Int, to day: String) -> String {
        guard let parsed = date(day), let result = calendar.date(byAdding: .month, value: value, to: parsed) else { return day }
        return string(result)
    }
    public static func endOfMonth(_ month: String) -> String {
        guard let first = date(month + "-01"), let next = calendar.date(byAdding: .month, value: 1, to: first), let result = calendar.date(byAdding: .day, value: -1, to: next) else { return month + "-28" }
        return string(result)
    }
    public static func monthDistance(from start: String, to end: String) -> Int {
        guard let a = date(start), let b = date(end) else { return 0 }
        return calendar.dateComponents([.month], from: a, to: b).month ?? 0
    }
}

public enum Money {
    public static func decimal(_ text: String) -> Decimal {
        Decimal(string: text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: ""), locale: Locale(identifier: "en_US_POSIX")) ?? 0
    }
    public static func format(_ value: Decimal, currency: String = "USD") -> String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = currency; f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = 0; f.maximumFractionDigits = value == value.rounded(scale: 0) ? 0 : 2
        return f.string(from: NSDecimalNumber(decimal: value)) ?? "\(value)"
    }
    public static func exactString(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }
}

public extension Decimal {
    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }
    var currencyString: String { Money.format(self) }
    func rounded(scale: Int = 2) -> Decimal { var value = self; var result = Decimal(); NSDecimalRound(&result, &value, scale, .plain); return result }
}

public enum AccountKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case checking, savings, cash, creditCard, loan, mortgage, brokerage, retirement, education, crypto, asset
    public var id: String { rawValue }
    public var displayName: String {
        switch self { case .creditCard: return "Credit card"; case .asset: return "Property & other"; default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }
    public var isLiability: Bool { [.creditCard, .loan, .mortgage].contains(self) }
    public var isInvestment: Bool { [.brokerage, .retirement, .education, .crypto].contains(self) }
    public var isLiquid: Bool { [.checking, .savings, .cash].contains(self) }
    public var symbol: String {
        switch self {
        case .checking: return "building.columns"
        case .savings: return "banknote"
        case .cash: return "dollarsign.circle"
        case .creditCard: return "creditcard"
        case .loan, .mortgage: return "chart.pie"
        case .brokerage, .retirement: return "chart.line.uptrend.xyaxis"
        case .education: return "graduationcap"
        case .crypto: return "bitcoinsign.circle"
        case .asset: return "house"
        }
    }
}
public enum ValuationMode: String, Codable, CaseIterable, Sendable { case ledger, manual, holdings }

public struct Account: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var name: String; public var institution: String; public var kind: AccountKind; public var currency: String
    public var openingBalance: Decimal; public var openingDate: String; public var includedInNetWorth: Bool; public var isArchived: Bool
    public var owner: String; public var valuationMode: ValuationMode; public var manualValue: Decimal?; public var valuationDate: String?; public var color: String; public var revision: Int
    public init(id: String = UUID().uuidString, name: String, institution: String = "", kind: AccountKind = .checking, currency: String = "USD", openingBalance: Decimal = 0, openingDate: String = "2000-01-01", includedInNetWorth: Bool = true, isArchived: Bool = false, owner: String = "Shared", valuationMode: ValuationMode = .ledger, manualValue: Decimal? = nil, valuationDate: String? = nil, color: String = "forest", revision: Int = 1) {
        self.id=id; self.name=name; self.institution=institution; self.kind=kind; self.currency=currency; self.openingBalance=openingBalance; self.openingDate=openingDate; self.includedInNetWorth=includedInNetWorth; self.isArchived=isArchived; self.owner=owner; self.valuationMode=valuationMode; self.manualValue=manualValue; self.valuationDate=valuationDate; self.color=color; self.revision=revision
    }
}
public struct Category: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var name: String; public var icon: String; public var color: String; public var isIncome: Bool
    public init(id: String = UUID().uuidString, name: String, icon: String = "tag", color: String = "forest", isIncome: Bool = false) { self.id=id; self.name=name; self.icon=icon; self.color=color; self.isIncome=isIncome }
}
public enum TransactionKind: String, Codable, CaseIterable, Sendable { case expense, income, transfer, adjustment }
public enum TransactionStatus: String, Codable, CaseIterable, Sendable { case pending, posted }
public struct TransactionSplit: Codable, Sendable, Equatable, Identifiable {
    public var id: String; public var categoryID: String; public var amount: Decimal
    public init(id: String = UUID().uuidString, categoryID: String, amount: Decimal) { self.id=id; self.categoryID=categoryID; self.amount=amount }
}
public struct Transaction: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var accountID: String; public var date: String; public var merchant: String; public var amount: Decimal; public var kind: TransactionKind
    public var categoryID: String?; public var destinationAccountID: String?; public var notes: String; public var status: TransactionStatus; public var splits: [TransactionSplit]
    public var sourceID: String?; public var importBatchID: String?; public var sourceRow: Int?; public var sourcePage: Int?; public var originalDescription: String?; public var revision: Int; public var tags: [String]
    public init(id: String = UUID().uuidString, accountID: String, date: String, merchant: String, amount: Decimal, kind: TransactionKind = .expense, categoryID: String? = nil, destinationAccountID: String? = nil, notes: String = "", status: TransactionStatus = .posted, splits: [TransactionSplit] = [], sourceID: String? = nil, importBatchID: String? = nil, sourceRow: Int? = nil, sourcePage: Int? = nil, originalDescription: String? = nil, revision: Int = 1, tags: [String] = []) {
        self.id=id; self.accountID=accountID; self.date=date; self.merchant=merchant; self.amount=amount; self.kind=kind; self.categoryID=categoryID; self.destinationAccountID=destinationAccountID; self.notes=notes; self.status=status; self.splits=splits; self.sourceID=sourceID; self.importBatchID=importBatchID; self.sourceRow=sourceRow; self.sourcePage=sourcePage; self.originalDescription=originalDescription; self.revision=revision; self.tags=tags
    }
    private enum CodingKeys:String,CodingKey {case id,accountID,date,merchant,amount,kind,categoryID,destinationAccountID,notes,status,splits,sourceID,importBatchID,sourceRow,sourcePage,originalDescription,revision,tags}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        self.init(id:try c.decode(String.self,forKey:.id),accountID:try c.decode(String.self,forKey:.accountID),date:try c.decode(String.self,forKey:.date),merchant:try c.decode(String.self,forKey:.merchant),amount:try c.decode(Decimal.self,forKey:.amount),kind:try c.decode(TransactionKind.self,forKey:.kind),categoryID:try c.decodeIfPresent(String.self,forKey:.categoryID),destinationAccountID:try c.decodeIfPresent(String.self,forKey:.destinationAccountID),notes:try c.decode(String.self,forKey:.notes),status:try c.decode(TransactionStatus.self,forKey:.status),splits:try c.decode([TransactionSplit].self,forKey:.splits),sourceID:try c.decodeIfPresent(String.self,forKey:.sourceID),importBatchID:try c.decodeIfPresent(String.self,forKey:.importBatchID),sourceRow:try c.decodeIfPresent(Int.self,forKey:.sourceRow),sourcePage:try c.decodeIfPresent(Int.self,forKey:.sourcePage),originalDescription:try c.decodeIfPresent(String.self,forKey:.originalDescription),revision:try c.decode(Int.self,forKey:.revision),tags:try c.decodeIfPresent([String].self,forKey:.tags) ?? [])
    }
    public var signedAmount: Decimal { kind == .expense || kind == .transfer ? -amount : amount }
}
public struct BudgetItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var name: String; public var amount: Decimal
    public init(id: String = UUID().uuidString, name: String, amount: Decimal) { self.id=id; self.name=name; self.amount=amount }
}
public struct BudgetLine: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var month: String; public var categoryID: String; public var planned: Decimal; public var revision: Int
    /// Named line items that make up `planned`. When present, the amounts always sum to `planned`
    /// so the category total and its breakdown can never disagree.
    public var items: [BudgetItem]
    public init(id: String = UUID().uuidString, month: String, categoryID: String, planned: Decimal, revision: Int = 1, items: [BudgetItem] = []) { self.id=id; self.month=month; self.categoryID=categoryID; self.planned=planned; self.revision=revision; self.items=items }
    public var itemsTotal: Decimal { items.reduce(Decimal(0)) { $0 + $1.amount } }
    /// True when the amount is a single lump sum with no named breakdown behind it.
    public var isLumpSum: Bool { items.count <= 1 }
    enum CodingKeys: String, CodingKey { case id, month, categoryID, planned, revision, items }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), month: try c.decode(String.self, forKey: .month), categoryID: try c.decode(String.self, forKey: .categoryID), planned: try c.decode(Decimal.self, forKey: .planned), revision: try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1, items: try c.decodeIfPresent([BudgetItem].self, forKey: .items) ?? [])
    }
}
public struct Holding: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var accountID: String; public var symbol: String; public var name: String; public var assetClass: String; public var quantity: Decimal; public var price: Decimal; public var priceDate: String; public var snapshotDate: String; public var costBasis: Decimal?; public var revision: Int; public var sourceID: String?; public var importBatchID: String?; public var sourceRow: Int?; public var originalDescription: String?; public var recordedAt: String?
    public init(id: String = UUID().uuidString, accountID: String, symbol: String, name: String, assetClass: String = "Equity", quantity: Decimal, price: Decimal, priceDate: String, snapshotDate: String? = nil, costBasis: Decimal? = nil, revision: Int = 1, sourceID: String? = nil, importBatchID: String? = nil, sourceRow: Int? = nil, originalDescription: String? = nil, recordedAt: String? = FinanceDate.timestamp()) { self.id=id; self.accountID=accountID; self.symbol=symbol; self.name=name; self.assetClass=assetClass; self.quantity=quantity; self.price=price; self.priceDate=priceDate; self.snapshotDate=snapshotDate ?? priceDate; self.costBasis=costBasis; self.revision=revision; self.sourceID=sourceID; self.importBatchID=importBatchID; self.sourceRow=sourceRow; self.originalDescription=originalDescription; self.recordedAt=recordedAt }
    public var marketValue: Decimal { (quantity * price).rounded() }
    public var unrealizedGain: Decimal? { costBasis.map { marketValue - $0 } }
}
public enum InvestmentActivityKind: String, Codable, CaseIterable, Sendable { case buy, sell, dividend, reinvestment, fee, split, transferIn, transferOut }
public struct InvestmentActivity: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var accountID: String; public var symbol: String; public var date: String; public var kind: InvestmentActivityKind; public var quantity: Decimal; public var price: Decimal; public var amount: Decimal; public var linkedTransactionID: String?; public var revision: Int; public var sourceID: String?; public var importBatchID: String?; public var sourceRow: Int?; public var originalDescription: String?; public var afterSnapshotID: String?; public var afterSnapshotRevision: Int?; public var recordedAt: String?
    public init(id: String = UUID().uuidString, accountID: String, symbol: String, date: String, kind: InvestmentActivityKind, quantity: Decimal = 0, price: Decimal = 0, amount: Decimal = 0, linkedTransactionID: String? = nil, revision: Int = 1, sourceID: String? = nil, importBatchID: String? = nil, sourceRow: Int? = nil, originalDescription: String? = nil, afterSnapshotID: String? = nil, afterSnapshotRevision: Int? = nil, recordedAt: String? = FinanceDate.timestamp()) { self.id=id; self.accountID=accountID; self.symbol=symbol; self.date=date; self.kind=kind; self.quantity=quantity; self.price=price; self.amount=amount; self.linkedTransactionID=linkedTransactionID; self.revision=revision; self.sourceID=sourceID; self.importBatchID=importBatchID; self.sourceRow=sourceRow; self.originalDescription=originalDescription; self.afterSnapshotID=afterSnapshotID; self.afterSnapshotRevision=afterSnapshotRevision; self.recordedAt=recordedAt }
}
public enum GoalKind: String, Codable, CaseIterable, Sendable { case house, education, emergency, custom
    public var symbol: String { switch self { case .house: return "house"; case .education: return "graduationcap"; case .emergency: return "shield.lefthalf.filled"; case .custom: return "sparkles" } }
}
public struct GoalAllocation: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var accountID: String; public var amount: Decimal
    public init(id: String = UUID().uuidString, accountID: String, amount: Decimal) { self.id=id; self.accountID=accountID; self.amount=amount }
}
public struct HousePlan: Codable, Sendable, Equatable {
    public var purchasePrice: Decimal; public var downPaymentPercent: Decimal; public var closingCosts: Decimal; public var movingCosts: Decimal; public var reserves: Decimal; public var mortgageRate: Decimal; public var mortgageYears: Int; public var annualTax: Decimal; public var annualInsurance: Decimal; public var monthlyHOA: Decimal
    public init(purchasePrice: Decimal = 900000, downPaymentPercent: Decimal = 20, closingCosts: Decimal = 18000, movingCosts: Decimal = 3000, reserves: Decimal = 25000, mortgageRate: Decimal = 6, mortgageYears: Int = 30, annualTax: Decimal = 9000, annualInsurance: Decimal = 2400, monthlyHOA: Decimal = 0) { self.purchasePrice=purchasePrice; self.downPaymentPercent=downPaymentPercent; self.closingCosts=closingCosts; self.movingCosts=movingCosts; self.reserves=reserves; self.mortgageRate=mortgageRate; self.mortgageYears=mortgageYears; self.annualTax=annualTax; self.annualInsurance=annualInsurance; self.monthlyHOA=monthlyHOA }
    public var cashTarget: Decimal { purchasePrice * downPaymentPercent / 100 + closingCosts + movingCosts + reserves }
    public var mortgagePrincipal: Decimal { purchasePrice * (1 - downPaymentPercent / 100) }
}
public struct Goal: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var name: String; public var kind: GoalKind; public var targetAmount: Decimal; public var targetDate: String; public var monthlyContribution: Decimal; public var beneficiary: String; public var priority: Int; public var annualGrowthRate: Decimal; public var inflationRate: Decimal; public var allocations: [GoalAllocation]; public var eligibleAccountIDs: [String]; public var housePlan: HousePlan?; public var revision: Int
    public init(id: String = UUID().uuidString, name: String, kind: GoalKind = .custom, targetAmount: Decimal, targetDate: String, monthlyContribution: Decimal = 0, beneficiary: String = "", priority: Int = 1, annualGrowthRate: Decimal = 0, inflationRate: Decimal = 0, allocations: [GoalAllocation] = [], eligibleAccountIDs: [String] = [], housePlan: HousePlan? = nil, revision: Int = 1) { self.id=id; self.name=name; self.kind=kind; self.targetAmount=targetAmount; self.targetDate=targetDate; self.monthlyContribution=monthlyContribution; self.beneficiary=beneficiary; self.priority=priority; self.annualGrowthRate=annualGrowthRate; self.inflationRate=inflationRate; self.allocations=allocations; self.eligibleAccountIDs=eligibleAccountIDs; self.housePlan=housePlan; self.revision=revision }
    public var currentAmount: Decimal { allocations.reduce(0) { $0 + $1.amount } }
}
public struct RecurringItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var name: String; public var accountID: String; public var amount: Decimal; public var kind: TransactionKind; public var categoryID: String?; public var dayOfMonth: Int; public var isConfirmed: Bool; public var frequency: String
    public init(id: String = UUID().uuidString, name: String, accountID: String, amount: Decimal, kind: TransactionKind = .expense, categoryID: String? = nil, dayOfMonth: Int = 1, isConfirmed: Bool = false, frequency: String = "monthly") { self.id=id; self.name=name; self.accountID=accountID; self.amount=amount; self.kind=kind; self.categoryID=categoryID; self.dayOfMonth=dayOfMonth; self.isConfirmed=isConfirmed; self.frequency=frequency }
}
public struct CategorizationRule: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var contains: String; public var categoryID: String; public var priority: Int
    /// Absent on existing substring rules. True only for an explicit, future-purchases-only choice.
    public var exactPurchase: Bool?
    public init(id: String = UUID().uuidString, contains: String, categoryID: String, priority: Int = 0) { self.id=id; self.contains=contains; self.categoryID=categoryID; self.priority=priority }
}
/// How a payee profile came into existence. `learned` entries are created from a
/// correction the user already made, so they never ask the same question twice.
public enum PayeeSource: String, Codable, Sendable { case learned, manual, agent }

/// A remembered counterparty. The key is a normalized descriptor so every monthly
/// statement variant of the same merchant resolves to one profile.
public struct Payee: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    /// Normalized match key, produced by `PayeeMemory.normalize(_:)`.
    public var key: String
    public var displayName: String
    public var categoryID: String?
    public var kind: TransactionKind?
    public var destinationAccountID: String?
    /// When set, the profile only applies to imports from this account.
    public var accountID: String?
    public var autoApply: Bool
    public var timesSeen: Int
    public var lastSeen: String?
    public var source: PayeeSource
    public var revision: Int
    public var createdAt: String
    public init(id: String = UUID().uuidString, key: String, displayName: String, categoryID: String? = nil, kind: TransactionKind? = nil, destinationAccountID: String? = nil, accountID: String? = nil, autoApply: Bool = true, timesSeen: Int = 0, lastSeen: String? = nil, source: PayeeSource = .manual, revision: Int = 1, createdAt: String = FinanceDate.timestamp()) {
        self.id=id; self.key=key; self.displayName=displayName; self.categoryID=categoryID; self.kind=kind
        self.destinationAccountID=destinationAccountID; self.accountID=accountID; self.autoApply=autoApply
        self.timesSeen=timesSeen; self.lastSeen=lastSeen; self.source=source; self.revision=revision; self.createdAt=createdAt
    }
    /// True when the profile carries a decision worth applying to an import row.
    public var hasAssignment: Bool { categoryID != nil || kind != nil || destinationAccountID != nil }
}

/// A file-format binding: which account a recurring statement belongs to, plus the
/// column mapping that was confirmed for it.
public struct ImportProfile: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    /// Stable file signature, for example `ofx:1234567890` or `csv:date|description|amount`.
    public var key: String
    public var accountID: String
    public var mapping: CSVMapping?
    public var fileName: String?
    public var lastImportDate: String?
    public var revision: Int
    public init(id: String = UUID().uuidString, key: String, accountID: String, mapping: CSVMapping? = nil, fileName: String? = nil, lastImportDate: String? = nil, revision: Int = 1) {
        self.id=id; self.key=key; self.accountID=accountID; self.mapping=mapping; self.fileName=fileName; self.lastImportDate=lastImportDate; self.revision=revision
    }
}

public struct Reconciliation: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var accountID: String; public var date: String; public var statementBalance: Decimal; public var ledgerBalance: Decimal; public var isStale: Bool
    public var statementStartDate: String?
    public init(id: String = UUID().uuidString, accountID: String, date: String, statementBalance: Decimal, ledgerBalance: Decimal, isStale: Bool = false, statementStartDate: String? = nil) { self.id=id; self.accountID=accountID; self.date=date; self.statementBalance=statementBalance; self.ledgerBalance=ledgerBalance; self.isStale=isStale; self.statementStartDate=statementStartDate }
    public var difference: Decimal { statementBalance - ledgerBalance }
}
public struct ImportBatch: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var fileName: String; public var fileHash: String; public var accountID: String; public var createdAt: String; public var transactionIDs: [String]; public var startDate: String?; public var endDate: String?
    public init(id: String = UUID().uuidString, fileName: String, fileHash: String, accountID: String, createdAt: String = FinanceDate.today, transactionIDs: [String] = [], startDate: String? = nil, endDate: String? = nil) { self.id=id; self.fileName=fileName; self.fileHash=fileHash; self.accountID=accountID; self.createdAt=createdAt; self.transactionIDs=transactionIDs; self.startDate=startDate; self.endDate=endDate }
}
public struct AccountValuation: Codable, Sendable, Identifiable, Equatable {
    public var provenance: ValuationProvenance?
    public var id: String; public var accountID: String; public var date: String; public var value: Decimal; public var source: String
    public init(id: String = UUID().uuidString, accountID: String, date: String, value: Decimal, source: String = "Manual") { self.id=id; self.accountID=accountID; self.date=date; self.value=value; self.source=source }
}
public struct ExchangeRate: Codable, Sendable, Identifiable, Equatable {
    public var id: String; public var currency: String; public var rateToBase: Decimal; public var date: String; public var source: String
    public init(id: String = UUID().uuidString, currency: String, rateToBase: Decimal, date: String, source: String = "Manual") { self.id=id; self.currency=currency; self.rateToBase=rateToBase; self.date=date; self.source=source }
}
public struct FinanceState: Codable, Sendable, Equatable {
    /// One optional comparison per month. It never contributes to the detailed budget.
    public var everydayBudgets: [EverydayBudget] = []
    public var schemaVersion: Int; public var currency: String; public var householdName: String; public var accounts: [Account]; public var categories: [Category]; public var transactions: [Transaction]; public var budgets: [BudgetLine]; public var holdings: [Holding]; public var goals: [Goal]; public var recurring: [RecurringItem]; public var rules: [CategorizationRule]; public var reconciliations: [Reconciliation]; public var importBatches: [ImportBatch]; public var investmentActivities: [InvestmentActivity]; public var exchangeRates: [ExchangeRate]; public var valuations: [AccountValuation]; public var payees: [Payee]; public var importProfiles: [ImportProfile]; public var connections: [AccountConnection]
    public init(schemaVersion: Int = 1, currency: String = "USD", householdName: String = "My household", accounts: [Account] = [], categories: [Category] = [], transactions: [Transaction] = [], budgets: [BudgetLine] = [], holdings: [Holding] = [], goals: [Goal] = [], recurring: [RecurringItem] = [], rules: [CategorizationRule] = [], reconciliations: [Reconciliation] = [], importBatches: [ImportBatch] = [], investmentActivities: [InvestmentActivity] = [], exchangeRates: [ExchangeRate] = [], valuations: [AccountValuation] = [], payees: [Payee] = [], importProfiles: [ImportProfile] = [], connections: [AccountConnection] = []) { self.schemaVersion=schemaVersion; self.currency=currency; self.householdName=householdName; self.accounts=accounts; self.categories=categories; self.transactions=transactions; self.budgets=budgets; self.holdings=holdings; self.goals=goals; self.recurring=recurring; self.rules=rules; self.reconciliations=reconciliations; self.importBatches=importBatches; self.investmentActivities=investmentActivities; self.exchangeRates=exchangeRates; self.valuations=valuations; self.payees=payees; self.importProfiles=importProfiles; self.connections=connections }
    private enum CodingKeys:String,CodingKey {case everydayBudgets,schemaVersion,currency,householdName,accounts,categories,transactions,budgets,holdings,goals,recurring,rules,reconciliations,importBatches,investmentActivities,exchangeRates,valuations,payees,importProfiles,connections}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        self.init(schemaVersion:try c.decode(Int.self,forKey:.schemaVersion),currency:try c.decode(String.self,forKey:.currency),householdName:try c.decode(String.self,forKey:.householdName),accounts:try c.decode([Account].self,forKey:.accounts),categories:try c.decode([Category].self,forKey:.categories),transactions:try c.decode([Transaction].self,forKey:.transactions),budgets:try c.decode([BudgetLine].self,forKey:.budgets),holdings:try c.decode([Holding].self,forKey:.holdings),goals:try c.decode([Goal].self,forKey:.goals),recurring:try c.decode([RecurringItem].self,forKey:.recurring),rules:try c.decode([CategorizationRule].self,forKey:.rules),reconciliations:try c.decode([Reconciliation].self,forKey:.reconciliations),importBatches:try c.decode([ImportBatch].self,forKey:.importBatches),investmentActivities:try c.decodeIfPresent([InvestmentActivity].self,forKey:.investmentActivities) ?? [],exchangeRates:try c.decodeIfPresent([ExchangeRate].self,forKey:.exchangeRates) ?? [],valuations:try c.decodeIfPresent([AccountValuation].self,forKey:.valuations) ?? [],payees:try c.decodeIfPresent([Payee].self,forKey:.payees) ?? [],importProfiles:try c.decodeIfPresent([ImportProfile].self,forKey:.importProfiles) ?? [],connections:try c.decodeIfPresent([AccountConnection].self,forKey:.connections) ?? [])
        everydayBudgets = try c.decodeIfPresent([EverydayBudget].self, forKey: .everydayBudgets) ?? []
    }

}

public struct LedgerPosting: Codable, Sendable, Equatable { public var accountID: String; public var amount: Decimal; public init(accountID: String, amount: Decimal) { self.accountID=accountID; self.amount=amount } }
public struct FinancialOverview: Codable, Sendable {
    public var netWorth: Decimal; public var assets: Decimal; public var liabilities: Decimal; public var cash: Decimal; public var income: Decimal; public var spending: Decimal; public var budgetTotal: Decimal; public var budgetRemaining: Decimal; public var incomeKnown: Bool; public var savingsRate: Decimal?; public var month: String; public var asOf: String; public var warnings: [String]
}
public struct HistoryPoint: Codable, Sendable, Identifiable { public var date: String; public var value: Decimal; public var id: String { date }; public init(date: String, value: Decimal) { self.date=date; self.value=value } }
public struct BudgetSuggestion: Codable, Sendable, Identifiable { public var categoryID: String; public var amount: Decimal; public var explanation: String; public var sampleMonths: Int; public var id: String { categoryID } }
public struct BudgetProposal: Codable, Sendable { public var lines: [BudgetSuggestion]; public var income: Decimal?; public var warnings: [String] }
public struct GoalProjection: Codable, Sendable { public var funded: Decimal; public var monthlyRequired: Decimal; public var projectedAmount: Decimal; public var shortfall: Decimal; public var progress: Double; public var monthsRemaining: Int; public var warnings: [String] }
public struct CashForecastItem: Codable, Sendable, Identifiable { public var id: String; public var name: String; public var date: String; public var amount: Decimal; public var isIncome: Bool; public var accountID: String }
