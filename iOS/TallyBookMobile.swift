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
private struct OpeningDateField: View {
    @Binding var date: Date
    let onOpen: () -> Void
    @State private var open = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var heightClass
    private var needsSheet: Bool { textSize.isAccessibilitySize || heightClass == .compact }

    private var calendar: Calendar {
        var system = Calendar(identifier: .gregorian)
        system.locale = .current
        return system
    }

    var body: some View {
        let key = FinanceDate.localDay(date)
        let title = calendar.isDateInToday(date) ? "Today · " + BookDate.label(key, year: false) : BookDate.label(key)
        Button {
            onOpen()
            open = true
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Balance date")
                    Spacer(minLength: 10)
                    dateLabel(title).fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Balance date")
                    dateLabel(title)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Balance date")
        .accessibilityValue(BookDate.spoken(key))
        .accessibilityIdentifier("account.balance-date")
        .popover(isPresented: $open) {
            if needsSheet {
                ScrollView {
                    calendarContents
                }
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.height(565), .large])
                .presentationDragIndicator(.visible)
                .safeAreaPadding(.top, 20)
            } else {
                calendarContents
                    .frame(idealWidth: 340)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private var calendarContents: some View {
        let first = calendar.date(from: DateComponents(year: 1900, month: 1, day: 1))!
        let last = calendar.date(from: DateComponents(year: 2200, month: 12, day: 31, hour: 23, minute: 59, second: 59))!
        return VStack(spacing: 0) {
            DatePicker("Balance date", selection: Binding(get: { date }, set: { choice in
                date = choice
                open = false
            }), in: first...last, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .environment(\.calendar, calendar)
                .labelsHidden()
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack { todayButton; Spacer(minLength: 16); cancelButton }
                VStack(spacing: 8) { todayButton; cancelButton }
            }.padding(.horizontal, 10).frame(minHeight: 52)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.top, 6)
    }

    private var todayButton: some View {
        Button("Today") { date = Date(); open = false }.fixedSize().accessibilityIdentifier("account.today")
    }

    private var cancelButton: some View {
        Button("Cancel", role: .cancel) { open = false }.fixedSize()
    }

    private func dateLabel(_ title: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "calendar")
            Text(title)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.tint)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct MobileRoot: View {
    @EnvironmentObject var session: MobileSession
    @State private var filter: PhoneFilter?
    @State private var spendingMonth: String?
    @State private var addingPurchase = false
    private enum Route: Hashable { case accounts, backups }
    #if targetEnvironment(simulator)
    @State private var morePath: [Route] = ProcessInfo.processInfo.arguments.contains("--screen-accounts") ? [.accounts] : []
    @State private var tab = ProcessInfo.processInfo.arguments.contains("--screen-accounts") ? 2 : (ProcessInfo.processInfo.arguments.contains("--screen-transactions") ? 1 : 0)
    #else
    @State private var morePath: [Route] = []
    @State private var tab = 0
    #endif
    @State private var balance = ""
    @State private var balanceDate = Date()
    private enum AccountField { case name, balance }
    @FocusState private var accountField: AccountField?
    @State private var name = ""
    @State private var kind = AccountKind.checking
    @State private var accountID = ""
    @State private var selectingFile = false
    @State private var pickerToken = UUID()
    var selectedCount: Int { session.preview?.rows.filter { $0.isSelected && $0.isReady }.count ?? 0 }
    private func openAccounts() {
        morePath = [.accounts]
        tab = 2
    }

    private var addAccountButton: some View {
        Button {
            let firstAccount = session.state.accounts.isEmpty
            session.addAccount(name: name, kind: kind, balance: balance, date: FinanceDate.localDay(balanceDate))
            if session.error == nil {
                accountField = nil
                name = ""
                balance = ""
                balanceDate = Date()
                accountID = firstAccount ? session.state.accounts.first?.id ?? "" : ""
            }
        } label: {
            Text("Add account").frame(maxWidth: .infinity, minHeight: 36)
        }
        .primaryPhoneAction()
        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || balance.isEmpty)
    }

    private var accounts: some View {
        let firstAccount = session.state.accounts.isEmpty
        let start = session.state.transactions.isEmpty && !session.purchaseAccounts.isEmpty
        return Form {
            if !firstAccount {
                Section {
                    ForEach(session.state.accounts) { account in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(account.name).font(.headline)
                            Text("Starting balance · \(BookDate.label(account.openingDate)) · \(account.openingBalance.formatted(.currency(code: account.currency)))")
                                .font(.subheadline).monospacedDigit().foregroundStyle(PhoneStyle.muted)
                        }
                    }
                    if start {
                        Button { addingPurchase = true } label: {
                            Label("Add purchase", systemImage: "plus.circle")
                        }
                    }
                }
            }
            Section {
                TextField("Account name", text: $name, prompt: Text("Account name").foregroundStyle(PhoneStyle.muted))
                    .focused($accountField, equals: .name)
                    .submitLabel(.next).onSubmit { accountField = .balance }
                Picker("Type", selection: $kind) {
                    ForEach(AccountKind.allCases) { Text($0.displayName).tag($0) }
                }
                TextField("Starting balance (USD)", text: $balance, prompt: Text("Starting balance (USD)").foregroundStyle(PhoneStyle.muted))
                    .keyboardType(.numbersAndPunctuation)
                    .focused($accountField, equals: .balance)
                    .submitLabel(.done).onSubmit { accountField = nil }
                OpeningDateField(date: $balanceDate) { accountField = nil }
            } header: {
                if !firstAccount { Text("Add account").foregroundStyle(PhoneStyle.muted) }
            } footer: {
                Text(kind.isLiability
                     ? "Enter what you owed as a negative balance before the first transaction on this date."
                     : "Use the balance before the first transaction on this date. Enter 0 if the account was empty.")
                    .foregroundStyle(PhoneStyle.muted)
            }
            if accountField == nil {
                addAccountButton.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if !firstAccount {
                Section {
                    Picker("Destination", selection: $accountID) {
                        Text("Choose account").tag("")
                        ForEach(session.state.accounts) { Text($0.name).tag($0.id) }
                    }.accessibilityIdentifier("import.destination")
                    Button("Choose CSV / OFX / QFX") {
                        pickerToken = session.sessionToken
                        selectingFile = true
                    }.disabled(accountID.isEmpty)
                    Text("Files are processed on this iPhone. Review before saving.").font(.caption)
                } header: {
                    Text("Import statement").foregroundStyle(PhoneStyle.muted)
                }
            }
        }
        .phonePage()
        .navigationTitle(firstAccount ? "First account" : "Accounts")
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if accountField != nil {
                addAccountButton.padding(.horizontal, 16).padding(.vertical, 8)
                    .background(PhoneStyle.page)
            }
        }
    }

    var body: some View {
        Group {
            if session.unlocked {
                TabView(selection: $tab) {
                    NavigationStack {
                        PhoneHome(filter: $filter, tab: $tab, openAccounts: openAccounts, month: $spendingMonth, adding: $addingPurchase)
                    }
                    .tabItem { Label("Home", systemImage: "house") }.tag(0)
                    NavigationStack {
                        PhoneTransactions(filter: $filter) { openAccounts() }
                    }
                    .tabItem { Label("Transactions", systemImage: "list.bullet") }.tag(1)
                    NavigationStack(path: $morePath) {
                        List {
                            PhoneHeading(title: "More")
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets())
                            Section {
                                NavigationLink(value: Route.accounts) { Label("Accounts and imports", systemImage: "building.columns") }
                                NavigationLink(value: Route.backups) { Label("Backups", systemImage: "lock.doc") }
                            }
                            Section {
                                Button { session.lock() } label: { Label("Lock now", systemImage: "lock") }
                            } footer: {
                                Text("This ledger stays on this iPhone. Mac backups open separately. There’s no automatic sync.").foregroundStyle(PhoneStyle.muted)
                            }
                        }
                        .phonePage()
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .accounts: accounts
                            case .backups: Form { BackupControls() }.phonePage().navigationTitle("Backups")
                            }
                        }
                    }
                    .tabItem { Label("More", systemImage: "ellipsis.circle") }.tag(2)
                }
                .tint(PhoneStyle.accent)
                .sheet(isPresented: $addingPurchase) {
                    QuickPurchase(token: session.sessionToken) { month in
                        spendingMonth = month
                        tab = 0
                    }
                }
            } else {
                ContentUnavailableView { Label("Local ledger locked", systemImage: "lock") } description: { Text("Unlock to create or open your encrypted phone ledger.") } actions: { Button("Unlock") { Task { await session.unlock() } }.buttonStyle(.borderedProminent) }
            }
        }
        .onChange(of: session.unlocked) { _, unlocked in
            if !unlocked {
                filter = nil
                addingPurchase = false
                spendingMonth = nil
                morePath = []
                tab = 0
                name = ""
                balance = ""
                balanceDate = Date()
                kind = .checking
                accountID = ""
                selectingFile = false
            }
        }
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.commaSeparatedText, .data]) { result in
            session.receiveFile(result, accountID: accountID, token: pickerToken)
        }
        .sheet(item: $session.preview) { preview in NavigationStack { List {
            Section("Destination account") { Text(session.state.accounts.first { $0.id == preview.accountID }?.name ?? "Unavailable") }
            if let mapping = preview.mapping { MappingEditor(mapping: mapping) }
            Section("Review") { ForEach(preview.rows) { row in VStack(alignment: .leading) { Text(row.merchant); Text(BookDate.label(row.date)); Text("USD \(row.signedAmount.map { money($0) } ?? "Invalid amount")").monospacedDigit(); Toggle("Include", isOn: Binding(get: { session.preview?.rows.first { $0.id == row.id }?.isSelected ?? false }, set: { session.selectRow(row.id, selected: $0) })).accessibilityLabel("Include \(row.merchant), \(BookDate.label(row.date)), USD \(row.signedAmount.map { money($0) } ?? "invalid amount")").accessibilityIdentifier("import.include.\(row.id)").disabled(!row.isReady); ForEach(row.issues, id: \.self) { Text($0).foregroundStyle(.red) } } } }

        }.safeAreaPadding(.bottom, 32).safeAreaInset(edge: .bottom) { VStack(spacing: 12) { Button("Import \(selectedCount) \(selectedCount == 1 ? "transaction" : "transactions")") { session.commit() }.disabled(session.committing || (session.preview?.rows.filter { $0.isSelected && $0.isReady }.isEmpty ?? true)); Button("Cancel", role: .cancel) { session.cancelImport() } } .padding().frame(maxWidth: .infinity).background(.regularMaterial) }.navigationTitle("Review import") } }
        .alert("Tally Book", isPresented: Binding(get: { session.authenticationError != nil || (session.unlocked && (session.error != nil || session.receipt != nil)) }, set: { if !$0 { session.error = nil; session.receipt = nil; session.authenticationError = nil } })) { Button("OK") { session.error = nil; session.receipt = nil; session.authenticationError = nil } } message: { Text(session.authenticationError ?? (session.unlocked ? (session.error ?? session.receipt ?? "") : "")) }
    }
    func money(_ amount: Decimal) -> String {
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.minimumFractionDigits = 2; formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: amount)) ?? "Unavailable"
    }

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
    @State private var viewing = false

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
                Button("View backup") { viewing = true }
                    .fullScreenCover(isPresented: $viewing) { BackupViewer(document: document) }
                if !viewing {
                    if session.canRecover(document) {
                        Button("Recover into empty phone ledger") { recovering = true }
                    }
                    Button("Remove saved copy", role: .destructive) { removing = true }
                        .confirmationDialog("Remove the saved companion copy from this phone?", isPresented: $removing) {
                            Button("Remove copy", role: .destructive) {
                                do { try session.removeCompanion() } catch { session.error = error.localizedDescription }
                            }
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

private struct BackupViewer: View {
    @Environment(\.dismiss) private var dismiss
    let document: VaultDocument

    private var title: String {
        switch document.backupSourceDevice {
        case "iPhone": "iPhone backup · Read only"
        case nil, "": "Backup · Read only"
        default: "Mac backup · Read only"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(title, systemImage: "lock.fill").font(.headline)
                    if let saved = document.backupCreatedAt {
                        Text("Saved \(saved.formatted())")
                    } else {
                        Text("Save date unavailable")
                    }
                }
                .font(.subheadline)
                .padding(.horizontal)
                .fixedSize(horizontal: false, vertical: true)
                List {
                    Section(document.state.householdName) {
                        ForEach(document.state.accounts) { account in Text(account.name) }
                    }
                    Section("Transactions") {
                        if document.state.transactions.isEmpty { Text("No transactions in this backup.") }
                        ForEach(document.state.transactions.sorted { $0.date > $1.date }) { row in
                            let account = document.state.accounts.first { $0.id == row.accountID }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.merchant).font(.headline)
                                Text("\(BookDate.label(row.date)) · \(account?.name ?? "Account")")
                                Text(row.signedAmount, format: .currency(code: account?.currency ?? document.state.currency))
                                    .monospacedDigit()
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
