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
                        VStack(alignment: .leading, spacing: 9) { Eyebrow(text: "A life well planned"); Text("What are you building toward?").font(.system(size: 31, weight: .medium, design: .serif)).tracking(-0.7); Text("Give your money a purpose. Make room for your family's next chapter.").font(.system(size: 13)).foregroundStyle(HearthTheme.secondary) }
                        Spacer()
                        Button { add = true } label: { Label("New goal", systemImage: "plus") }.buttonStyle(HearthButtonStyle(prominent: true)).padding(.top, 20)
                    }
                    HStack(spacing: 30) {
                        goalMetric("EARMARKED FOR YOUR FUTURE", value: state.goals.reduce(Decimal(0)) { $0 + FinanceEngine.goalProjection($1, in: state).funded })
                        Divider().frame(height: 45)
                        goalMetric("PLANNED EACH MONTH", value: state.goals.reduce(Decimal(0)) { $0 + $1.monthlyContribution })
                        Divider().frame(height: 45)
                        goalMetric("UNRESERVED LIQUID FUNDS", value: FinanceEngine.availableForGoals(state))
                    }.padding(.vertical, 17)
                    if state.goals.isEmpty { EmptyState(icon: "flag", title: "Your next chapter starts here.", detail: "A home with more room. A head start for your children. A little more peace of mind. What matters to you?", action: "Create your first goal", perform: { add = true }).frame(height: 330) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 22)], spacing: 22) {
                        ForEach(state.goals.sorted { $0.priority < $1.priority }) { goal in
                            let projection=FinanceEngine.goalProjection(goal,in:state)
                            Button { editing=goal } label: { goalCard(goal,state:state).contentShape(Rectangle()) }
                                .buttonStyle(.plain)
                                .accessibilityElement(children:.ignore)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityLabel(goal.name)
                                .accessibilityValue("\(hearthMoney(projection.funded,currency:state.currency)) funded of \(hearthMoney(goal.targetAmount,currency:state.currency)); \(Int(projection.progress*100)) percent; target \(hearthMonthLabel(goal.targetDate)).")
                                .accessibilityHint("Edit this goal and explore its plan.")
                        }
                    }
                    HStack(alignment: .top, spacing: 12) { Image(systemName: "info.circle"); Text("Earmarking money reserves it for a purpose; it doesn't move it or increase your net worth. Retirement, education, and other restricted funds are included only when you explicitly choose them.").lineSpacing(4) }.font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).padding(.top, 8)
                }.padding(32)
            }.sheet(item: $editing) { GoalEditor(goal: $0) }.sheet(isPresented: $add) { GoalEditor(goal: nil) }
        }
    }
    private func goalMetric(_ title: String, value: Decimal) -> some View { VStack(alignment: .leading, spacing: 10) { Eyebrow(text: title); AmountText(amount: value, size: 28, weight: .medium) }.frame(maxWidth: .infinity, alignment: .leading) }
    private func goalCard(_ goal: Goal, state: FinanceState) -> some View {
        let p = FinanceEngine.goalProjection(goal, in: state)
        return HearthCard {
            VStack(alignment: .leading, spacing: 20) {
                HStack { Image(systemName: goal.kind.symbol).font(.system(size: 24, weight: .light)).foregroundStyle(HearthTheme.forest).frame(width: 55, height: 55).background(goal.kind == .house ? HearthTheme.mint : HearthTheme.raised, in: RoundedRectangle(cornerRadius: 17)); Spacer(); Pill(text: p.shortfall <= 0 ? "On track" : "Building momentum", color: p.shortfall <= 0 ? HearthTheme.forest : HearthTheme.ochre, icon: p.shortfall <= 0 ? "checkmark" : nil) }
                VStack(alignment: .leading, spacing: 6) { Text(goal.name).font(.system(size: 22, weight: .medium, design: goal.kind == .house ? .serif : .default)); Text(goal.beneficiary.isEmpty ? "By \(hearthMonthLabel(goal.targetDate))" : "For \(goal.beneficiary) · \(hearthMonthLabel(goal.targetDate))").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary) }
                HStack(alignment: .firstTextBaseline, spacing: 5) { AmountText(amount: p.funded, size: 29); Text("of \(hearthMoney(goal.targetAmount))").font(.system(size: 12)).foregroundStyle(HearthTheme.secondary) }
                VStack(spacing: 8) { ProgressView(value: min(1, max(0, p.progress))).tint(HearthTheme.chart); HStack { Text("\(Int(p.progress * 100))% funded"); Spacer(); Text("\(p.monthsRemaining) months to go") }.font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) }
                Divider().overlay(HearthTheme.line)
                HStack { VStack(alignment: .leading, spacing: 5) { Eyebrow(text: "Monthly plan"); Text("\(hearthMoney(goal.monthlyContribution)) / mo").font(.system(size: 14, weight: .medium)) }; Spacer(); VStack(alignment: .trailing, spacing: 5) { Eyebrow(text: "Needed for target"); Text("\(hearthMoney(p.monthlyRequired)) / mo").font(.system(size: 14, weight: .medium)).foregroundStyle(HearthTheme.forest) } }
                HStack { Text("Explore the plan"); Spacer(); Image(systemName: "arrow.right") }.font(.system(size: 11, weight: .semibold))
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
    @State private var date = Calendar.current.date(byAdding: .year, value: 3, to: Date()) ?? Date()
    @State private var contribution = "0"
    @State private var beneficiary = ""
    @State private var growth = "0"
    @State private var inflation = "0"
    @State private var allocations: [String: String] = [:]
    @State private var showOtherAccounts = false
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
    private var house: HousePlan { HousePlan(purchasePrice: hearthDecimal(purchase) ?? 0, downPaymentPercent: hearthDecimal(down) ?? 0, closingCosts: hearthDecimal(closing) ?? 0, movingCosts: hearthDecimal(moving) ?? 0, reserves: hearthDecimal(reserves) ?? 0, mortgageRate: hearthDecimal(rate) ?? 0, mortgageYears: years, annualTax: hearthDecimal(tax) ?? 0, annualInsurance: hearthDecimal(insurance) ?? 0, monthlyHOA: hearthDecimal(hoa) ?? 0) }
    private var draft: Goal {
        Goal(id: goal?.id ?? draftID, name: name, kind: kind, targetAmount: kind == .house ? house.cashTarget : hearthDecimal(target) ?? 0, targetDate: hearthISODate(date), monthlyContribution: hearthDecimal(contribution) ?? 0, beneficiary: beneficiary, priority: goal?.priority ?? 1, annualGrowthRate: hearthDecimal(growth) ?? 0, inflationRate: hearthDecimal(inflation) ?? 0, allocations: allocations.compactMap { id, value in guard let amount = hearthDecimal(value), amount > 0 else { return nil }; return GoalAllocation(accountID: id, amount: amount) }, eligibleAccountIDs: showOtherAccounts ? allocations.filter { (hearthDecimal($0.value) ?? 0) > 0 }.map(\.key) : [], housePlan: kind == .house ? house : nil, revision: (goal?.revision ?? 0) + 1)
    }
    private var valid: Bool { (kind != .house || [purchase, down, closing, moving, reserves, rate, tax, insurance, hoa].allSatisfy { hearthDecimal($0) != nil }) && !name.isEmpty && draft.targetAmount > 0 && hearthDecimal(contribution) != nil && hearthDecimal(growth) != nil && hearthDecimal(inflation) != nil && allocations.values.allSatisfy { $0.isEmpty || hearthDecimal($0) != nil } }
    var body: some View {
        EditorFrame(title: goal == nil ? "Give your future a name" : "Shape the next chapter", subtitle: model.activeEnvironment?.name ?? "", saveTitle: "Save goal", canSave: valid, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 20) {
                Field(title: "Goal name") { TextField("Our dream home", text: $name) }
                Picker("Goal type", selection: $kind) { Text("Home").tag(GoalKind.house); Text("Education").tag(GoalKind.education); Text("Emergency").tag(GoalKind.emergency); Text("Something else").tag(GoalKind.custom) }.pickerStyle(.segmented)
                if kind == .house { houseFields }
                else { HStack(spacing: 15) { Field(title: "Target amount") { TextField("0", text: $target) }; Field(title: "For whom? · optional") { TextField("Beneficiary", text: $beneficiary) } } }
                HStack(spacing: 15) { Field(title: "Target date") { DatePicker("", selection: $date, displayedComponents: .date).labelsHidden() }; Field(title: "Planned monthly contribution") { TextField("0", text: $contribution) } }
                DisclosureGroup("Projection assumptions") {
                    VStack(alignment: .leading, spacing: 13) {
                        HStack(spacing: 15) { Field(title: "Annual growth · %") { TextField("0", text: $growth) }; Field(title: "Annual inflation · %") { TextField("0", text: $inflation) } }
                        Text("Zero growth is the baseline. Contributions are added at month end. Projections are estimates, not guaranteed outcomes.").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
                    }.padding(.top, 10)
                }.font(.system(size: 12))
                Divider()
                SectionHeading(title: "Money already set aside", subtitle: "Reserve existing funds without moving them.")
                ForEach(model.state?.accounts.filter { !$0.isArchived && !$0.kind.isLiability && (showOtherAccounts || $0.kind.isLiquid || (kind == .education && $0.kind == .education)) } ?? []) { account in
                    HStack { VStack(alignment: .leading, spacing: 4) { Text(account.name).font(.system(size: 12)); if let state = model.state { Text("Balance: \(hearthMoney(FinanceEngine.balance(account, in: state), currency: account.currency))").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) } }; Spacer(); TextField("0", text: Binding(get: { allocations[account.id] ?? "" }, set: { allocations[account.id] = $0 })).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 120) }
                }
                Toggle("Explicitly include other asset accounts", isOn: $showOtherAccounts).font(.system(size: 11))
                if showOtherAccounts { Text("Only allocate restricted or illiquid assets if they are appropriate for this specific goal.").font(.system(size: 10)).foregroundStyle(HearthTheme.coral) }
                if let state = model.state, draft.targetAmount > 0 {
                    let preview = previewState(state)
                    let p = FinanceEngine.goalProjection(draft, in: preview)
                    VStack(alignment: .leading, spacing: 13) {
                        Eyebrow(text: "Your plan, recalculated")
                        HStack { VStack(alignment: .leading, spacing: 5) { Text("Required each month").font(.system(size: 11)); AmountText(amount: p.monthlyRequired, size: 26) }; Spacer(); VStack(alignment: .trailing, spacing: 5) { Text("Projected at target date").font(.system(size: 11)); AmountText(amount: p.projectedAmount, size: 22) } }
                        if p.shortfall > 0 { Text("\(hearthMoney(p.shortfall)) projected gap at your current contribution.").font(.system(size: 11)).foregroundStyle(HearthTheme.coral) }
                        ForEach(p.warnings, id: \.self) { Text($0).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary) }
                    }.padding(19).background(HearthTheme.mint.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
                }
            }
        }.onAppear(perform: load)
    }
    private var houseFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 15) { Field(title: "Purchase price") { TextField("0", text: $purchase) }; Field(title: "Down payment · %") { TextField("20", text: $down) } }
            HStack(spacing: 15) { Field(title: "Closing costs") { TextField("0", text: $closing) }; Field(title: "Moving costs") { TextField("0", text: $moving) }; Field(title: "Cash reserves") { TextField("0", text: $reserves) } }
            HStack { Text("Total cash target").font(.system(size: 12, weight: .medium)); Spacer(); AmountText(amount: house.cashTarget, size: 22) }
            DisclosureGroup("Estimate the mortgage") {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 15) { Field(title: "Interest rate · %") { TextField("0", text: $rate) }; Field(title: "Term") { Picker("Years", selection: $years) { Text("15 years").tag(15); Text("20 years").tag(20); Text("30 years").tag(30) }.labelsHidden() } }
                    HStack(spacing: 15) { Field(title: "Annual property tax") { TextField("0", text: $tax) }; Field(title: "Annual insurance") { TextField("0", text: $insurance) } }
                    Field(title: "Monthly HOA / other") { TextField("0", text: $hoa) }
                    let payment = FinanceEngine.mortgagePayment(principal: house.mortgagePrincipal, annualRate: house.mortgageRate, years: house.mortgageYears) + house.annualTax / 12 + house.annualInsurance / 12 + house.monthlyHOA
                    HStack { Text("Estimated monthly housing cost").font(.system(size: 11)); Spacer(); AmountText(amount: payment, size: 18) }
                    Text("Using the assumptions above. Add any mortgage insurance and maintenance costs to your monthly budget.").font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
                }.padding(.top, 12)
            }.font(.system(size: 12))
        }
    }
    private func previewState(_ state: FinanceState) -> FinanceState { var s = state; s.goals.removeAll { $0.id == draft.id }; s.goals.append(draft); return s }
    private func load() {
        environmentID = model.activeEnvironment?.id ?? ""
        if let g = goal { name=g.name; kind=g.kind; target=Money.exactString(g.targetAmount); date=hearthDate(g.targetDate); contribution=Money.exactString(g.monthlyContribution); beneficiary=g.beneficiary; growth=Money.exactString(g.annualGrowthRate); inflation=Money.exactString(g.inflationRate); allocations=Dictionary(uniqueKeysWithValues: g.allocations.map { ($0.accountID, Money.exactString($0.amount)) }); showOtherAccounts = !g.eligibleAccountIDs.isEmpty
            if let h = g.housePlan { purchase=Money.exactString(h.purchasePrice); down=Money.exactString(h.downPaymentPercent); closing=Money.exactString(h.closingCosts); moving=Money.exactString(h.movingCosts); reserves=Money.exactString(h.reserves); rate=Money.exactString(h.mortgageRate); years=h.mortgageYears; tax=Money.exactString(h.annualTax); insurance=Money.exactString(h.annualInsurance); hoa=Money.exactString(h.monthlyHOA) }
        }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error = "Reopen this goal in its original environment."; return }
        let value = draft
        model.mutate(label: goal == nil ? "Created goal" : "Updated goal") { state in
            if let original = goal {
                guard let current = state.goals.first(where: { $0.id == original.id }), current.revision == original.revision else { throw FinanceError.invalid("This goal changed while you were editing. Reopen it to review the latest version.") }
            }
            if let i = state.goals.firstIndex(where: { $0.id == value.id }) { state.goals[i]=value } else { state.goals.append(value) } }
        if model.error == nil { dismiss() }
    }
}
