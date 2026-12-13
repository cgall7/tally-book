import SwiftUI
import FinanceCore

struct BalanceUpdate: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var entries: [Entry] = []
    @State private var date = FinanceDate.today
    @State private var environmentID = ""
    @FocusState private var focused: String?

    struct Entry: Identifiable {
        var id: String
        var name: String
        var institution: String
        var kind: AccountKind
        var stored: Decimal?
        var storedDate: String?
        var text: String
        var currency: String
        var revision: Int
        var value: Decimal? {
            guard let amount = tallyDecimal(text) else { return nil }
            return kind.isLiability ? -amount : amount
        }
        var hasInput: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var canSave: Bool {
        entries.contains(where: \.hasInput) && entries.allSatisfy { !$0.hasInput || $0.value != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Eyebrow(text: "Net worth")
                    SheetHeading(title: "Update balances")
                    Text("Enter a balance for each account you want to update on this date. Leave the others blank.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").padding(8) }.buttonStyle(.plain).accessibilityLabel("Close")
            }.padding(28)
            Divider()
            HStack(spacing: 14) {
                Text("Value date").font(.system(size: 12, weight: .medium))
                TallyDateField(title: "Value date", value: $date, use: .recorded).frame(width: 185)
                Spacer()
                Text("\(entries.filter { $0.value != nil }.count) to save").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }.padding(.horizontal, 28).padding(.vertical, 16)
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Text("No account uses a dated value").font(.system(size: 15, weight: .semibold))
                    Text("Balances update from imports and posted transactions. Set an account to “Dated manual valuation” in Accounts to update it here each month.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        HStack(spacing: 14) { Text("ACCOUNT").frame(maxWidth: .infinity, alignment: .leading); Text("CURRENT").frame(width: 130, alignment: .trailing); Text("NEW BALANCE").frame(width: 160, alignment: .trailing) }
                            .font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary).padding(.horizontal, 28).padding(.bottom, 8)
                        ForEach($entries) { $entry in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.name).font(.system(size: 13, weight: .medium))
                                    Text(entry.institution.isEmpty ? entry.kind.displayName : "\(entry.institution) · \(entry.kind.displayName)").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(entry.stored.map { tallyMoney($0, currency: entry.currency, decimals: 2) } ?? "Not set").font(.system(size: 12)).monospacedDigit()
                                    if let stored = entry.storedDate { Text(BookDate.label(stored)).font(.system(size: 9)).foregroundStyle(TallyBookTheme.secondary) }
                                }.frame(width: 130, alignment: .trailing)
                                HStack(spacing: 6) {
                                    TextField(entry.kind.isLiability ? "Amount owed" : "New amount", text: $entry.text)
                                        .textFieldStyle(.roundedBorder).controlSize(.large)
                                        .accessibilityLabel("\(entry.kind.isLiability ? "Amount owed" : "New balance") for \(entry.name), \(entry.currency)")
                                        .multilineTextAlignment(.trailing)
                                        .monospacedDigit().focused($focused, equals: entry.id)
                                    Text(entry.currency).font(.caption.weight(.medium))
                                        .foregroundStyle(TallyBookTheme.secondary)
                                        .accessibilityHidden(true)
                                }.frame(width: 160)
                            }.padding(.vertical, 10).padding(.horizontal, 28).background(entry.value != nil ? TallyBookTheme.mint.opacity(0.25) : .clear)
                            if entry.hasInput && entry.value == nil {
                                Label("Enter a number for \(entry.name).", systemImage: "exclamationmark.circle")
                                    .font(.callout).foregroundStyle(TallyBookTheme.coral)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.horizontal, 28).padding(.bottom, 8)
                            }
                            Divider().overlay(TallyBookTheme.line)
                        }
                    }
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    if entries.contains(where: { $0.kind.isLiability }) {
                        Text("For debt, enter the amount owed. Use a minus sign for overpaid credit.")
                            .font(.system(size: 11, weight: .medium))
                    }
                    Text("Each amount you enter becomes a dated valuation for that account.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(TallyBookButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Save balances") { save() }.buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(!canSave).keyboardShortcut(.defaultAction)
            }.padding(20)
        }
        .frame(width: 760, height: min(560, 300 + CGFloat(max(1, entries.count)) * 55))
        .background(TallyBookTheme.canvas)
        .foregroundStyle(TallyBookTheme.ink)
        .onAppear(perform: load)
    }

    private func load() {
        environmentID = model.activeEnvironment?.id ?? ""
        guard let state = model.state else { return }
        let today = tallyToday()
        let accounts = state.accounts.filter { !$0.isArchived && $0.valuationMode == .manual }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        entries = accounts.map { account in
            let valuation = FinanceEngine.latestValuation(account, in: state, asOf: today)
            let hasOpening = account.openingDate <= today && account.openingBalance != 0
            return Entry(id: account.id, name: account.name, institution: account.institution, kind: account.kind,
                  stored: valuation?.value ?? (hasOpening ? account.openingBalance : nil),
                  storedDate: valuation?.date ?? (hasOpening ? account.openingDate : nil),
                  text: "", currency: account.currency, revision: account.revision)
        }
    }

    private func save() {
        guard let store = model.currentStore, environmentID == model.activeEnvironment?.id else {
            model.error = "Unlock this environment before updating balances."
            return
        }
        let stamp = date
        guard canSave else { return }
        let updated = entries.compactMap { entry -> (Entry, Decimal)? in
            guard let value = entry.value else { return nil }
            return (entry, value)
        }
        do {
            try store.mutate(label: "Updated \(updated.count) \(updated.count == 1 ? "balance" : "balances")") { state in
                for (entry, typed) in updated {
                    guard let index = state.accounts.firstIndex(where: { $0.id == entry.id }), state.accounts[index].revision == entry.revision else {
                        throw FinanceError.invalid("\(entry.name) changed. Reopen Update balances to review it.")
                    }
                    state.accounts[index].manualValue = typed
                    state.accounts[index].valuationDate = stamp
                    state.accounts[index].revision += 1
                    state.valuations.removeAll { $0.accountID == entry.id && $0.date == stamp }
                    state.valuations.append(AccountValuation(accountID: entry.id, date: stamp, value: typed, source: "Manual"))
                }
            }
            model.refresh()
            model.notice = updated.count == 1 ? "Balance updated for \(updated[0].0.name)." : "Updated \(updated.count) balances as of \(BookDate.label(stamp))."
            dismiss()
        } catch {
            model.error = error.localizedDescription
        }
    }
}
