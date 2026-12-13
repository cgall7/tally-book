import SwiftUI
import FinanceCore

struct GoalsView: View {
    @EnvironmentObject var model: AppModel
    @State private var editing: Goal?
    @State private var add = false
    var body: some View {
        if let state = model.state {
            ScrollView {
                VStack(alignment: .leading, spacing: 27) {
                    HStack(alignment: .top) {
                        PageHeading(title: "Savings goals", subtitle: "Progress at your current monthly contributions.")
                        Spacer()
                        if !state.goals.isEmpty { Button { add = true } label: { Label("New goal", systemImage: "plus") }.buttonStyle(TallyBookButtonStyle(prominent: true)) }
                    }
                    if !state.goals.isEmpty {
                    let fundingRates = Set(state.goals.flatMap { FinanceEngine.missingGoalCurrencies($0, in: state) })
                    let availableRates = FinanceEngine.missingAvailableCurrencies(state)
                    let missing = fundingRates.union(availableRates)
                    if !missing.isEmpty {
                        Button { model.openSettings(.currency) } label: {
                            Label("Missing \(missing.sorted().joined(separator: ", ")) rates · Open Currency & valuation", systemImage: "exclamationmark.triangle")
                        }.buttonStyle(.link)
                    }
                    HStack(spacing: 30) {
                        goalMetric("SET ASIDE", value: fundingRates.isEmpty ? state.goals.reduce(Decimal(0)) { $0 + FinanceEngine.goalProjection($1, in: state).funded } : nil, currency: state.currency)
                        Divider().frame(height: 45)
                        goalMetric("PLANNED EACH MONTH", value: state.goals.reduce(Decimal(0)) { $0 + $1.monthlyContribution }, currency: state.currency)
                        Divider().frame(height: 45)
                        goalMetric("AVAILABLE FOR GOALS", value: availableRates.isEmpty ? FinanceEngine.availableForGoals(state) : nil, currency: state.currency)
                    }.padding(.vertical, 17)
                    } else { EmptyState(icon: "flag", title: "No goals yet", detail: "Choose a target and date to see how much to set aside each month. You can link savings later.", action: "Create your first goal", perform: { add = true }).frame(height: 330) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 22)], spacing: 22) {
                        ForEach(state.goals.sorted { $0.priority < $1.priority }) { goal in
                            let projection = FinanceEngine.goalProjection(goal, in: state)
                            let missing = FinanceEngine.missingGoalCurrencies(goal, in: state)
                            Button { editing=goal } label: { goalCard(goal,state:state).contentShape(Rectangle()) }
                                .buttonStyle(.plain)
                                .accessibilityElement(children:.ignore)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityLabel(goal.name)
                                .accessibilityValue(missing.isEmpty ? "\(tallyMoney(projection.funded,currency:state.currency)) funded of \(tallyMoney(goal.targetAmount,currency:state.currency)); \(Int(projection.progress*100)) percent; target \(tallyMonthLabel(goal.targetDate))." : "Funding unknown. Missing \(missing.sorted().joined(separator: ", ")) rates.")
                                .accessibilityHint("Edit this goal and explore its plan.")
                        }
                    }
                    HStack(alignment: .top, spacing: 12) { Image(systemName: "info.circle"); Text("Earmarking money reserves it for a purpose; it doesn't move it or increase your net worth. Retirement, education, and other restricted funds are included only when you explicitly choose them.").lineSpacing(4) }.font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).padding(.top, 8)
                }.padding(32)
            }.sheet(item: $editing) { GoalEditor(goal: $0) }.sheet(isPresented: $add) { GoalEditor(goal: nil) }
        }
    }
    private func goalMetric(_ title: String, value: Decimal?, currency: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: title)
            if let value { AmountText(amount: value, size: 28, weight: .medium, currency: currency) }
            else { Text("—").font(.title).accessibilityLabel("Missing exchange rate") }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func goalCard(_ goal: Goal, state: FinanceState) -> some View {
        let missing = FinanceEngine.missingGoalCurrencies(goal, in: state)
        if missing.isEmpty { completeCard(goal, state: state) }
        else {
            TallyBookCard {
                VStack(alignment: .leading, spacing: 16) {
                    Text(goal.name).font(.system(size: 22, weight: .medium, design: .serif))
                    Text("Target \(tallyMoney(goal.targetAmount, currency: state.currency, decimals: 2)) by \(tallyMonthLabel(goal.targetDate))")
                    Text("Add \(missing.sorted().joined(separator: ", ")) rates to calculate progress and the monthly amount needed.")
                        .foregroundStyle(TallyBookTheme.secondary)
                    Label("View plan", systemImage: "arrow.right").font(.callout)
                }
            }
        }
    }
    private func completeCard(_ goal: Goal, state: FinanceState) -> some View {
        let p = FinanceEngine.goalProjection(goal, in: state)
        return TallyBookCard {
            VStack(alignment: .leading, spacing: 20) {
                HStack { Image(systemName: goal.kind.symbol).font(.system(size: 24, weight: .light)).foregroundStyle(TallyBookTheme.forest).frame(width: 55, height: 55).background(goal.kind == .house ? TallyBookTheme.mint : TallyBookTheme.raised, in: RoundedRectangle(cornerRadius: 17)); Spacer(); Pill(text: p.shortfall <= 0 ? "On track" : "Behind target", color: p.shortfall <= 0 ? TallyBookTheme.forest : TallyBookTheme.ochre, icon: p.shortfall <= 0 ? "checkmark" : nil) }
                VStack(alignment: .leading, spacing: 6) { Text(goal.name).font(.system(size: 22, weight: .medium, design: .serif)); Text(goal.beneficiary.isEmpty ? "By \(tallyMonthLabel(goal.targetDate))" : "For \(goal.beneficiary) · \(tallyMonthLabel(goal.targetDate))").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary) }
                HStack(alignment: .firstTextBaseline, spacing: 5) { AmountText(amount: p.funded, size: 29, currency: state.currency); Text("of \(tallyMoney(goal.targetAmount, currency: state.currency))").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary) }
                VStack(spacing: 8) { ProgressView(value: min(1, max(0, p.progress))).tint(TallyBookTheme.chart); HStack { Text("\(Int(p.progress * 100))% funded"); Spacer(); Text("\(p.monthsRemaining) months to go") }.font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary) }
                Divider().overlay(TallyBookTheme.line)
                HStack { VStack(alignment: .leading, spacing: 5) { Eyebrow(text: "Monthly plan"); Text("\(tallyMoney(goal.monthlyContribution, currency: state.currency)) / mo").font(.system(size: 14, weight: .medium)) }; Spacer(); VStack(alignment: .trailing, spacing: 5) { Eyebrow(text: p.monthsRemaining == 0 ? "Needed by target" : "Needed for target"); Text(tallyMoney(p.monthlyRequired, currency: state.currency, decimals: 2) + (p.monthsRemaining == 0 ? "" : " / mo")).font(.system(size: 14, weight: .medium)).foregroundStyle(TallyBookTheme.forest) } }
                HStack { Text("View plan"); Spacer(); Image(systemName: "arrow.right") }.font(.system(size: 11, weight: .semibold))
            }
        }
    }
}

struct GoalEditor: View {
    let goal: Goal?
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var draftID = UUID().uuidString
    @State private var environmentID = ""
    @State private var name = ""
    @State private var kind = GoalKind.custom
    @State private var target = ""
    @State private var date = BookDate.adding(3, .year, to: FinanceDate.today)
    @State private var contribution = "0"
    @State private var beneficiary = ""
    @State private var growth = "0"
    @State private var inflation = "0"
    @State private var allocations: [String: String] = [:]
    @State private var showOtherAccounts = false
    @State private var showAllocations = false
    @FocusState private var nameFocused: Bool
    @FocusState private var amountFocused: Bool
    @State private var purchase = ""
    @State private var down = "20"
    @State private var closing = "0"
    @State private var moving = "0"
    @State private var reserves = "0"
    @State private var rate = "0"
    @State private var years = 30
    @State private var tax = "0"
    @State private var insurance = "0"
    @State private var hoa = "0"
    private var house: HousePlan { HousePlan(purchasePrice: tallyDecimal(purchase) ?? 0, downPaymentPercent: tallyDecimal(down) ?? 0, closingCosts: tallyDecimal(closing) ?? 0, movingCosts: tallyDecimal(moving) ?? 0, reserves: tallyDecimal(reserves) ?? 0, mortgageRate: tallyDecimal(rate) ?? 0, mortgageYears: years, annualTax: tallyDecimal(tax) ?? 0, annualInsurance: tallyDecimal(insurance) ?? 0, monthlyHOA: tallyDecimal(hoa) ?? 0) }
    private var draft: Goal {
        Goal(id: goal?.id ?? draftID, name: name, kind: kind, targetAmount: kind == .house ? house.cashTarget : tallyDecimal(target) ?? 0, targetDate: date, monthlyContribution: tallyDecimal(contribution) ?? 0, beneficiary: beneficiary, priority: goal?.priority ?? 1, annualGrowthRate: tallyDecimal(growth) ?? 0, inflationRate: tallyDecimal(inflation) ?? 0, allocations: allocations.compactMap { id, value in guard let amount = tallyDecimal(value), amount > 0 else { return nil }; return GoalAllocation(accountID: id, amount: amount) }, eligibleAccountIDs: showOtherAccounts ? allocations.filter { (tallyDecimal($0.value) ?? 0) > 0 }.map(\.key) : [], housePlan: kind == .house ? house : nil, revision: (goal?.revision ?? 0) + 1)
    }
    private var valid: Bool { (kind != .house || [purchase, down, closing, moving, reserves, rate, tax, insurance, hoa].allSatisfy { tallyDecimal($0) != nil }) && !name.isEmpty && draft.targetAmount > 0 && tallyDecimal(contribution) != nil && tallyDecimal(growth) != nil && tallyDecimal(inflation) != nil && allocations.values.allSatisfy { $0.isEmpty || (tallyDecimal($0) ?? -1) >= 0 } }
    private var currency: String { model.state?.currency ?? "USD" }

    var body: some View {
        EditorFrame(title: goal == nil ? "New goal" : "Edit goal", subtitle: model.activeEnvironment?.name ?? "", saveTitle: "Save goal", canSave: valid, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 16) {
                Field(title: "Goal type") {
                    Picker("Goal type", selection: $kind) {
                        Text("Savings").tag(GoalKind.custom)
                        Text("Home purchase").tag(GoalKind.house)
                        Text("Education").tag(GoalKind.education)
                        Text("Emergency").tag(GoalKind.emergency)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Field(title: "Name") {
                    TextField(kind == .house ? "e.g. First home" : "What are you saving for?", text: $name)
                        .focused($nameFocused)
                }
                HStack(alignment: .center, spacing: 16) {
                    Field(title: (kind == .house ? "Purchase price" : "Savings target") + " · " + currency) {
                        TextField("0.00", text: kind == .house ? $purchase : $target)
                            .font(.system(size: 23, weight: .medium)).monospacedDigit()
                            .focused($amountFocused)
                    }
                    Field(title: "Target date") {
                        TallyDateField(title: "Target date", value: $date, use: .goal,
                                       bounds: BookDate.supported.lowerBound...FinanceDate.endOfMonth(BookDate.month(FinanceDate.today, shiftedBy: 1200)))
                    }
                }.padding(14).background(TallyBookTheme.mint.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                if kind == .house { houseFields }
                Field(title: "Monthly contribution · " + currency) {
                    TextField("0.00", text: $contribution).monospacedDigit()
                }
                if let state = model.state, draft.targetAmount > 0 {
                    let missing = FinanceEngine.missingGoalCurrencies(draft, in: state)
                    if missing.isEmpty { projection(in: state) }
                    else {
                        Label("Add \(missing.sorted().joined(separator: ", ")) rates in Settings → Planning to calculate the monthly contribution.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(TallyBookTheme.coral)
                    }
                }
                if kind == .education {
                    Field(title: "Beneficiary · optional") { TextField("Name", text: $beneficiary) }
                } else if kind != .house {
                    DisclosureGroup(beneficiary.isEmpty ? "Add a beneficiary" : "Beneficiary · " + beneficiary) {
                        TextField("Beneficiary name", text: $beneficiary).textFieldStyle(.roundedBorder)
                    }
                }
                Divider()
                DisclosureGroup(isExpanded: $showAllocations) {
                    allocationFields.padding(.top, 8)
                } label: {
                    HStack {
                        Text("Money set aside")
                        Spacer()
                        let count = draft.allocations.count
                        Text(count == 0 ? "None" : "\(count) \(count == 1 ? "account" : "accounts")")
                            .foregroundStyle(TallyBookTheme.secondary)
                    }
                }
                DisclosureGroup("Projection assumptions") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 14) {
                            Field(title: "Annual growth · %") { TextField("0", text: $growth) }
                            Field(title: "Annual inflation · %") { TextField("0", text: $inflation) }
                        }
                        Text("Contributions are added at month end. Growth and inflation are annual estimates.").font(.caption)
                    }.padding(.top, 8)
                }
            }
        }
        .onAppear {
            load()
            groupTargetAmounts()
            nameFocused = goal == nil
        }
        .onChange(of: amountFocused) { _, focused in
            if !focused { groupTargetAmounts() }
        }
    }

    private func groupTargetAmounts() {
        // Match the comma grouping and decimal point accepted by tallyDecimal.
        let format = Decimal.FormatStyle.number.locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(0...18))
        if let value = tallyDecimal(target) { target = value.formatted(format) }
        if let value = tallyDecimal(purchase) { purchase = value.formatted(format) }
    }

    private func projection(in state: FinanceState) -> some View {
        let estimate = FinanceEngine.goalProjection(draft, in: previewState(state))
        let due = estimate.monthsRemaining == 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(due ? "Needed by target date" : "Needed each month").font(.callout)
                Spacer()
                Text(tallyMoney(estimate.monthlyRequired, currency: state.currency, decimals: 2))
                    .font(.system(size: 18, weight: .semibold)).monospacedDigit()
            }
            if !due && tallyDecimal(contribution) != estimate.monthlyRequired {
                Button("Use this contribution") { contribution = Money.exactString(estimate.monthlyRequired) }
                    .buttonStyle(.link)
            }
            Text("Projected by \(tallyMonthLabel(draft.targetDate)) · \(tallyMoney(estimate.projectedAmount, currency: currency, decimals: 2))")
                .font(.callout)
            if estimate.shortfall > 0 {
                Text("\(tallyMoney(estimate.shortfall, currency: currency, decimals: 2)) short at the current contribution.")
                    .font(.caption)
            }
            ForEach(estimate.warnings, id: \.self) { Text($0).font(.caption) }
        }
        .foregroundStyle(TallyBookTheme.ink)
        .padding(12).background(TallyBookTheme.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private var allocationFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reserve money already in an account for this goal.").font(.caption)
            ForEach(model.state?.accounts.filter { !$0.isArchived && !$0.kind.isLiability && (showOtherAccounts || $0.kind.isLiquid || (kind == .education && $0.kind == .education)) } ?? []) { account in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(account.name).font(.callout.weight(.medium))
                        if let state = model.state {
                            Text("Balance · \(tallyMoney(FinanceEngine.balance(account, in: state), currency: account.currency, decimals: 2))")
                                .font(.caption).foregroundStyle(TallyBookTheme.secondary)
                        }
                    }
                    Spacer()
                    TextField("0", text: Binding(get: { allocations[account.id] ?? "" }, set: { allocations[account.id] = $0 }))
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 105)
                        .accessibilityLabel("Amount set aside from " + account.name)
                }
                if let input = allocations[account.id], !input.isEmpty, (tallyDecimal(input) ?? -1) < 0 {
                    Text("Set aside zero or more. " + amountExample).font(.caption).foregroundStyle(TallyBookTheme.coral)
                }
            }
            Toggle("Include other asset accounts", isOn: $showOtherAccounts)
            if showOtherAccounts {
                Text("Only allocate restricted or illiquid assets if they are appropriate for this goal.")
                    .font(.caption).foregroundStyle(TallyBookTheme.ochre)
            }
        }
    }
    private var houseFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            if purchase.isEmpty, let prior = tallyDecimal(target), prior > 0 {
                Button("Use \(tallyMoney(prior, currency: currency, decimals: 2)) as the purchase price") {
                    purchase = target
                }.buttonStyle(.link)
            }
            Field(title: "Down payment · %") { TextField("20", text: $down) }
            DisclosureGroup("Closing costs, moving and reserves") {
                HStack(alignment: .top, spacing: 12) {
                    Field(title: "Closing costs") { TextField("0", text: $closing) }
                    Field(title: "Moving costs") { TextField("0", text: $moving) }
                    Field(title: "Cash reserves") { TextField("0", text: $reserves) }
                }.padding(.top, 8)
            }
            HStack {
                Text("Cash to save for purchase")
                Spacer()
                AmountText(amount: house.cashTarget, size: 18, currency: currency)
            }
            DisclosureGroup("Estimate the mortgage") {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 15) { Field(title: "Interest rate · %") { TextField("0", text: $rate) }; Field(title: "Term") { Picker("Years", selection: $years) { Text("15 years").tag(15); Text("20 years").tag(20); Text("30 years").tag(30) }.labelsHidden() } }
                    HStack(spacing: 15) { Field(title: "Annual property tax") { TextField("0", text: $tax) }; Field(title: "Annual insurance") { TextField("0", text: $insurance) } }
                    Field(title: "Monthly HOA / other") { TextField("0", text: $hoa) }
                    let payment = FinanceEngine.mortgagePayment(principal: house.mortgagePrincipal, annualRate: house.mortgageRate, years: house.mortgageYears) + house.annualTax / 12 + house.annualInsurance / 12 + house.monthlyHOA
                    HStack { Text("Estimated monthly housing cost").font(.system(size: 11)); Spacer(); AmountText(amount: payment, size: 18, currency: currency) }
                    Text("Using the assumptions above. Add any mortgage insurance and maintenance costs to your monthly budget.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                }.padding(.top, 12)
            }.font(.system(size: 12))
        }
    }
    private func previewState(_ state: FinanceState) -> FinanceState { var s = state; s.goals.removeAll { $0.id == draft.id }; s.goals.append(draft); return s }
    private func load() {
        environmentID = model.activeEnvironment?.id ?? ""
        if let g = goal { name=g.name; kind=g.kind; target=Money.exactString(g.targetAmount); date=g.targetDate; contribution=Money.exactString(g.monthlyContribution); beneficiary=g.beneficiary; growth=Money.exactString(g.annualGrowthRate); inflation=Money.exactString(g.inflationRate); allocations=Dictionary(uniqueKeysWithValues: g.allocations.map { ($0.accountID, Money.exactString($0.amount)) }); showOtherAccounts = !g.eligibleAccountIDs.isEmpty
            if let h = g.housePlan { purchase=Money.exactString(h.purchasePrice); down=Money.exactString(h.downPaymentPercent); closing=Money.exactString(h.closingCosts); moving=Money.exactString(h.movingCosts); reserves=Money.exactString(h.reserves); rate=Money.exactString(h.mortgageRate); years=h.mortgageYears; tax=Money.exactString(h.annualTax); insurance=Money.exactString(h.annualInsurance); hoa=Money.exactString(h.monthlyHOA) }
        }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this goal in its original environment."; return }
        guard valid else { return }
        let value = draft
        model.mutate(label: goal == nil ? "Created goal" : "Updated goal") { state in
            if let original = goal {
                guard let current = state.goals.first(where: { $0.id == original.id }), current.revision == original.revision else { throw FinanceError.invalid("This goal changed while you were editing. Reopen it to review the latest version.") }
            }
            if let i = state.goals.firstIndex(where: { $0.id == value.id }) { state.goals[i]=value } else { state.goals.append(value) } }
        if model.error == nil { dismiss() }
    }
}
