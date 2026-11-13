import SwiftUI
import FinanceCore

/// The payees Tally Book remembers. One row per counterparty, showing exactly what future
/// imports will do with it, so a decision can be checked or reversed in one place.
struct PayeeLibrary: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Payee?
    @State private var adding = false
    @State private var query = ""

    private var payees: [Payee] {
        let all = (model.state?.payees ?? []).sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        guard !query.isEmpty else { return all }
        return all.filter { $0.displayName.localizedCaseInsensitiveContains(query) || $0.key.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Payees").font(.system(size: 27, weight: .semibold))
                Text("What Tally Book does with each counterparty on the next import. \(model.state?.payees.count ?? 0) remembered.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
            }.padding(28)
            Divider().overlay(TallyBookTheme.line)
            HStack(spacing: 12) {
                TextField("Search payees", text: $query).textFieldStyle(.plain).padding(.horizontal, 10).padding(.vertical, 7).background(TallyBookTheme.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8)).frame(maxWidth: 260)
                Spacer()
                Button { adding = true } label: { Label("Add payee", systemImage: "plus") }.buttonStyle(TallyBookButtonStyle())
            }.padding(.horizontal, 28).padding(.vertical, 14)
            if payees.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.questionmark").font(.system(size: 30, weight: .light)).foregroundStyle(TallyBookTheme.forest)
                    Text(query.isEmpty ? "No payees yet" : "No payee matches “\(query)”").font(.system(size: 15, weight: .medium))
                    Text(query.isEmpty ? "Import a statement and classify a payment. Tally Book remembers it here and applies it next month." : "Try a shorter search.").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(payees) { payee in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(payee.displayName).font(.system(size: 13, weight: .medium))
                                    Text(payee.key).font(.system(size: 10, design: .monospaced)).foregroundStyle(TallyBookTheme.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text(classification(payee)).font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary).frame(maxWidth: 220, alignment: .leading)
                                Text(sightings(payee)).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).frame(width: 130, alignment: .trailing)
                                Toggle("Apply on import", isOn: Binding(get: { payee.autoApply }, set: { value in model.setPayeeAutoApply(payee, value: value) })).labelsHidden().toggleStyle(.switch).controlSize(.mini).help("Apply this classification automatically during import review")
                                Button("Edit") { editing = payee }.buttonStyle(TallyBookButtonStyle())
                                Button { model.deletePayee(payee) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary).help("Forget this payee")
                            }.padding(.vertical, 9).padding(.horizontal, 8)
                            Divider().overlay(TallyBookTheme.line)
                        }
                    }.padding(.horizontal, 20)
                }
            }
            Divider().overlay(TallyBookTheme.line)
            HStack {
                Text("Existing transactions keep their categories. Deleting a payee only stops future matching.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(TallyBookButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }.padding(20)
        }
        .frame(width: 820, height: 580)
        .background(TallyBookTheme.canvas)
        .foregroundStyle(TallyBookTheme.ink)
        .sheet(item: $editing) { payee in PayeeEditor(payee: payee) }
        .sheet(isPresented: $adding) { PayeeEditor(payee: nil) }
    }

    private func classification(_ payee: Payee) -> String {
        if payee.kind == .transfer, let destination = payee.destinationAccountID, let account = model.state?.accounts.first(where: { $0.id == destination }) {
            return "Transfer to \(account.name)"
        }
        if let categoryID = payee.categoryID, let category = model.state?.categories.first(where: { $0.id == categoryID }) {
            return category.name
        }
        switch payee.kind {
        case .income: return "Income"
        case .adjustment: return "Balance adjustment"
        case .expense: return "Expense, uncategorized"
        default: return "No classification"
        }
    }

    private func sightings(_ payee: Payee) -> String {
        let count = payee.timesSeen == 1 ? "1 import" : "\(payee.timesSeen) imports"
        guard let last = payee.lastSeen else { return count }
        return count + " · " + last
    }
}

/// Create or edit one payee. The descriptor is the statement text; the key is what
/// Tally Book actually matches on, so it is shown and editable.
struct PayeeEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let payee: Payee?

    @State private var descriptor = ""
    @State private var key = ""
    @State private var name = ""
    @State private var categoryID: String?
    @State private var kind: TransactionKind?
    @State private var destinationAccountID: String?
    @State private var autoApply = true
    @State private var keyEdited = false

    private var accounts: [Account] { (model.state?.accounts ?? []).filter { !$0.isArchived } }
    private var categories: [FinanceCore.Category] { model.state?.categories ?? [] }

    var body: some View {
        EditorFrame(title: payee == nil ? "Add payee" : "Edit payee", subtitle: "Use the text that appears on your statement.", saveTitle: payee == nil ? "Add payee" : "Save payee", canSave: canSave, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 16) {
                Field(title: "Statement description") {
                    TextField("FRANKLIN MINT FC PMT 10/02", text: $descriptor)
                        .onChange(of: descriptor) { _, value in
                            guard !keyEdited else { return }
                            key = PayeeMemory.normalize(value)
                            if name.isEmpty { name = PayeeMemory.displayName(value) }
                        }
                        .disabled(payee != nil)
                }
                Field(title: "Match key") {
                    TextField("FRANKLIN MINT FC", text: $key).onChange(of: key) { _, _ in keyEdited = true }
                }
                Field(title: "Name") { TextField("Franklin Mint", text: $name) }
                Field(title: "Classification") {
                    Picker("Kind", selection: $kind) {
                        Text("Expense").tag(TransactionKind?.some(.expense))
                        Text("Income").tag(TransactionKind?.some(.income))
                        Text("Transfer").tag(TransactionKind?.some(.transfer))
                        Text("Balance adjustment").tag(TransactionKind?.some(.adjustment))
                    }.labelsHidden()
                }
                if kind == .transfer {
                    Field(title: "Destination account") {
                        Picker("Destination", selection: $destinationAccountID) {
                            Text("Choose an account").tag(String?.none)
                            ForEach(accounts) { Text($0.name).tag(Optional($0.id)) }
                        }.labelsHidden()
                    }
                }
                if kind != .transfer {
                    Field(title: "Category") {
                        Picker("Category", selection: $categoryID) {
                            Text("Uncategorized").tag(String?.none)
                            ForEach(categories) { Text($0.name).tag(Optional($0.id)) }
                        }.labelsHidden()
                    }
                }
                Toggle("Apply automatically during import review", isOn: $autoApply).font(.system(size: 12))
                Text("Tally Book matches this key inside longer statement text, so 10/02, 11/02, and reference numbers do not matter.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                if model.state?.accounts.isEmpty == true {
                    Text("Create an account first to point a transfer at it.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.coral)
                }
            }
        }
        .onAppear(perform: load)
    }

    private var canSave: Bool {
        !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (kind != .transfer || destinationAccountID != nil)
    }

    private func load() {
        guard let payee else { return }
        descriptor = payee.key
        key = payee.key
        name = payee.displayName
        categoryID = payee.categoryID
        kind = payee.kind
        destinationAccountID = payee.destinationAccountID
        autoApply = payee.autoApply
        keyEdited = true
    }

    private func save() {
        var result = payee ?? Payee(key: key, displayName: name, source: .manual)
        result.key = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        result.displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.kind = kind
        result.categoryID = kind == .transfer ? nil : categoryID
        result.destinationAccountID = kind == .transfer ? destinationAccountID : nil
        result.autoApply = autoApply
        result.source = payee == nil ? .manual : result.source
        model.savePayee(result)
        dismiss()
    }
}
