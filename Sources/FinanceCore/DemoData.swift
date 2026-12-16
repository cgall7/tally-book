import Foundation

public enum DemoData {
    /// New demo books have a reviewable purchase and two periods of fictional
    /// evidence. No user book, existing demo, or imported statement uses this.
    public static func spendingDemo(asOf day: String) -> FinanceState {
        var state = makeState(asOf: day)
        let first = BookDate.monthStart(day)
        let previous = BookDate.adding(-1, .month, to: first)
        // Keep the documented balance, monthly total and 12-month history.
        if let index = state.transactions.lastIndex(where: {
            $0.kind == .expense && $0.date >= first && $0.categoryID == "groceries"
        }) {
            state.transactions[index].categoryID = nil
            state.transactions[index].merchant = "Millstone Market"
            state.transactions[index].originalDescription = "Millstone Market"
        }
        for account in state.accounts where account.valuationMode == .ledger {
            for (start, end) in [(previous, BookDate.adding(-1, to: first)), (first, day)] {
                let amount = FinanceEngine.balance(account, in: state, asOf: end)
                state.reconciliations.append(.init(id: "fictional-\(account.id)-\(end)", accountID: account.id,
                                                   date: end, statementBalance: amount, ledgerBalance: amount,
                                                   statementStartDate: start))
            }
        }
        return state
    }

    /// A deterministic fictional household. Never merge this into a user's live environment.
    public static func makeState(asOf: String = "2026-10-29") -> FinanceState {
        let firstMonth = FinanceDate.month(FinanceDate.addingMonths(-11, to: asOf))
        let firstDay = firstMonth + "-01"
        var state = FinanceState(householdName: "The Morgan household")
        state.categories = Category.defaults
        state.accounts = [
            .init(id: "checking", name: "Everyday checking", institution: "Chase", kind: .checking, openingBalance: 12500, openingDate: firstDay, color: "blue"),
            .init(id: "house-fund", name: "Dream house fund", institution: "Ally", kind: .savings, openingBalance: 44000, openingDate: firstDay, color: "forest"),
            .init(id: "emergency", name: "Rainy day reserve", institution: "Ally", kind: .savings, openingBalance: 18000, openingDate: firstDay, color: "mint"),
            .init(id: "card", name: "Sapphire Preferred", institution: "Chase", kind: .creditCard, openingBalance: -240, openingDate: firstDay, color: "blue"),
            .init(id: "brokerage", name: "Long-term investing", institution: "Fidelity", kind: .brokerage, openingBalance: 2800, openingDate: firstDay, valuationMode: .holdings, color: "forest"),
            .init(id: "retirement", name: "Retirement", institution: "Vanguard", kind: .retirement, openingBalance: 1200, openingDate: firstDay, owner: "Alex", valuationMode: .holdings, color: "coral"),
            .init(id: "milo-529", name: "Milo’s education", institution: "NY 529", kind: .education, openingBalance: 0, openingDate: firstDay, owner: "Milo", valuationMode: .holdings, color: "sand"),
            .init(id: "ella-529", name: "Ella’s education", institution: "NY 529", kind: .education, openingBalance: 0, openingDate: firstDay, owner: "Ella", valuationMode: .holdings, color: "purple"),
            .init(id: "bitcoin", name: "Bitcoin savings", institution: "Self custody", kind: .crypto, openingBalance: 0, openingDate: firstDay, valuationMode: .holdings, color: "sand"),
            .init(id: "home", name: "Our home", institution: "Manual valuation", kind: .asset, openingBalance: 620000, openingDate: firstDay, valuationMode: .manual, color: "forest"),
            .init(id: "mortgage", name: "Home mortgage", institution: "Chase", kind: .mortgage, openingBalance: -392000, openingDate: firstDay, color: "coral")
        ]
        var sequence = 0
        func add(_ month: String, _ day: Int, _ merchant: String, _ amount: Decimal, _ category: String? = nil, account: String = "card", kind: TransactionKind = .expense, destination: String? = nil, notes: String = "") {
            let date = month + String(format: "-%02d", day)
            guard date <= asOf else { return }
            sequence += 1
            state.transactions.append(.init(id: "demo-t\(sequence)", accountID: account, date: date, merchant: merchant, amount: amount, kind: kind, categoryID: category, destinationAccountID: destination, notes: notes, sourceID: "fictional-\(sequence)", originalDescription: merchant))
        }
        for offset in 0..<12 {
            let month = FinanceDate.month(FinanceDate.addingMonths(offset, to: firstDay))
            let variation = Decimal((offset * 7) % 23)
            add(month, 1, "Acme Studio · payroll", 6400, "income", account: "checking", kind: .income)
            add(month, 15, "Northstar · payroll", 5700, "income", account: "checking", kind: .income)
            add(month, 2, "Mortgage · principal", 1850, account: "checking", kind: .transfer, destination: "mortgage")
            add(month, 2, "Mortgage · interest", 1435, "housing", account: "checking")
            add(month, 3, "Con Edison", 145 + variation, "housing", account: "checking")
            add(month, 4, "Whole Foods Market", 164 + variation, "groceries")
            add(month, 5, "Little Oaks Preschool", 620, "family", account: "checking")
            add(month, 6, "Blue Bottle Coffee", Decimal(string: "18.50")!, "dining")
            add(month, 7, "Verizon Fios", 79, "housing", account: "checking")
            add(month, 8, "Trader Joe’s", 92 + variation, "groceries")
            add(month, 9, "Shell", Decimal(string: "54.72")!, "transport")
            add(month, 10, "Apple One", Decimal(string: "25.95")!, "subscriptions")
            add(month, 11, "Local food pantry", 100, "giving", account: "checking")
            add(month, 12, "Sweetgreen", Decimal(string: "42.60")!, "dining")
            add(month, 13, "City Pediatrics", 85, "health")
            add(month, 14, "Target", 124 + variation, "shopping")
            add(month, 16, "Spotify Family", Decimal(string: "19.99")!, "subscriptions")
            add(month, 17, "MTA", 84, "transport")
            add(month, 18, "Saturday swimming", 120, "family")
            add(month, 19, "Lilia", 116 + variation, "dining")
            add(month, 20, "State Farm", 168, "housing", account: "checking")
            add(month, 21, "Brooklyn Bookshop", 48, "shopping")
            if offset % 3 == 0 { add(month, 22, "Weekend away", 480 + variation, "travel") }
            if offset == 5 { add(month, 23, "Target · return", -34, "shopping") }
            add(month, 24, "Vanguard · contribution", 800, account: "checking", kind: .transfer, destination: "brokerage")
            let statementSpend = state.transactions.filter { $0.accountID == "card" && $0.kind == .expense && FinanceDate.month($0.date) == month && $0.date <= month + "-24" }.reduce(Decimal(0)) { $0 + $1.amount }
            add(month, 25, "Sapphire · payment", statementSpend, account: "checking", kind: .transfer, destination: "card")
            add(month, 27, "Whole Foods Market", 138 + variation, "groceries")
            add(month, 28, "Dream house · contribution", 1500, account: "checking", kind: .transfer, destination: "house-fund")
            let valuationDay = min(FinanceDate.endOfMonth(month), asOf)
            state.valuations.append(.init(id: "demo-home-\(offset)", accountID: "home", date: valuationDay, value: 620000 + Decimal(offset * 1350), source: "Fictional estimate"))
            let positions: [(String,String,String,String,Decimal,Decimal,Decimal)] = [
                ("brokerage", "VTI", "Total Stock Market ETF", "US equity", 245, 242 + Decimal(offset * 3), 53500),
                ("brokerage", "VXUS", "Total International Stock ETF", "International equity", 340, 58 + Decimal(offset), 18300),
                ("brokerage", "BND", "Total Bond Market ETF", "Bonds", 260, Decimal(string: "70.50")! + Decimal(offset)/4, 18000),
                ("retirement", "VOO", "S&P 500 ETF", "US equity", 455, 455 + Decimal(offset * 5), 174000),
                ("milo-529", "529-M", "Age-based education fund", "Education", 490, 23 + Decimal(offset)/4, 10000),
                ("ella-529", "529-E", "Age-based education fund", "Education", 370, 23 + Decimal(offset)/4, 7600),
                ("bitcoin", "BTC", "Bitcoin", "Crypto", Decimal(string: "0.22")!, 76000 + Decimal(offset * 1700), 12500)
            ]
            for p in positions { state.holdings.append(.init(id: "demo-h-\(p.0)-\(p.1)-\(offset)", accountID: p.0, symbol: p.1, name: p.2, assetClass: p.3, quantity: p.4, price: p.5, priceDate: valuationDay, costBasis: p.6, recordedAt: valuationDay + "T23:59:59Z")) }
        }
        // The demo's documented current net worth is fixed, with historical valuations adjusted consistently.
        let delta = Decimal(847320) - FinanceEngine.overview(state, asOf: asOf).netWorth
        for index in state.valuations.indices { state.valuations[index].value += delta }
        if let homeIndex = state.accounts.firstIndex(where: { $0.id == "home" }) { state.accounts[homeIndex].openingBalance += delta }
        let month = FinanceDate.month(asOf)
        let limits: [(String,Decimal)] = [("housing",2100),("groceries",650),("dining",350),("transport",250),("shopping",300),("family",850),("health",180),("travel",250),("subscriptions",100),("giving",100)]
        state.budgets = limits.map { .init(id: "budget-\($0.0)-\(month)", month: month, categoryID: $0.0, planned: $0.1) }
        state.goals = [
            .init(id: "dream-house", name: "A place to grow", kind: .house, targetAmount: 180000, targetDate: FinanceDate.addingMonths(36, to: asOf), monthlyContribution: 2400, beneficiary: "Our family", priority: 1, allocations: [.init(id: "house-allocation", accountID: "house-fund", amount: 62000)], housePlan: .init(purchasePrice: 750000, downPaymentPercent: 20, closingCosts: 15000, movingCosts: 3000, reserves: 12000)),
            .init(id: "milo-education", name: "Milo’s next chapter", kind: .education, targetAmount: 100000, targetDate: FinanceDate.addingMonths(132, to: asOf), monthlyContribution: 400, beneficiary: "Milo", priority: 2, allocations: [.init(id: "milo-allocation", accountID: "milo-529", amount: 12000)]),
            .init(id: "ella-education", name: "Ella’s bright future", kind: .education, targetAmount: 100000, targetDate: FinanceDate.addingMonths(168, to: asOf), monthlyContribution: 350, beneficiary: "Ella", priority: 2, allocations: [.init(id: "ella-allocation", accountID: "ella-529", amount: 9000)]),
            .init(id: "emergency-goal", name: "Room to breathe", kind: .emergency, targetAmount: 24000, targetDate: FinanceDate.addingMonths(12, to: asOf), monthlyContribution: 500, beneficiary: "Our family", priority: 1, allocations: [.init(id: "emergency-allocation", accountID: "emergency", amount: 18000)])
        ]
        state.recurring = [
            .init(id: "r-mortgage", name: "Mortgage · interest", accountID: "checking", amount: 1435, categoryID: "housing", dayOfMonth: 2, isConfirmed: true),
            .init(id: "r-school", name: "Little Oaks Preschool", accountID: "checking", amount: 620, categoryID: "family", dayOfMonth: 5, isConfirmed: true),
            .init(id: "r-apple", name: "Apple One", accountID: "card", amount: Decimal(string: "25.95")!, categoryID: "subscriptions", dayOfMonth: 10, isConfirmed: true),
            .init(id: "r-payroll", name: "Acme Studio", accountID: "checking", amount: 6400, kind: .income, categoryID: "income", dayOfMonth: 1, isConfirmed: true)
        ]
        state.rules = [ .init(id: "rule-grocery", contains: "whole foods", categoryID: "groceries"), .init(id: "rule-joe", contains: "trader joe", categoryID: "groceries"), .init(id: "rule-mta", contains: "mta", categoryID: "transport"), .init(id: "rule-pay", contains: "payroll", categoryID: "income") ]
        return state
    }
}

public extension Category {
    /// Shared starter categories for an empty book. No sample transactions are involved.
    static let defaults: [Category] = [
        .init(id: "housing", name: "Home & utilities", icon: "house", color: "forest"),
        .init(id: "groceries", name: "Groceries", icon: "carrot", color: "mint"),
        .init(id: "dining", name: "Dining out", icon: "fork.knife", color: "coral"),
        .init(id: "transport", name: "Transport", icon: "car", color: "blue"),
        .init(id: "shopping", name: "Shopping", icon: "bag", color: "purple"),
        .init(id: "family", name: "Family & kids", icon: "figure.2.and.child.holdinghands", color: "sand"),
        .init(id: "health", name: "Health", icon: "heart", color: "coral"),
        .init(id: "travel", name: "Travel", icon: "airplane", color: "blue"),
        .init(id: "subscriptions", name: "Subscriptions", icon: "play.rectangle", color: "purple"),
        .init(id: "giving", name: "Giving", icon: "gift", color: "mint"),
        .init(id: "income", name: "Take-home pay", icon: "arrow.down.left", color: "forest", isIncome: true)
    ]
}
