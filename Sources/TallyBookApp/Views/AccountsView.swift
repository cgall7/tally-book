import SwiftUI
import FinanceCore

/// Display balances in their own currency even when a reporting total is unavailable.
struct AccountAmounts {
    let local: [String: Decimal]
    let reporting: [String: Decimal]

    init(_ state: FinanceState, asOf day: String) {
        var local: [String: Decimal] = [:]
        var reporting: [String: Decimal] = [:]
        for account in state.accounts {
            let amount = FinanceEngine.balance(account, in: state, asOf: day)
            local[account.id] = amount
            reporting[account.id] = FinanceEngine.converted(amount, from: account.currency, in: state, asOf: day)
        }
        self.local = local
        self.reporting = reporting
    }

    func missingRates(_ accounts: [Account]) -> [String] {
        Set(accounts.filter { reporting[$0.id] == nil }.map(\.currency)).sorted()
    }

    func groupTotal(_ accounts: [Account]) -> Decimal? {
        var total: Decimal = 0
        for account in accounts {
            guard let amount = reporting[account.id] else { return nil }
            total += account.kind.isLiability ? -amount : amount
        }
        return total
    }
}

struct MissingRateNotice: View {
    let currencies: [String]
    let detail: String
    let open: () -> Void

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Missing exchange rate · " + currencies.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                    .font(.headline).foregroundStyle(TallyBookTheme.ochre)
                Text(detail).font(.callout).foregroundStyle(TallyBookTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Open exchange rates", action: open).buttonStyle(TallyBookButtonStyle()).fixedSize()
        }
    }
}

struct AccountsView: View {
    @EnvironmentObject var model: AppModel
    @State private var editing: Account?
    @State private var reconciling: Account?
    @State private var history: Account?
    @State private var add = false
    var body: some View {
        if let state = model.state {
            let amounts = AccountAmounts(state, asOf: FinanceDate.today)
            let missing = amounts.missingRates(state.accounts.filter(\.includedInNetWorth))
            ScrollView {
                VStack(alignment: .leading, spacing: 27) {
                    HStack { PageHeading(title: "Accounts", subtitle: "Balances as of \(tallyToday())"); Spacer(); Button { add = true } label: { Label("Add account", systemImage: "plus") }.buttonStyle(TallyBookButtonStyle(prominent: true)) }
                    if !state.accounts.isEmpty {
                        TallyBookCard {
                            if !missing.isEmpty {
                                MissingRateNotice(currencies: missing, detail: "Net worth, assets and liabilities are unavailable. Each account shows its original currency.") {
                                    model.openSettings(.currency)
                                }
                            } else {
                                let summary = FinanceEngine.overview(state)
                                HStack(alignment: .center, spacing: 24) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        SectionHeading(title: "Net worth", subtitle: "Across included accounts")
                                        AmountText(amount: summary.netWorth, size: 36, currency: state.currency)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                                        GridRow {
                                            Text("Assets")
                                            AmountText(amount: summary.assets, currency: state.currency)
                                                .gridColumnAlignment(.trailing)
                                        }.accessibilityElement(children: .combine)
                                        GridRow {
                                            Text("Liabilities")
                                            AmountText(amount: summary.liabilities, currency: state.currency)
                                        }.accessibilityElement(children: .combine)
                                    }
                                }
                            }
                        }
                    }
                    if state.accounts.isEmpty { EmptyState(icon: "wallet.bifold", title: "No accounts yet", detail: "Add a checking account, credit card, or investment.", action: "Add an account", perform: { add = true }).frame(height: 300) }
                    ForEach(["Everyday money", "Investments", "Property & other", "Liabilities"], id: \.self) { group in
                        let accounts = state.accounts.filter { !$0.isArchived && accountGroup($0.kind) == group }
                        if !accounts.isEmpty {
                            VStack(alignment: .leading, spacing: 15) {
                                HStack {
                                    SectionHeading(title: group)
                                    Spacer()
                                    if let total = amounts.groupTotal(accounts) {
                                        AmountText(amount: total, size: 17, currency: state.currency).foregroundStyle(TallyBookTheme.secondary)
                                    } else {
                                        Button("Missing rate · " + amounts.missingRates(accounts).joined(separator: ", ")) {
                                            model.openSettings(.currency)
                                        }.buttonStyle(.link).help("Open exchange rates to calculate this subtotal")
                                    }
                                }
                                ForEach(accounts) { account in
                                    if let balance = amounts.local[account.id] { accountRow(account, state: state, balance: balance) }
                                }
                            }
                        }
                    }
                    if state.accounts.contains(where: { $0.isArchived }) {
                        DisclosureGroup("Archived accounts") { ForEach(state.accounts.filter { $0.isArchived }) { account in if let balance = amounts.local[account.id] { accountRow(account, state: state, balance: balance) } } }.font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                    }
                }.padding(32)
            }.sheet(item: $editing) { AccountEditor(account: $0) }.sheet(item: $reconciling) { ReconciliationEditor(account: $0) }.sheet(item: $history) { ReconciliationHistory(account: $0) }.sheet(isPresented: $add) { AccountEditor(account: nil) }
        }
    }
    private func accountGroup(_ kind: AccountKind) -> String { if kind.isLiability { return "Liabilities" }; if kind.isInvestment { return "Investments" }; if kind == .asset { return "Property & other" }; return "Everyday money" }
    private func accountRow(_ account: Account, state: FinanceState, balance: Decimal) -> some View {
        HStack(spacing: 17) {
            Image(systemName: account.kind.symbol).font(.system(size: 20, weight: .light)).frame(width: 49, height: 49).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 5) { Text(account.name).font(.system(size: 14, weight: .medium)); Text([account.institution, account.kind.displayName, account.owner].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary) }
            Spacer()
            if !account.includedInNetWorth { Pill(text: "Excluded") }
            let end = tallyToday()
            let start = FinanceDate.addingMonths(-3, to: end)
            let coverage = FinanceEngine.accountCoverage(account, in: state, from: start, through: end)
            VStack(alignment: .trailing, spacing: 5) {
                if let latest = coverage.latestReconciliation, latest.isStale || latest.difference != 0 {
                    Pill(text: "Reconciliation needs review", color: TallyBookTheme.coral)
                } else if coverage.balanceEvidenceDate == nil {
                    Pill(text: account.valuationMode == .manual ? "No dated valuation" : "Unreconciled", color: TallyBookTheme.coral)
                }
                if let evidence = coverage.balanceEvidenceDate {
                    Text("Balance evidence · \(tallyShortDate(evidence))")
                    if evidence < FinanceDate.addingMonths(-1, to: end) {
                        Pill(text: "Balance evidence is over a month old", color: TallyBookTheme.coral)
                    }
                }
                if !coverage.unverifiedPeriods.isEmpty {
                    Button("Recent statement gaps (\(coverage.unverifiedPeriods.count))") { history = account }
                        .buttonStyle(.link)
                }
            }.font(.system(size: 11))
            VStack(alignment: .trailing, spacing: 5) { AmountText(amount: account.kind.isLiability ? -balance : balance, size: 21, currency: account.currency); Text(account.valuationDate.map { "Valued \(tallyShortDate($0))" } ?? (account.kind.isLiability ? (balance > 0 ? "Credit balance · overpaid" : "Amount owed") : "Based on local records")).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }.frame(minWidth: 135, alignment: .trailing)
            Menu {
                Button("Edit account") { editing = account }
                Button("Reconcile statement") { reconciling = account }
                Button("Reconciliation history") { history = account }
                Button(account.isArchived ? "Restore account" : "Archive account") { model.mutate(label: "Updated account visibility") { s in if let i = s.accounts.firstIndex(where: { $0.id == account.id }) { s.accounts[i].isArchived.toggle(); s.accounts[i].revision += 1 } } }
            } label: { Image(systemName: "ellipsis").frame(width: 25, height: 30) }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 30).accessibilityLabel("Actions for \(account.name)")
        }.padding(19).background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(TallyBookTheme.line, lineWidth: 1))
    }
}

struct AccountEditor: View {
    let account: Account?
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var isCreditBalance = false
    @State private var name = ""
    @State private var institution = ""
    @State private var owner = "Shared"
    @State private var currency = "USD"
    @State private var kind = AccountKind.checking
    @State private var mode = ValuationMode.ledger
    @State private var balance = "0"
    @State private var date = FinanceDate.today
    @State private var included = true
    @State private var valueSource = "Manual"
    @State private var environmentID = ""
    private var hasFinancialHistory: Bool {
        guard let account,let state=model.state else{return false}
        return account.openingBalance != 0 || state.transactions.contains{$0.accountID==account.id || $0.destinationAccountID==account.id} || state.holdings.contains{$0.accountID==account.id} || state.valuations.contains{$0.accountID==account.id} || state.investmentActivities.contains{$0.accountID==account.id} || account.manualValue != nil
    }
    private func modeAllowed(_ proposed:ValuationMode)->Bool {
        guard let account,hasFinancialHistory else{return true}
        return proposed==account.valuationMode || (account.valuationMode == .ledger && proposed == .holdings)
    }
    var body: some View {
        EditorFrame(title: account == nil ? "New account" : "Edit account", subtitle: model.activeEnvironment?.name ?? "", saveTitle: account == nil ? "Add account" : "Save account", canSave: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && tallyDecimal(balance) != nil && currency.range(of: #"^[A-Za-z]{3}$"#, options: .regularExpression) != nil, guidance: tallyDecimal(balance) == nil ? amountExample : nil, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 20) {
                Field(title: "Account name") { TextField("Everyday checking", text: $name) }
                HStack(spacing: 16) { Field(title: "Institution") { TextField("Bank or provider", text: $institution) }; Field(title: "Owner") { TextField("Shared", text: $owner) } }
                HStack(spacing: 16) { Field(title: "Account type") { Picker("Type", selection: $kind) { ForEach(AccountKind.allCases) { Text($0.displayName).tag($0) } }.labelsHidden() }; Field(title: "Currency") { TextField("USD", text: $currency).textCase(.uppercase).frame(width: 90).disabled(hasFinancialHistory) } }
                if hasFinancialHistory { Text("Currency is fixed once an account has financial history. Use a separate account for another currency.").font(.system(size:10)).foregroundStyle(TallyBookTheme.secondary) }
                Field(title: "How this account is valued") { Picker("Valuation", selection: $mode) { Text("Opening balance + transactions").tag(ValuationMode.ledger).disabled(!modeAllowed(.ledger)); Text("Dated manual valuation").tag(ValuationMode.manual).disabled(!modeAllowed(.manual)); Text("Investment cash + holdings").tag(ValuationMode.holdings).disabled(!modeAllowed(.holdings)) }.labelsHidden() }
                if kind.isLiability {
                    Field(title: "Balance type") {
                        Picker("Balance type", selection: $isCreditBalance) {
                            Text("Amount owed").tag(false)
                            Text("Overpaid credit").tag(true)
                        }.pickerStyle(.segmented).labelsHidden()
                    }
                }
                HStack(spacing: 16) { Field(title: kind.isLiability ? (isCreditBalance ? "Credit balance (overpaid)" : "Amount owed") : mode == .manual ? "Current valuation" : mode == .holdings ? "Opening investment cash" : "Opening balance") { TextField("0.00", text: $balance) }; Field(title: mode == .manual ? "Valuation date" : "Opening date") { TallyDateField(title: mode == .manual ? "Valuation date" : "Opening date", value: $date, use: .recorded) } }
                if mode == .manual { Field(title: "Where this value came from · optional") { TextField("Zillow Zestimate, appraisal, county record", text: $valueSource) } }
                Text(mode == .manual ? "Use the value on the selected date." : kind.isLiability ? (isCreditBalance ? "Enter the credit your lender owes you as a positive amount." : "Enter what you owe as a positive amount. Tally Book subtracts it from net worth.") : mode == .holdings ? "Enter cash only. Your holdings are valued separately and added once." : "Enter the balance before any transactions on the opening date. Earlier transactions appear in history but do not change this balance.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                Toggle("Include in net worth", isOn: $included).toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            }
        }.onAppear {
            environmentID = model.activeEnvironment?.id ?? ""
            currency = model.state?.currency ?? "USD"
            if let a = account { valueSource = model.state?.valuations.last { $0.accountID == a.id }?.source ?? "Manual"; name=a.name; institution=a.institution; owner=a.owner; currency=a.currency; kind=a.kind; mode=a.valuationMode; balance=Money.exactString(a.valuationMode == .manual ? a.manualValue ?? a.openingBalance : a.openingBalance); date=a.valuationMode == .manual ? a.valuationDate ?? a.openingDate : a.openingDate; included=a.includedInNetWorth; if a.kind.isLiability, let stored = tallyDecimal(balance) { isCreditBalance = stored > 0; balance = Money.exactString(abs(stored)) } }
        }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this account in its original environment."; return }
        guard let entered = tallyDecimal(balance) else { return }
        let value = FinanceEngine.enteredAccountBalance(entered, kind: kind, isCreditBalance: isCreditBalance)
        model.mutate(label: account == nil ? "Added account" : "Edited account") { state in
            if let original = account {
                guard let current = state.accounts.first(where: { $0.id == original.id }), current.revision == original.revision else { throw FinanceError.invalid("This account changed while you were editing. Reopen it to review the latest version.") }
            }
            var a = account ?? Account(name: name)
            a.name=name; a.institution=institution; a.owner=owner; a.kind=kind; a.currency=currency.uppercased(); a.valuationMode=mode; a.includedInNetWorth=included; a.revision += 1
            if mode == .manual { a.manualValue=value; a.valuationDate=date; state.valuations.append(AccountValuation(accountID: a.id, date: date, value: value, source: String(valueSource.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)).isEmpty ? "Manual" : String(valueSource.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)))) }
            else { a.openingBalance=value; a.openingDate=date }
            if let i = state.accounts.firstIndex(where: { $0.id == a.id }) { state.accounts[i]=a } else { state.accounts.append(a) }
            for i in state.reconciliations.indices where state.reconciliations[i].accountID == a.id { state.reconciliations[i].isStale = true }
        }
        if model.error == nil { dismiss() }
    }
}

struct ReconciliationEditor: View {
    let account: Account
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var date = FinanceDate.today
    @State private var balance = ""
    @State private var includePeriod = false
    @State private var periodStart = ""
    private var validPeriod: Bool { !periodStart.isEmpty && periodStart <= date }
    @State private var environmentID = ""
    var body: some View {
        EditorFrame(title: "Reconcile account", subtitle: account.name, saveTitle: "Save reconciliation", canSave: tallyDecimal(balance) != nil && date <= FinanceDate.today && (!includePeriod || validPeriod),
                    guidance: includePeriod && !validPeriod ? "Choose a statement opening date on or before the close." : nil,
                    cancel: { dismiss() }, save: {
            guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this reconciliation in its original environment."; return }
            guard let value = tallyDecimal(balance), date <= FinanceDate.today, !includePeriod || validPeriod else { return }
            model.mutate(label: "Reconciled \(account.name)") { s in
                guard let current=s.accounts.first(where:{$0.id==account.id}) else{throw FinanceError.invalid("This account is no longer available.")}
                let ledger=FinanceEngine.balance(current,in:s,asOf:date)
                s.reconciliations.append(Reconciliation(accountID:account.id,date:date,statementBalance:value,ledgerBalance:ledger,isStale:value != ledger,statementStartDate:includePeriod ? periodStart : nil))
            }
            if model.error == nil { dismiss() }
        }) {
            VStack(alignment: .leading, spacing: 21) {
                Field(title: "Statement closing date") {
                    TallyDateField(title: "Statement closing date", value: $date, use: .statementEnd,
                                   bounds: BookDate.supported.lowerBound...FinanceDate.today,
                                   otherEnd: includePeriod ? periodStart : nil)
                }
                Toggle("Confirm I entered all transactions for this statement period", isOn: $includePeriod)
                if includePeriod {
                    Field(title: "Statement opening date") {
                        TallyDateField(title: "Statement opening date", value: $periodStart, use: .statementStart(date),
                                       bounds: BookDate.supported.lowerBound...date, otherEnd: date,
                                       placeholder: "Choose opening date")
                    }
                }
                Field(title: "Statement closing balance · " + account.currency) { TextField("0.00", text: $balance) }
                Text("Use a negative statement balance for money owed. Reconciliation records the comparison without inserting a balancing transaction.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                if let value = tallyDecimal(balance), let state = model.state, let current=state.accounts.first(where:{$0.id==account.id}) { let ledger = FinanceEngine.balance(current, in: state, asOf: date); TallyBookCard { VStack(spacing: 15) { HStack { Text("Ledger balance"); Spacer(); Text(tallyMoney(ledger,currency:current.currency,decimals:2)) }; HStack { Text("Difference"); Spacer(); Text(tallyMoney(value-ledger,currency:current.currency,decimals:2)).foregroundStyle(value == ledger ? TallyBookTheme.forest : TallyBookTheme.coral) } }.font(.system(size: 12)).monospacedDigit() } }
            }
        }.onAppear { environmentID = model.activeEnvironment?.id ?? "" }
    }
}
