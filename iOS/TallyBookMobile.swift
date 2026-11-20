import SwiftUI
import FinanceCore
import UniformTypeIdentifiers

@main struct TallyBookMobile: App {
    @StateObject private var session = MobileSession()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup { MobileRoot().overlay { if phase != .active { Color(.systemBackground).ignoresSafeArea().overlay { Label("Ledger hidden", systemImage: "lock") } } }.environmentObject(session).task {
            #if targetEnvironment(simulator)
            session.runEvidence()
            #endif
        }.tint(Color(red: 0.20, green: 0.42, blue: 0.40)).onChange(of: phase) { _, next in if next == .background { session.lock() } } }
    }
}
struct MobileRoot: View {
    @EnvironmentObject var session: MobileSession
    @State private var search = ""
    #if targetEnvironment(simulator)
    @State private var tab = ProcessInfo.processInfo.arguments.contains("--screen-accounts") ? 2 : (ProcessInfo.processInfo.arguments.contains("--screen-transactions") ? 1 : 0)
    #else
    @State private var tab = 0
    #endif
    @State private var balance = ""
    @State private var balanceDate = FinanceDate.today
    @State private var name = ""
    @State private var kind = AccountKind.checking
    @State private var accountID = ""
    @State private var selectingFile = false
    @State private var pickerToken = UUID()
    var selectedCount: Int { session.preview?.rows.filter { $0.isSelected && $0.isReady }.count ?? 0 }
    var transactions: [FinanceCore.Transaction] { session.state.transactions.filter { search.isEmpty || $0.merchant.localizedCaseInsensitiveContains(search) || $0.date.contains(search) }.sorted { $0.date > $1.date } }
    var body: some View {
        Group {
            if session.unlocked {
                TabView(selection: $tab) {
                    NavigationStack { List {
                        Section("On this iPhone") { Text("Stored on this iPhone · No Mac sync") }
                        Section("Overview") { Text("\(session.state.accounts.count) \(session.state.accounts.count == 1 ? "account" : "accounts")"); Text("\(session.state.transactions.count) imported \(session.state.transactions.count == 1 ? "transaction" : "transactions")"); Button(session.state.accounts.isEmpty ? "Add your first account" : "Import a statement") { tab = 2 } }
                        Section("Recent activity") { ForEach(Array(session.state.transactions.sorted { $0.date > $1.date }.prefix(5))) { row in transaction(row) } }
                    }.navigationTitle("Tally Book") }.tabItem { Label("Overview", systemImage: "house") }.tag(0)
                    NavigationStack { List {
                        Section("All imported transactions · all accounts") {
                            Text("\(transactions.count) \(transactions.count == 1 ? "match" : "matches")")
                            if transactions.isEmpty { Text(session.state.transactions.isEmpty ? "Import your first statement from Accounts" : "No matches in these filters") }
                            ForEach(transactions) { row in transaction(row) }
                        }
                    }.searchable(text: $search, prompt: "Merchant or date").navigationTitle("Transactions") }.tabItem { Label("Transactions", systemImage: "list.bullet") }.tag(1)
                    NavigationStack { Form {
                        Section("Accounts") { ForEach(session.state.accounts) { account in VStack(alignment: .leading) { Text(account.name); Text("USD \(NSDecimalNumber(decimal: account.openingBalance).stringValue) starting · \(account.openingDate)").font(.caption) } } }
                        Section("Add account") { TextField("Account name", text: $name); Picker("Type", selection: $kind) { ForEach(AccountKind.allCases) { Text($0.displayName).tag($0) } }; TextField("Starting balance (USD)", text: $balance).keyboardType(.numbersAndPunctuation); LabeledContent("Balance date") { TextField("YYYY-MM-DD", text: $balanceDate) }; Button("Add account") { session.addAccount(name: name, kind: kind, balance: balance, date: balanceDate); if session.error == nil { name = ""; balance = "" } } }
                        Section("Import statement") {
                            Picker("Destination", selection: $accountID) { Text("Choose account").tag(""); ForEach(session.state.accounts) { Text($0.name).tag($0.id) } }.accessibilityIdentifier("import.destination")
                            Button("Choose CSV / OFX / QFX") { pickerToken = session.sessionToken; selectingFile = true }.disabled(accountID.isEmpty)
                            Text("Files are processed on this iPhone. Review before saving.").font(.caption)
                        }
                    }.navigationTitle("Accounts") }.tabItem { Label("Accounts", systemImage: "building.columns") }.tag(2)
                    NavigationStack { Form { Button("Lock now") { session.lock() }; Text("Encrypted local storage. No bank provider or cloud sync."); BackupControls() }.navigationTitle("Settings") }.tabItem { Label("Settings", systemImage: "gear") }.tag(3)
                }.tint(Color(red: 0.20, green: 0.42, blue: 0.40))
            } else {
                ContentUnavailableView { Label("Local ledger locked", systemImage: "lock") } description: { Text("Unlock to create or open your encrypted phone ledger.") } actions: { Button("Unlock") { Task { await session.unlock() } }.buttonStyle(.borderedProminent) }
            }
        }
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.commaSeparatedText, .data]) { result in
            session.receiveFile(result, accountID: accountID, token: pickerToken)
        }
        .sheet(item: $session.preview) { preview in NavigationStack { List {
            Section("Destination account") { Text(session.state.accounts.first { $0.id == preview.accountID }?.name ?? "Unavailable") }
            if let mapping = preview.mapping { MappingEditor(mapping: mapping) }
            Section("Review") { ForEach(preview.rows) { row in VStack(alignment: .leading) { Text(row.merchant); Text(row.date); Text("USD \(row.signedAmount.map { money($0) } ?? "Invalid amount")").monospacedDigit(); Toggle("Include", isOn: Binding(get: { session.preview?.rows.first { $0.id == row.id }?.isSelected ?? false }, set: { session.selectRow(row.id, selected: $0) })).accessibilityLabel("Include \(row.merchant), \(row.date), USD \(row.signedAmount.map { money($0) } ?? "invalid amount")").accessibilityIdentifier("import.include.\(row.id)").disabled(!row.isReady); ForEach(row.issues, id: \.self) { Text($0).foregroundStyle(.red) } } } }

        }.safeAreaPadding(.bottom, 32).safeAreaInset(edge: .bottom) { VStack(spacing: 12) { Button("Import \(selectedCount) \(selectedCount == 1 ? "transaction" : "transactions")") { session.commit() }.disabled(session.committing || (session.preview?.rows.filter { $0.isSelected && $0.isReady }.isEmpty ?? true)); Button("Cancel", role: .cancel) { session.cancelImport() } } .padding().frame(maxWidth: .infinity).background(.regularMaterial) }.navigationTitle("Review import") } }
        .alert("Tally Book", isPresented: Binding(get: { session.authenticationError != nil || (session.unlocked && (session.error != nil || session.receipt != nil)) }, set: { if !$0 { session.error = nil; session.receipt = nil; session.authenticationError = nil } })) { Button("OK") { session.error = nil; session.receipt = nil; session.authenticationError = nil } } message: { Text(session.authenticationError ?? (session.unlocked ? (session.error ?? session.receipt ?? "") : "")) }
    }
    func money(_ amount: Decimal) -> String {
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.minimumFractionDigits = 2; formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: amount)) ?? "Unavailable"
    }
    func transaction(_ row: FinanceCore.Transaction) -> some View { VStack(alignment: .leading, spacing: 6) { Text(row.merchant).font(.headline); Text("\(row.date) · \(session.state.accounts.first { $0.id == row.accountID }?.name ?? "Account") · USD \(money(row.signedAmount))").monospacedDigit() } }
}

private struct EncryptedBackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private struct BackupControls: View {
    @EnvironmentObject private var session: MobileSession
    @State private var password = ""
    @State private var choosing = false
    @State private var exporting = false
    @State private var encrypted: EncryptedBackupFile?
    @State private var removing = false
    @State private var token = UUID()
    @State private var recovering = false

    var body: some View {
        Section("Encrypted backup") {
            SecureField("Backup password", text: $password)
            Button("Save phone backup") {
                do {
                    encrypted = try EncryptedBackupFile(bytes: session.encryptedBackup(password: password))
                    password = ""
                    exporting = true
                } catch { session.error = error.localizedDescription }
            }
            Button("Open a Mac or phone backup") {
                token = session.sessionToken
                choosing = true
            }
            Text("On your Mac, save an encrypted backup and transfer the .tallybook file to your iPhone. Open it here with its backup password.")
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            guard session.unlocked, session.sessionToken == token else { return }
            defer { password = "" }
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 512_000_000 else {
                    throw VaultError.message("Backup exceeds supported size.")
                }
                let document = try PortableBackup.decrypt(Data(contentsOf: url, options: .mappedIfSafe), password: password)
                try session.saveCompanion(document)
            } catch { session.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: encrypted, contentType: .data,
                      defaultFilename: "TallyBook-" + FinanceDate.today + ".tallybook") { result in
            encrypted = nil
            if case .failure(let failure) = result { session.error = failure.localizedDescription }
        }
        if let snapshot = session.companion {
            let document = snapshot.document
            Section("Read-only backup") {
                Text(document.state.householdName)
                Text("Source device: \(document.backupSourceDevice ?? "Unavailable for older backup")")
                Text("Environment: \(document.environmentID)")
                Text("Revision \(document.revision) · Last imported \(snapshot.importedAt.formatted())")
                if let saved = document.backupCreatedAt { Text("Backup saved \(saved.formatted())") }
                else { Text("Save date unavailable for this older backup.") }
                Text("This copy reflects the ledger when the backup was saved.")
                ForEach(document.state.accounts) { account in Text(account.name) }
                NavigationLink("Browse \(document.state.transactions.count) transactions") {
                    List(document.state.transactions.sorted { $0.date > $1.date }) { row in
                        VStack(alignment: .leading) {
                            Text(row.merchant)
                            Text("\(row.date) · \(document.state.accounts.first(where: { $0.id == row.accountID })?.currency ?? document.state.currency) \(NSDecimalNumber(decimal: row.signedAmount).stringValue)")
                        }
                    }.navigationTitle("Backup transactions")
                }
                Button("Recover into empty phone ledger") { recovering = true }
                Button("Remove saved copy", role: .destructive) { removing = true }
                    .confirmationDialog("Remove the saved companion copy from this phone?", isPresented: $removing) {
                        Button("Remove copy", role: .destructive) {
                            do { try session.removeCompanion() } catch { session.error = error.localizedDescription }
                        }
                    }
            }
            .confirmationDialog("Recover this backup into your empty phone ledger?", isPresented: $recovering) {
                Button("Recover ledger") {
                    do {
                        try session.recover(document)
                        session.receipt = "Ledger recovered."
                    } catch { session.error = error.localizedDescription }
                }
            }
        }
    }
}
