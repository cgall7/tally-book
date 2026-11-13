import SwiftUI
import FinanceCore

/// One page for the balances a statement cannot supply. Each account that carries a dated
/// valuation gets a row prefilled with what Tally Book currently shows, so updating is editing
/// what changed and leaving the rest alone. Everything saves in one change.
struct BalanceUpdate: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var entries: [Entry] = []
    @State private var date = Date()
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
        var sameAsLastTime: Bool
        var value: Decimal? { tallyDecimal(text) }
        var changed: Bool { !sameAsLastTime && value != stored }
    }

    private var canSave: Bool {
        !entries.isEmpty && entries.allSatisfy { $0.sameAsLastTime || $0.value != nil } && (entries.contains { $0.changed } || entries.contains { !$0.sameAsLastTime && $0.stored == nil })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Eyebrow(text: "Net worth")
                    Text("Update balances").font(.system(size: 27, weight: .semibold))
                    Text("Accounts with a dated value. Type the new balance; unchanged rows stay as they are.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").padding(8) }.buttonStyle(.plain)
            }.padding(28)
            Divider()
            HStack(spacing: 14) {
                Text("Value date").font(.system(size: 12, weight: .medium))
                DatePicker("", selection: $date, displayedComponents: .date).labelsHidden()
                Spacer()
                Text("\(entries.filter(\.changed).count) changed · \(entries.count) accounts").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }.padding(.horizontal, 28).padding(.vertical, 16)
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Text("No account uses a dated value").font(.system(size: 15, weight: .semibold))
                    Text("Balances update from imports and posted transactions. Set an account to “Dated value” in Accounts to update it here each month.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        HStack { Text("ACCOUNT").frame(maxWidth: .infinity, alignment: .leading); Text("CURRENT").frame(width: 130, alignment: .trailing); Text("NEW BALANCE").frame(width: 160, alignment: .trailing); Text("SAME AS LAST").frame(width: 120, alignment: .trailing) }
                            .font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary).padding(.horizontal, 28).padding(.bottom, 8)
                        ForEach($entries) { $entry in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.name).font(.system(size: 13, weight: .medium))
                                    Text(entry.institution.isEmpty ? entry.kind.displayName : "\(entry.institution) · \(entry.kind.displayName)").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(entry.stored.map { tallyMoney(abs($0), currency: model.state?.currency ?? "USD", decimals: 2) } ?? "Not set").font(.system(size: 12)).monospacedDigit()
                                    if let stored = entry.storedDate { Text(stored).font(.system(size: 9)).foregroundStyle(TallyBookTheme.secondary) }
                                }.frame(width: 130, alignment: .trailing)
                                TextField("0.00", text: $entry.text)
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                    .focused($focused, equals: entry.id)
                                    .frame(width: 160)
                                    .disabled(entry.sameAsLastTime)
                                Toggle("Same as last time", isOn: $entry.sameAsLastTime).labelsHidden().toggleStyle(.checkbox).frame(width: 120, alignment: .trailing)
                            }.padding(.vertical, 10).padding(.horizontal, 28).background(entry.changed ? TallyBookTheme.mint.opacity(0.25) : .clear)
                            Divider().overlay(TallyBookTheme.line)
                        }
                    }
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("One change: every updated balance is saved together.").font(.system(size: 11, weight: .medium))
                    Text("A dated value replaces the account’s net worth contribution from this date. History before it stays as recorded.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(TallyBookButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Save balances") { save() }.buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(!canSave).keyboardShortcut(.defaultAction)
            }.padding(20)
        }
        .frame(width: 760, height: 560)
        .background(TallyBookTheme.canvas)
        .foregroundStyle(TallyBookTheme.ink)
        .onAppear(perform: load)
    }

    private func load() {
        environmentID = model.activeEnvironment?.id ?? ""
        let accounts = (model.state?.accounts ?? []).filter { !$0.isArchived && $0.valuationMode == .manual }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        entries = accounts.map { account in
            Entry(id: account.id, name: account.name, institution: account.institution, kind: account.kind,
                  stored: account.manualValue, storedDate: account.valuationDate,
                  text: account.manualValue.map { Money.exactString(abs($0)) } ?? "", sameAsLastTime: false)
        }
    }

    private func save() {
        guard let store = model.currentStore, environmentID == model.activeEnvironment?.id else {
            model.error = "Unlock this environment before updating balances."
            return
        }
        let stamp = tallyISODate(date)
        let updated = entries.filter { !$0.sameAsLastTime }.compactMap { entry -> (Entry, Decimal)? in
            guard let value = entry.value else { return nil }
            return (entry, value)
        }
        guard !updated.isEmpty else { dismiss(); return }
        let known = Set(store.document.state.accounts.map(\.id))
        do {
            try store.mutate(label: "Updated \(updated.count) \(updated.count == 1 ? "balance" : "balances")") { state in
                for (entry, typed) in updated {
                    guard let index = state.accounts.firstIndex(where: { $0.id == entry.id }), known.contains(entry.id) else {
                        throw FinanceError.invalid("\(entry.name) no longer exists.")
                    }
                    // Liabilities are stored as negative amounts; the form asks for the balance owed.
                    let signed = state.accounts[index].kind.isLiability ? -abs(typed) : typed
                    state.accounts[index].manualValue = signed
                    state.accounts[index].valuationDate = stamp
                    state.accounts[index].revision += 1
                    state.valuations.removeAll { $0.accountID == entry.id && $0.date == stamp }
                    state.valuations.append(AccountValuation(accountID: entry.id, date: stamp, value: signed, source: "Manual"))
                }
            }
            model.refresh()
            model.notice = updated.count == 1 ? "Balance updated for \(updated[0].0.name)." : "Updated \(updated.count) balances as of \(stamp)."
            dismiss()
        } catch {
            model.error = error.localizedDescription
        }
    }
}
