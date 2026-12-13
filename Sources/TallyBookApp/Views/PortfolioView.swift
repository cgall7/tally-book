import SwiftUI
import AppKit
import FinanceCore

/// Never turn a partially converted selection into a complete allocation or gain.
struct PortfolioAmounts {
    struct Totals {
        var total: Decimal = 0
        var byClass: [String: Decimal] = [:]
        var knownBasis: Decimal = 0
        var valueWithBasis: Decimal = 0
        var hasBasis = false
    }

    let totals: Totals?
    let missingRates: [String]

    init(_ holdings: [Holding], in state: FinanceState, asOf day: String) {
        var amounts = Totals()
        var missing = Set<String>()
        for holding in holdings {
            let currency = state.accounts.first { $0.id == holding.accountID }?.currency ?? state.currency
            guard let value = FinanceEngine.converted(holding.marketValue, from: currency, in: state, asOf: day) else {
                missing.insert(currency)
                continue
            }
            amounts.total += value
            amounts.byClass[holding.assetClass, default: 0] += value
            if let basis = holding.costBasis,
               let cost = FinanceEngine.converted(basis, from: currency, in: state, asOf: day) {
                amounts.knownBasis += cost
                amounts.valueWithBasis += value
                amounts.hasBasis = true
            }
        }
        missingRates = missing.sorted()
        totals = missing.isEmpty && !holdings.isEmpty ? amounts : nil
    }
}

struct PortfolioView: View {
    @EnvironmentObject var model: AppModel
    @State private var selectedAccount = ""
    @State private var editing: Holding?
    @State private var add = false
    @State private var activity = false
    private struct Allocation: Identifiable { var name: String; var value: Decimal; var id: String { name } }
    var body: some View {
        if let state = model.state {
            let holdings = FinanceEngine.currentHoldings(state, accountID: selectedAccount.isEmpty ? nil : selectedAccount)
            let amounts = PortfolioAmounts(holdings, in: state, asOf: FinanceDate.today)
            let eligible = state.accounts.contains { $0.kind.isInvestment && $0.valuationMode == .holdings && !$0.isArchived }
            if !eligible && holdings.isEmpty && selectedAccount.isEmpty && state.investmentActivities.isEmpty {
                EmptyState(icon: "chart.pie", title: "Track your investments", detail: "Add an investment account using Investment cash + holdings. Enter only cash as the opening balance, then add positions here.", action: "Open Accounts", perform: { model.selectedPage = "Accounts" })
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack { PageHeading(title: "Portfolio", subtitle: "Market value at recorded prices"); Spacer(); Button("Record activity") { activity = true }.buttonStyle(TallyBookButtonStyle()); Button { add = true } label: { Label("Add holding", systemImage: "plus") }.buttonStyle(TallyBookButtonStyle(prominent: true)) }
                    if let totals = amounts.totals {
                        let total = totals.total
                        let allocations = totals.byClass.map { Allocation(name: $0.key, value: $0.value) }
                            .filter { $0.value > 0 }.sorted {
                                if $0.value == $1.value { return $0.name < $1.name }
                                return $0.value > $1.value
                            }
                        HStack(alignment: .top, spacing: 22) {
                            TallyBookCard {
                                VStack(alignment: .leading, spacing: 19) {
                                    Eyebrow(text: "Holdings value")
                                    AmountText(amount: total, size: 44, weight: .medium, currency: state.currency).tracking(-1.5)
                                    Text("\(holdings.count) positions · imported and manual prices").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                                    Divider().padding(.vertical, 5)
                                    HStack { VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Known cost basis"); if totals.hasBasis { AmountText(amount: totals.knownBasis, size: 23, currency: state.currency) } else { Text("Not available").font(.system(size: 18)).foregroundStyle(TallyBookTheme.secondary) } }; Spacer(); VStack(alignment: .leading, spacing: 7) { Eyebrow(text: "Unrealized gain"); if totals.hasBasis { AmountText(amount: totals.valueWithBasis - totals.knownBasis, size: 23, currency: state.currency).foregroundStyle(totals.valueWithBasis >= totals.knownBasis ? TallyBookTheme.forest : TallyBookTheme.coral) } else { Text("Not available").font(.system(size: 18)).foregroundStyle(TallyBookTheme.secondary) } } }
                                    Text("Gains include known basis only, translated at stored exchange rates. Currency gains are excluded. Cash is shown in account balances.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                                }
                            }
                            TallyBookCard {
                                VStack(alignment: .leading, spacing: 16) {
                                    SectionHeading(title: "Allocation", subtitle: "Market value by asset class")
                                    if allocations.isEmpty {
                                        Text("No positive asset-class values to show.")
                                            .foregroundStyle(TallyBookTheme.secondary)
                                    }
                                    ForEach(allocations) { item in
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                Text(item.name)
                                                Spacer()
                                                Text(tallyMoney(item.value, currency: state.currency, decimals: 2))
                                                    .fontWeight(.semibold).monospacedDigit()
                                            }
                                            if total > 0 {
                                                let share = tallyNumber(item.value / total)
                                                ProgressView(value: min(share, 1))
                                                    .tint(TallyBookTheme.chart)
                                                    .accessibilityHidden(true)
                                                Text(share, format: .percent.precision(.fractionLength(0...1)))
                                                    .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                                            }
                                        }.accessibilityElement(children: .combine)
                                    }
                                }.font(.system(size: 13))
                            }
                        }
                    } else if !amounts.missingRates.isEmpty {
                        TallyBookCard {
                            MissingRateNotice(currencies: amounts.missingRates, detail: "Add a dated rate to see holdings value, allocation and gains. Each holding shows its original currency.") {
                                model.openSettings(.currency)
                            }
                        }
                    }
                    HStack { SectionHeading(title: "Holdings", subtitle: "Prices as of their recorded dates"); Spacer(); Picker("Account", selection: $selectedAccount) { Text("All investment accounts").tag(""); ForEach(state.accounts.filter { $0.kind.isInvestment }) { Text($0.name).tag($0.id) } }.labelsHidden().frame(width: 220) }
                    if holdings.isEmpty { EmptyState(icon: "chart.pie", title: "No holdings to show", detail: "Add holdings and dated prices to see your allocation. No connected brokerage is required.", action: "Add a holding", perform: { add = true }).frame(height: 280) }
                    else {
                        TallyBookCard(padding: 0) {
                            VStack(spacing: 0) {
                                HStack { Text("ASSET").frame(maxWidth: .infinity, alignment: .leading); Text("QUANTITY").frame(width: 95, alignment: .trailing); Text("PRICE").frame(width: 95, alignment: .trailing); Text("VALUE").frame(width: 110, alignment: .trailing); Text("AS OF").frame(width: 75, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary).padding(20)
                                ForEach(holdings.sorted { $0.marketValue > $1.marketValue }) { h in
                                    Divider().overlay(TallyBookTheme.line)
                                    Button { editing = h } label: {
                                        HStack(spacing: 12) {
                                            Text(String(h.symbol.prefix(2))).font(.system(size: 12, weight: .semibold)).frame(width: 37, height: 37).background(TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                                            VStack(alignment: .leading, spacing: 4) { Text(h.symbol).font(.system(size: 13, weight: .semibold)); Text(h.name).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading)
                                            Text(Money.exactString(h.quantity)).font(.system(size: 12)).monospacedDigit().frame(width: 95, alignment: .trailing)
                                            Text(tallyUnitPrice(h.price,currency:state.accounts.first { $0.id == h.accountID }?.currency ?? state.currency)).font(.system(size:12,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width:95,alignment:.trailing).help("Exact unit price: " + Money.exactString(h.price))
                                            AmountText(amount: h.marketValue, size: 13, currency: state.accounts.first { $0.id == h.accountID }?.currency ?? state.currency).frame(width: 110, alignment: .trailing)
                                            Text(tallyShortDate(h.priceDate)).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).frame(width: 75, alignment: .trailing)
                                        }.padding(19).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if !state.investmentActivities.isEmpty {
                        TallyBookCard {
                            VStack(alignment: .leading, spacing: 16) {
                                SectionHeading(title: "Recent investment activity")
                                ForEach(Array(state.investmentActivities.filter { selectedAccount.isEmpty || $0.accountID == selectedAccount }.sorted { $0.date > $1.date }.prefix(8))) { item in
                                    HStack { Image(systemName: "arrow.left.arrow.right").frame(width: 25).foregroundStyle(TallyBookTheme.secondary); VStack(alignment: .leading, spacing: 4) { Text(item.kind.rawValue.capitalized + (item.symbol.isEmpty ? "" : " · " + item.symbol)).font(.system(size: 12, weight: .medium)); Text(item.date + " · " + (state.accounts.first { $0.id == item.accountID }?.name ?? "")).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }; Spacer(); if item.quantity > 0 { Text(Money.exactString(item.quantity) + " units").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary) }; Text(tallyMoney(item.amount,currency:state.accounts.first{$0.id==item.accountID}?.currency ?? state.currency,decimals:2)).font(.system(size:12,weight:.medium)).monospacedDigit() }
                                }
                            }
                        }
                    }
                    Text("Prices are manually entered or imported. Holdings are not live quotes. Missing cost basis is excluded from gain calculations.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                }.padding(32)
            }.sheet(isPresented: $activity) { InvestmentActivityEditor() }.sheet(isPresented: $add) { HoldingEditor(holding: nil) }.sheet(item: $editing) { HoldingEditor(holding: $0) }
        }
    }
    }
}

struct HoldingEditor: View {
    let holding: Holding?
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var accountID = ""
    @State private var symbol = ""
    @State private var name = ""
    @State private var assetClass = "Equity"
    @State private var quantity = ""
    @State private var price = ""
    @State private var basis = ""
    @State private var date = Date()
    @State private var environmentID = ""
    @State private var copiedRequest = false
    private var currency: String { model.state?.accounts.first { $0.id == accountID }?.currency ?? "USD" }
    private var classes: [String] {
        var values = ["Equity", "Fixed income", "Crypto", "Other"]
        if holding == nil { values.append("Real estate") }
        if let current = holding?.assetClass, !values.contains(current) { values.append(current) }
        return values
    }
    private var isProperty: Bool { assetClass == "Real estate" }
    /// Property has no ticker or share count, so the symbol is derived from its name.
    private var propertySymbol: String {
        let letters = name.uppercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? "PROPERTY" : String(letters.prefix(12))
    }
    var body: some View {
        EditorFrame(title: holding == nil ? (isProperty ? "New property" : "New holding") : (isProperty ? "Edit property" : "Edit holding"), subtitle: isProperty ? "Record what the property is worth on a date." : "Record a dated position and valuation.", saveTitle: isProperty ? "Save property" : "Save holding", canSave: canSave, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 19) {
                Field(title: isProperty ? "Account" : "Investment account") { Picker("Account", selection: $accountID) { Text("Choose an account").tag(""); ForEach(model.state?.accounts.filter { $0.kind.isInvestment && $0.valuationMode == .holdings && !$0.isArchived } ?? []) { Text($0.name).tag($0.id) } }.labelsHidden() }
                .disabled(holding != nil)
                if holding != nil { Text("A new dated value updates this position. Its account and symbol stay fixed.").foregroundStyle(TallyBookTheme.secondary) }
                if holding == nil && isProperty { Field(title: "Asset class") { assetClassPicker } }
                if accountID.isEmpty { Text("In Accounts, add an investment account valued as Investment cash + holdings. Enter opening cash separately from positions.").font(.system(size:11)).foregroundStyle(TallyBookTheme.secondary) }
                if isProperty {
                    Field(title: "Property") { TextField("Street address or name", text: $name) }
                    HStack(spacing: 15) { Field(title: "Estimated value") { TextField("0.00", text: $price) }; Field(title: "Value as of") { DatePicker("", selection: $date, displayedComponents: .date).labelsHidden() } }
                    Field(title: "Purchase price · optional") { TextField("What you paid", text: $basis) }
                    if let value = tallyDecimal(price) { HStack { Text("Recorded value").font(.system(size: 13)); Spacer(); AmountText(amount: value, size: 25, currency: currency) }.padding(18).background(TallyBookTheme.mint.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)) }
                    Text("A home is one dated value, so there is no ticker, share count, or share price. Enter the estimate you trust — a Zestimate, an appraisal, or your own figure — and the date it applies to. Every earlier value stays in history.")
                        .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                    VStack(alignment: .leading, spacing: 6) {
                        Button { copyValuationRequest() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: copiedRequest ? "checkmark" : "doc.on.doc").font(.system(size: 10))
                                Text(copiedRequest ? "Request copied" : "Copy a Zillow request for your agent").font(.system(size: 11, weight: .medium))
                            }.foregroundStyle(TallyBookTheme.forest)
                        }.buttonStyle(.plain).help("Copies a prompt you can paste into an agent connected to Tally Book over MCP")
                        Text("Copying this request stays on this Mac. An agent you connect over MCP can look the address up and record the figure with its source.")
                            .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(2)
                    }
                } else {
                    HStack(spacing: 15) { Field(title: "Symbol") { TextField("VTI", text: $symbol).disabled(holding != nil) }; Field(title: "Asset class") { assetClassPicker } }
                    Field(title: "Name") { TextField("Total stock market", text: $name) }
                    HStack(spacing: 15) { Field(title: "Quantity") { TextField("0", text: $quantity) }; Field(title: "Price per unit") { TextField("0.00", text: $price) } }
                    HStack(spacing: 15) { Field(title: "Total cost basis · optional") { TextField("Unknown", text: $basis) }; Field(title: "Valuation date") { DatePicker("", selection: $date, displayedComponents: .date).labelsHidden() } }
                    if let q = tallyDecimal(quantity), let p = tallyDecimal(price) { HStack { Text("Market value").font(.system(size: 13)); Spacer(); AmountText(amount: q * p, size: 25, currency: currency) }.padding(18).background(TallyBookTheme.mint.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)) }
                    Text("A new dated snapshot replaces the prior position anchor for this symbol. Investment cash stays separate.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                }
            }
        }.onAppear { environmentID=model.activeEnvironment?.id ?? ""; accountID=holding?.accountID ?? model.state?.accounts.first { $0.kind.isInvestment && $0.valuationMode == .holdings && !$0.isArchived }?.id ?? ""; if let h = holding { symbol=h.symbol; name=h.name; assetClass=h.assetClass; quantity=Money.exactString(h.quantity); price=Money.exactString(h.price); basis=h.costBasis.map(Money.exactString) ?? ""; date=tallyDate(h.priceDate) } }
    }
    private var assetClassPicker: some View {
        Picker("Class", selection: $assetClass) { ForEach(classes, id: \.self) { Text($0) } }.labelsHidden().onChange(of: assetClass) { _, new in
            if new == "Real estate" { quantity = "1"; if symbol.isEmpty { symbol = propertySymbol } }
        }
    }
    /// Tally Book never leaves the Mac, so a Zestimate has to come back through an agent that can browse.
    /// Hand the user a ready-made request instead of pretending the app can fetch it.
    private func copyValuationRequest() {
        let address = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = address.isEmpty ? "my property" : address
        let accountName = model.state?.accounts.first { $0.id == accountID }?.name ?? "the property account"
        let prompt = """
        Look up the current Zillow Zestimate for \(place). Then record it in Tally Book on the \(accountName) account with record_valuation: pass value, as_of set to the estimate date, and source "Zillow Zestimate". Call list_accounts first to get that account's revision for expected_revision.
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        copiedRequest = true
        Task { try? await Task.sleep(nanoseconds: 2_500_000_000); copiedRequest = false }
    }

    private var canSave: Bool {
        guard model.state?.accounts.contains(where: { $0.id == accountID && $0.kind.isInvestment && $0.valuationMode == .holdings }) == true else { return false }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard (tallyDecimal(price) ?? -1) >= 0 else { return false }
        guard basis.isEmpty || (tallyDecimal(basis) ?? -1) >= 0 else { return false }
        return isProperty || !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (tallyDecimal(quantity) ?? -1) >= 0
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this holding in its original environment."; return }
        guard let typed = tallyDecimal(price) else { return }
        let q = isProperty ? Decimal(1) : (tallyDecimal(quantity) ?? 0)
        let p = typed
        let ticker = isProperty ? (holding?.symbol ?? propertySymbol) : symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        model.mutate(label: isProperty ? "Recorded \(name) at \(tallyMoney(p, currency: currency, decimals: 2)) on \(tallyISODate(date))" : "Updated holding \(ticker)") { state in
            try PositionIdentity.validate(original: holding, account: accountID, symbol: ticker, property: isProperty, state: state)
            if let original = holding {
                guard let current = FinanceEngine.currentHoldings(state).first(where: { $0.accountID == original.accountID && $0.symbol == original.symbol }), current == original else { throw FinanceError.invalid("This holding changed while you were editing. Reopen it to review the latest version.") }
            }
            guard state.accounts.contains(where:{$0.id==accountID && $0.kind.isInvestment && $0.valuationMode == .holdings}) else{throw FinanceError.invalid("Configure this account as Investment cash + holdings with opening cash only before adding positions.")}
            var h = Holding(accountID: accountID, symbol: ticker, name: name, assetClass: assetClass, quantity: q, price: p, priceDate: tallyISODate(date), costBasis: tallyDecimal(basis))
            h.revision = (state.holdings.filter { $0.accountID == accountID && $0.symbol == h.symbol && $0.snapshotDate == h.snapshotDate }.map(\.revision).max() ?? 0) + 1
            state.holdings.append(h)
            if let i = state.accounts.firstIndex(where: { $0.id == accountID }) { state.accounts[i].valuationMode = .holdings }
        }
        if model.error == nil { dismiss() }
    }
}

enum PositionIdentity {
    static func validate(original: Holding?, account: String, symbol: String, property: Bool, state: FinanceState) throws {
        if let original {
            guard original.accountID == account, original.symbol.uppercased() == symbol.uppercased(),
                  (original.assetClass == "Real estate") == property else {
                throw FinanceError.invalid("Add a separate holding for a different position.")
            }
        } else if state.holdings.contains(where: { $0.accountID == account && $0.symbol.uppercased() == symbol.uppercased() })
                    || FinanceEngine.currentHoldings(state, accountID: account).contains(where: { $0.symbol.uppercased() == symbol.uppercased() }) {
            throw FinanceError.invalid(property ? "This property identifier is in use. Edit the existing property or start the name with a unique label." : "This symbol already exists in this account. Edit its position instead.")
        }
    }
}
