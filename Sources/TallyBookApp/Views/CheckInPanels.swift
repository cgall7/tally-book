import FinanceCore
import SwiftUI

// These sheets are shared by the native Mac and phone targets. Each receives
// the snapshot the person opened. The host checks the active book on save.
private enum Paper {
    static func color(_ tone: LedgerTheme.Tone) -> Color {
        #if os(iOS)
        PhoneStyle.color(tone)
        #else
        TallyBookTheme.color(tone)
        #endif
    }
    static let ink = color(LedgerTheme.ink)
    static let accent = color(LedgerTheme.forest)
    static let muted = color(LedgerTheme.secondary)
    static let surface = color(LedgerTheme.surface)
    static let error = color(LedgerTheme.coral)
    static let line = color(LedgerTheme.line)
    static let tint = color(LedgerTheme.mint)
    static let heading = Font.system(.title2, design: .serif, weight: .medium)

    static func number(_ text: String) -> Decimal? {
        #if os(iOS)
        PhoneAmount.parse(text)
        #else
        tallyDecimal(text)
        #endif
    }

    static func amount(_ amount: Decimal) -> String {
        #if os(iOS)
        amount.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        #else
        Money.exactString(amount)
        #endif
    }
}

private struct CheckInSheet<BodyContent: View, Footer: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var cancelLabel = "Done"
    var back: (() -> Void)?
    @ViewBuilder let content: () -> BodyContent
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                Text(title).font(Paper.heading).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    if let back { back() } else { dismiss() }
                } label: {
                    Text(cancelLabel).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Paper.accent).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(22)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.immediately)
            #endif
            footer()
        }
        .background(Paper.surface).foregroundStyle(Paper.ink).tint(Paper.accent)
        #if os(macOS)
        .frame(width: 530, height: 550)
        #endif
    }
}

private struct SaveBar: View {
    let title: String
    let enabled: Bool
    var failure: String?
    let action: () -> Void

    var body: some View {
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            if let failure { Text(failure).font(.callout).foregroundStyle(Paper.error) }
            Button(action: action) {
                Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Paper.color(LedgerTheme.onAccent))
                    .background(Paper.accent, in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command)
            .disabled(!enabled).opacity(enabled ? 1 : 0.45)
        }.padding(.horizontal, 22).padding(.vertical, 12)
    }
}

private struct CategoryChoices: View {
    let categories: [FinanceCore.Category]
    let selected: Set<String>
    let pick: (FinanceCore.Category) -> Void
    @State private var search = ""
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let fragment = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = categories.filter { fragment.isEmpty || $0.name.localizedCaseInsensitiveContains(fragment) }
        VStack(alignment: .leading, spacing: 10) {
            if categories.count > 12 {
                TextField("Find a category", text: $search).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Find a category")
            }
            if matches.isEmpty { Text("No matching categories").foregroundStyle(Paper.muted) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 270 : 132), spacing: 8)],
                      alignment: .leading, spacing: 8) {
                ForEach(matches) { choice in
                    let active = selected.contains(choice.id)
                    Button { pick(choice) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: active ? "checkmark.circle.fill" : choice.icon)
                                .frame(width: 18).foregroundStyle(Paper.color(LedgerTheme.category(choice)))
                                .accessibilityHidden(true)
                            Text(choice.name).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(active ? Paper.tint : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? Paper.accent : Paper.line))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.name).accessibilityIdentifier("choice." + choice.id)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }
}

struct PurchaseReviewPanel: View {
    let review: SpendingReview
    let snapshot: FinanceState
    let included: Bool
    var edit: (() -> Void)?
    var skip: (() -> Void)?
    let save: (FinanceCore.Category, Bool) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var category: FinanceCore.Category?
    @State private var remember = false
    @State private var failure: String?

    var body: some View {
        let row = review.entry
        let account = snapshot.accounts.first { $0.id == row.accountID }
        CheckInSheet(title: "Choose category", cancelLabel: "Cancel") {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.merchant).font(.headline)
                Text(row.amount, format: .currency(code: account?.currency ?? snapshot.currency))
                    .font(.title2.weight(.medium)).monospacedDigit()
                Text("\(BookDate.label(row.date)) · \(account?.name ?? "Account")")
                    .font(.subheadline).foregroundStyle(Paper.muted)
                if included { Text("Already included in your total.").font(.callout).foregroundStyle(Paper.muted) }
            }
            if let category {
                HStack {
                    Label(category.name, systemImage: "checkmark.circle.fill").font(.headline)
                    Spacer()
                    Button { self.category = nil; remember = false; failure = nil } label: {
                        Text("Change").frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.foregroundStyle(Paper.accent)
                if review.canRemember {
                    Toggle("Remember for future imports", isOn: $remember).accessibilityIdentifier("review.remember")
                    if let rule = review.existingRule, rule.categoryID != category.id {
                        let previous = FinanceEngine.categoryName(rule.categoryID, in: snapshot)
                        Text(remember ? "Replace \(previous) with \(category.name) for future purchases here." :
                                "Future purchases currently use \(previous).")
                            .font(.callout).foregroundStyle(Paper.muted)
                    }
                    if remember {
                        Text("Only new purchases with this full merchant name match, ignoring case and extra spaces. A recognized statement category takes priority.")
                            .font(.callout).foregroundStyle(Paper.muted)
                    }
                }
            } else {
                CategoryChoices(categories: snapshot.spendingCategories, selected: Set([row.categoryID].compactMap { $0 })) {
                    category = $0
                }
            }
            if skip != nil || edit != nil {
                HStack(spacing: 20) {
                    if let edit { Button("Edit transaction", action: edit) }
                    if let skip { Button("Next purchase", action: skip) }
                }.buttonStyle(.plain).foregroundStyle(Paper.accent)
            }
        } footer: {
            if let category {
                SaveBar(title: "Save", enabled: category.id != row.categoryID || remember, failure: failure) {
                    do { try save(category, remember); dismiss() }
                    catch { failure = error.localizedDescription }
                }
            }
        }
    }
}

struct SpendingComparisonPanel: View {
    let home: SpendingHome
    let open: (SpendingHome.CategoryChange, Bool) -> Void

    var body: some View {
        CheckInSheet(title: "What changed") {
            if let comparison = home.comparison, let prior = home.previousRange, let total = home.total {
                VStack(alignment: .leading, spacing: 6) {
                    Text(delta(comparison.change)).font(.title.weight(.medium)).monospacedDigit()
                    Text("\(home.range) · \(home.money(total))")
                    Text("\(prior) · \(home.money(comparison.priorTotal))").foregroundStyle(Paper.muted)
                    if let lead = comparison.leadingChange {
                        Text("\(lead.current.name) · \(delta(lead.change))")
                            .foregroundStyle(Paper.accent).fontWeight(.medium).padding(.top, 4)
                    }
                }
                if comparison.rows.isEmpty {
                    Text("No posted purchases or refunds in either period.").foregroundStyle(Paper.muted)
                } else {
                    Text("Select an amount to see its transactions.").font(.callout).foregroundStyle(Paper.muted)
                }
                #if os(macOS)
                if !comparison.rows.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("Category").frame(maxWidth: .infinity, alignment: .leading)
                            Text(BookDate.monthLabel(comparison.start, short: true))
                                .frame(width: 122, alignment: .trailing)
                            Text(BookDate.monthLabel(home.start, short: true))
                                .frame(width: 122, alignment: .trailing)
                        }
                        .font(.callout).foregroundStyle(Paper.muted)
                        .padding(.bottom, 6).accessibilityHidden(true)
                        ForEach(comparison.rows) { row in
                            Divider()
                            HStack {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle().fill(Paper.color(row.current.tone)).frame(width: 9, height: 9)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.current.name).font(.headline)
                                        Text(delta(row.change)).monospacedDigit().foregroundStyle(Paper.muted)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                period(row, old: true).frame(width: 122, alignment: .trailing)
                                period(row, old: false).frame(width: 122, alignment: .trailing)
                            }.frame(minHeight: 52)
                        }
                    }
                }
                #else
                ForEach(comparison.rows) { row in
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Circle().fill(Paper.color(row.current.tone)).frame(width: 10, height: 10)
                            Text(row.current.name).font(.headline)
                            Spacer()
                            Text(delta(row.change)).monospacedDigit().multilineTextAlignment(.trailing)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 14) {
                                period(row, old: true).fixedSize()
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(Paper.muted)
                                period(row, old: false).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 3) { period(row, old: true); period(row, old: false) }
                        }
                    }
                }
                #endif
                if comparison.rows.reduce(Decimal.zero, { $0 + $1.change }) != comparison.change {
                    Text("Category amounts can differ by a cent when a split purchase is converted to another currency.")
                        .font(.callout).foregroundStyle(Paper.muted)
                }
            }
        } footer: { EmptyView() }
    }

    private func period(_ row: SpendingHome.CategoryChange, old: Bool) -> some View {
        #if os(iOS)
        let date = old ? (home.comparison?.start ?? home.start) : home.start
        #endif
        let value = home.money(old ? row.prior : row.current.amount)
        return Button { open(row, old) } label: {
            HStack(spacing: 5) {
                #if os(iOS)
                VStack(alignment: .leading, spacing: 3) {
                    Text(BookDate.monthLabel(date, short: true)).font(.caption).foregroundStyle(Paper.muted)
                    Text(value).fontWeight(.medium).monospacedDigit()
                }
                #else
                ViewThatFits(in: .horizontal) {
                    Text(value).fixedSize()
                    Text(value).font(.caption).multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }.fontWeight(.medium).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                #endif
                Image(systemName: "chevron.right").font(.caption2)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Paper.accent)
            .accessibilityLabel("\(row.current.name), \(old ? (home.previousRange ?? "") : home.range), \(value)")
            .accessibilityHint("Show transactions")
            .accessibilityIdentifier("compare.\(row.current.category?.id ?? "other").\(old ? "prior" : "current")")
    }

    private func delta(_ value: Decimal) -> String {
        if value == 0 { return "No change" }
        return home.money(abs(value)) + (value < 0 ? " less" : " more")
    }
}

struct EverydaySummary: View {
    let home: SpendingHome
    let target: EverydayBudget

    var body: some View {
        let progress = target.progress(in: home)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Everyday budget").font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Paper.muted)
            }
            if let remaining = progress.remaining {
                Text("\(home.money(abs(remaining))) \(remaining < 0 ? "over budget" : "left in budget")")
                    .font(.title3.weight(.medium)).monospacedDigit()
                    .foregroundStyle(remaining < 0 ? Paper.error : Paper.accent)
            }
            if let spent = progress.spent {
                let fraction = NSDecimalNumber(decimal: min(1, max(0, spent / target.amount))).doubleValue
                GeometryReader { box in
                    ZStack(alignment: .leading) {
                        Paper.color(LedgerTheme.raised)
                        Canvas { context, size in
                            var hatching = Path()
                            for x in stride(from: -size.height, through: size.width, by: 6) {
                                hatching.move(to: CGPoint(x: x, y: size.height))
                                hatching.addLine(to: CGPoint(x: x + size.height, y: 0))
                            }
                            context.stroke(hatching, with: .color(Paper.muted.opacity(0.35)), lineWidth: 1)
                        }
                        (spent > target.amount ? Paper.error : Paper.accent)
                            .frame(width: box.size.width * CGFloat(fraction))
                    }.clipShape(Capsule())
                }.frame(height: 9).accessibilityHidden(true)
                Text("\(home.money(spent)) spent of \(home.money(target.amount))")
                    .font(.subheadline).monospacedDigit().foregroundStyle(Paper.muted)
            } else {
                Text("\(home.money(target.amount)) target").font(.subheadline)
            }
            if let warning = progress.issue {
                Text(warning).font(.callout).foregroundStyle(Paper.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

struct EverydayBudgetPanel: View {
    let home: SpendingHome
    let snapshot: FinanceState
    let save: (EverydayBudget?) throws -> Void
    private let original: EverydayBudget?
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>
    @State private var amount: String
    @State private var failure: String?
    @State private var removing = false
    @FocusState private var amountFocused: Bool

    init(home: SpendingHome, snapshot: FinanceState, save: @escaping (EverydayBudget?) throws -> Void) {
        self.home = home
        self.snapshot = snapshot
        self.save = save
        let original = snapshot.everydayBudgets.first { $0.month == home.month }
        self.original = original
        _selected = State(initialValue: Set(original?.categoryIDs ?? []))
        _amount = State(initialValue: original.map { Paper.amount($0.amount) } ?? "")
    }

    private var choosing: Bool {
        #if os(iOS)
        amountFocused && selected.isEmpty
        #else
        false
        #endif
    }

    private var draft: EverydayBudget? {
        guard let number = Paper.number(amount), number > 0, number.rounded(scale: 2) == number,
              !selected.isEmpty else { return nil }
        return .init(month: home.month, amount: number, categoryIDs: selected)
    }

    var body: some View {
        CheckInSheet(title: "Everyday budget", cancelLabel: "Cancel") {
            VStack(alignment: .leading, spacing: 5) {
                Text(BookDate.monthLabel(home.month)).font(.headline)
                Text("Choose one target for the categories you want to watch this month. It’s separate from your cash balance and detailed budget.")
                    .font(.callout).foregroundStyle(Paper.muted)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Monthly target · \(home.currency)").font(.headline)
                TextField("0.00", text: $amount).font(.title3.monospacedDigit())
                    .textFieldStyle(.roundedBorder).focused($amountFocused)
                    .accessibilityLabel("Monthly target").accessibilityIdentifier("budget.amount")
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                if !amount.isEmpty, Paper.number(amount).map({ $0 <= 0 || $0.rounded(scale: 2) != $0 }) ?? true {
                    Text("Enter a positive amount with up to two decimal places.").font(.callout).foregroundStyle(Paper.error)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(selected.isEmpty ? "Choose categories" : "Categories · \(selected.count) selected").font(.headline)
                CategoryChoices(categories: snapshot.spendingCategories, selected: selected) { category in
                    amountFocused = false
                    failure = nil
                    if !selected.insert(category.id).inserted { selected.remove(category.id) }
                }
            }
            if let draft {
                let progress = draft.progress(in: home)
                if let spent = progress.spent {
                    Divider()
                    ForEach(snapshot.spendingCategories.filter { selected.contains($0.id) }) { category in
                        let value = home.slices.first { $0.category?.id == category.id }?.amount ?? 0
                        HStack {
                            Text(category.name)
                            Spacer()
                            Text(home.money(value)).monospacedDigit()
                        }
                    }
                    Text("\(home.money(spent)) recorded through \(BookDate.label(home.end))").font(.headline)
                }
                if let warning = progress.issue { Text(warning).font(.callout).foregroundStyle(Paper.muted) }
            }
            if original != nil {
                Button("Remove this month’s target", role: .destructive) { removing = true }
                    .buttonStyle(.plain).foregroundStyle(Paper.error).frame(minHeight: 44)
                    .confirmationDialog("Remove the target for \(BookDate.monthLabel(home.month))?",
                                        isPresented: $removing, titleVisibility: .visible) {
                        Button("Remove target", role: .destructive) { commit(nil) }
                        Button("Keep target", role: .cancel) {}
                    } message: { Text("Your purchases and detailed budget stay in place.") }
            }
        } footer: {
            SaveBar(title: choosing ? "Choose categories" : "Save target",
                    enabled: choosing ? (Paper.number(amount) ?? 0) > 0 : draft != nil && draft != original, failure: failure) {
                if choosing { amountFocused = false; return }
                guard let draft else { return }
                commit(draft)
            }
        }
    }

    private func commit(_ value: EverydayBudget?) {
        do { try save(value); dismiss() }
        catch { failure = error.localizedDescription }
    }
}

struct AccountActivityPanel: View {
    let home: SpendingHome
    let snapshot: FinanceState
    let importFile: () -> Void
    let save: (StatementCheck) throws -> Void
    @State private var checking: SpendingHome.Source?

    var body: some View {
        if let checking {
            MatchStatementPanel(source: checking, snapshot: snapshot, back: { self.checking = nil }, save: save)
        } else {
            CheckInSheet(title: "Account activity") {
                Text(home.range).font(.headline)
                Text("Compare spending when statements cover both periods. A recent import alone can’t confirm every entry.")
                    .font(.callout).foregroundStyle(Paper.muted)
                if home.sources.isEmpty { Text("No ledger accounts were open for this period.") }
                ForEach(home.sources.sorted { !$0.covered && $1.covered }) { source in
                    Divider()
                    VStack(alignment: .leading, spacing: 7) {
                        Text(source.account.name).font(.headline)
                        if let gap = source.gap {
                            Label("Check \(BookDate.rangeLabel(gap.start, gap.end))", systemImage: "calendar")
                                .foregroundStyle(Paper.color(LedgerTheme.ochre))
                        } else {
                            Label("Statement matched", systemImage: "checkmark.seal").foregroundStyle(Paper.accent)
                        }
                        if home.comparableDates, let gap = source.previousGap {
                            Text("Previous period to check · \(BookDate.rangeLabel(gap.start, gap.end))")
                                .font(.callout).foregroundStyle(Paper.muted)
                        }
                        if let date = source.latestPosting {
                            Text("Latest posted entry · \(BookDate.label(date))").font(.callout)
                        }
                        if let date = source.latestImport {
                            Text("Last import · \(BookDate.label(date))").font(.callout)
                        }
                        if let gap = source.gap ?? source.previousGap {
                            if source.account.isArchived || source.account.valuationMode != .ledger {
                                Text("Only active ledger accounts can match a statement.").font(.callout).foregroundStyle(Paper.muted)
                            } else if source.account.openingDate > gap.start {
                                Text("The opening balance starts \(BookDate.label(source.account.openingDate)). Earlier days can’t be verified.")
                                    .font(.callout).foregroundStyle(Paper.muted)
                            } else {
                                Button { checking = source } label: {
                                    Label("Check statement", systemImage: "doc.text.magnifyingglass")
                                        .fontWeight(.medium).frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).foregroundStyle(Paper.accent)
                                    .accessibilityLabel("Check statement for \(source.account.name)")
                                    .accessibilityIdentifier("check." + source.account.id)
                            }
                        }
                    }
                }
                Divider()
                Button(action: importFile) {
                    Label("Import statement", systemImage: "arrow.down.doc").frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Paper.accent)
            } footer: { EmptyView() }
        }
    }
}

private struct MatchStatementPanel: View {
    let source: SpendingHome.Source
    let snapshot: FinanceState
    let back: () -> Void
    let save: (StatementCheck) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var amount = ""
    @State private var confirmed = false
    @State private var failure: String?
    @FocusState private var typing: Bool

    init(source: SpendingHome.Source, snapshot: FinanceState, back: @escaping () -> Void,
         save: @escaping (StatementCheck) throws -> Void) {
        self.source = source
        self.snapshot = snapshot
        self.back = back
        self.save = save
        let gap = source.gap ?? source.previousGap
        _start = State(initialValue: FinanceDate.date(gap?.start ?? FinanceDate.today) ?? Date())
        _end = State(initialValue: FinanceDate.date(gap?.end ?? FinanceDate.today) ?? Date())
    }

    private var reviewBalance: Bool {
        #if os(iOS)
        typing
        #else
        false
        #endif
    }

    private func day(_ value: Binding<Date>) -> Binding<String> {
        Binding(get: { FinanceDate.string(value.wrappedValue) }, set: { text in
            if let date = FinanceDate.date(text) { value.wrappedValue = date }
        })
    }

    var body: some View {
        let account = source.account
        #if os(iOS)
        let opening = FinanceDate.date(account.openingDate) ?? start
        let today = FinanceDate.date(FinanceDate.today) ?? end
        #endif
        let book = FinanceEngine.balance(account, in: snapshot, asOf: FinanceDate.string(end))
        let closing = Paper.number(amount)
        CheckInSheet(title: "Check statement", cancelLabel: "Back", back: back) {
            Text(account.name).font(.headline)
            Text("Use the dates and closing balance on your statement. Change the suggested dates if yours differ.")
                .font(.callout).foregroundStyle(Paper.muted)
            #if os(macOS)
            HStack {
                Field(title: "Opening date") {
                    TallyDateField(title: "Statement opening date", value: day($start),
                                   use: .statementStart(FinanceDate.string(end)),
                                   bounds: account.openingDate...FinanceDate.string(end),
                                   otherEnd: FinanceDate.string(end))
                }
                Field(title: "Closing date") {
                    TallyDateField(title: "Statement closing date", value: day($end), use: .statementEnd,
                                   bounds: FinanceDate.string(start)...max(FinanceDate.string(start), FinanceDate.today),
                                   otherEnd: FinanceDate.string(start))
                }
            }
            #else
            Group {
                DatePicker("Opening date", selection: $start, in: opening...max(opening, end), displayedComponents: .date)
                DatePicker("Closing date", selection: $end, in: start...max(start, today), displayedComponents: .date)
            }.environment(\.calendar, BookDate.calendar).environment(\.timeZone, BookDate.calendar.timeZone)
            #endif
            VStack(alignment: .leading, spacing: 6) {
                Text("Closing balance · \(account.currency)").font(.headline)
                TextField("0.00", text: $amount).textFieldStyle(.roundedBorder).font(.title3.monospacedDigit())
                    .accessibilityLabel("Closing balance").accessibilityIdentifier("check.amount").focused($typing)
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.done).onSubmit { typing = false }
                    #endif
                Text("Enter a negative balance for money owed.").font(.callout).foregroundStyle(Paper.muted)
            }
            if let closing {
                let difference = closing - book
                Text("Book balance · \(book.formatted(.currency(code: account.currency)))").monospacedDigit()
                if difference == 0 {
                    Label("Balances match", systemImage: "checkmark.circle").foregroundStyle(Paper.accent)
                } else {
                    Text("Difference · \(difference.formatted(.currency(code: account.currency))). Check for missing entries.")
                        .foregroundStyle(Paper.error)
                }
            } else if !amount.isEmpty {
                Text("Enter the full closing balance.").foregroundStyle(Paper.error)
            }
            Toggle("I’ve checked every entry for this statement period", isOn: $confirmed)
                .accessibilityIdentifier("check.confirm")
                .onChange(of: confirmed) { _, value in if value { typing = false } }
            Text("Matching a statement adds no transactions and leaves your balance unchanged.")
                .font(.callout).foregroundStyle(Paper.muted)
        } footer: {
            SaveBar(title: reviewBalance ? "Review balance" : "Match statement",
                    enabled: reviewBalance ? closing != nil : closing == book && confirmed, failure: failure) {
                if reviewBalance { typing = false; return }
                guard let closing else { return }
                do {
                    try save(.init(account: account, start: FinanceDate.string(start), end: FinanceDate.string(end),
                                   closing: closing, confirmed: confirmed))
                    dismiss()
                } catch { failure = error.localizedDescription }
            }
        }
        .onChange(of: start) { confirmed = false; failure = nil }
        .onChange(of: end) { confirmed = false; failure = nil }
        .onChange(of: amount) { confirmed = false; failure = nil }
    }
}
