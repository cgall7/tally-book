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
        }.tint(PhoneStyle.accent).onChange(of: phase) { _, next in if next == .background { session.lock() } } }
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
            .accessibilityIdentifier("account.calendar-cancel")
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
    @State private var anotherAccount = false
    @State private var importAccountID = ""
    @State private var pickerToken = UUID()
    private func openAccounts() {
        anotherAccount = false
        morePath = [.accounts]
        tab = 2
    }

    private var addAccountButton: some View {
        Button {
            session.addAccount(name: name, kind: kind, balance: balance, date: FinanceDate.localDay(balanceDate))
            if session.error == nil {
                accountField = nil
                name = ""
                balance = ""
                balanceDate = Date()
                kind = .checking
                anotherAccount = false
                accountID = session.state.accounts.last?.id ?? ""
            }
        } label: {
            Text("Add account").frame(maxWidth: .infinity, minHeight: 36)
        }
        .primaryPhoneAction()
        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || balance.isEmpty)
    }

    private var destination: String {
        let active = session.state.accounts.filter { !$0.isArchived && $0.valuationMode == .ledger }
        if active.count == 1 { return active[0].id }
        return active.contains { $0.id == accountID } ? accountID : ""
    }

    private var accountForm: some View {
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
        } footer: {
            Text(kind.isLiability
                 ? "Enter what you owed as a negative balance before the first transaction on this date."
                 : "Use the balance before the first transaction on this date. Enter 0 if the account was empty.")
                .foregroundStyle(PhoneStyle.muted)
        }
    }

    private var accountActions: some View {
        Section {
            if session.state.accounts.count > 1 {
                Picker("Destination", selection: $accountID) {
                    Text("Choose account").tag("")
                    ForEach(session.state.accounts.filter { !$0.isArchived && $0.valuationMode == .ledger }) {
                        Text($0.name).tag($0.id)
                    }
                }
                .accessibilityLabel("Destination")
                .accessibilityValue(Text(session.state.accounts.first { $0.id == destination }?.name ?? "Choose account"))
                .accessibilityIdentifier("import.destination")
            }
            if !session.purchaseAccounts.isEmpty {
                Button { addingPurchase = true } label: {
                    Label("Add purchase", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.accessibilityIdentifier("accounts.purchase")
            }
            Button {
                importAccountID = destination
                pickerToken = session.sessionToken
                selectingFile = true
            } label: {
                Label("Import statement", systemImage: "arrow.down.doc")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.disabled(destination.isEmpty).accessibilityIdentifier("accounts.import")
        } footer: {
            Text("Review CSV, OFX or QFX files on this iPhone before saving.")
                .foregroundStyle(PhoneStyle.muted)
        }
        .listRowBackground(PhoneStyle.card)
    }

    private var accounts: some View {
        let firstAccount = session.state.accounts.isEmpty
        let showForm = firstAccount || anotherAccount
        return Form {
            if showForm {
                accountForm
                if accountField == nil {
                    addAccountButton.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            } else {
                if session.state.accounts.count > 1 { accountActions }
                Section {
                    ForEach(session.state.accounts) { account in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(account.name).font(.headline)
                            Text(account.openingBalance, format: .currency(code: account.currency))
                                .font(.title2.weight(.medium)).monospacedDigit()
                            Text("Starting balance · \(BookDate.label(account.openingDate))")
                                .font(.subheadline).foregroundStyle(PhoneStyle.muted)
                        }.padding(.vertical, 5)
                    }
                } header: {
                    Label("On this iPhone", systemImage: "iphone").foregroundStyle(PhoneStyle.muted)
                }.listRowBackground(PhoneStyle.card)
                if session.state.accounts.count == 1 { accountActions }
                Button {
                    anotherAccount = true
                } label: {
                    Label("Add another account", systemImage: "building.columns").frame(minHeight: 44)
                }.listRowBackground(Color.clear)
            }
        }
        .id(showForm)
        .phonePage()
        .navigationBarBackButtonHidden(anotherAccount)
        .navigationTitle(firstAccount ? "First account" : anotherAccount ? "Add account" : "Accounts")
        .toolbar {
            if anotherAccount {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        accountField = nil
                        name = ""; balance = ""; kind = .checking; balanceDate = Date()
                        anotherAccount = false
                    }.accessibilityIdentifier("account.cancel-new")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if showForm && accountField != nil {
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
                    QuickPurchase(token: session.sessionToken, suggestedAccount: tab == 2 ? destination : "") { month in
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
                anotherAccount = false
                importAccountID = ""
                selectingFile = false
            }
        }
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.commaSeparatedText, .data]) { result in
            session.receiveFile(result, accountID: importAccountID, token: pickerToken)
        }
        .sheet(isPresented: Binding(get: { session.preview != nil }, set: { showing in
            if !showing { session.cancelImport() }
        })) {
            PhoneImportReview().environmentObject(session)
        }
        .alert("Tally Book", isPresented: Binding(get: { session.authenticationError != nil || (session.unlocked && session.preview == nil && (session.error != nil || session.receipt != nil)) }, set: { if !$0 { session.error = nil; session.receipt = nil; session.authenticationError = nil } })) { Button("OK") { session.error = nil; session.receipt = nil; session.authenticationError = nil } } message: { Text(session.authenticationError ?? (session.unlocked ? (session.error ?? session.receipt ?? "") : "")) }
    }
}

// Keep the destination and the actual transactions in view together. The
// mapping editor works on a draft, with no import button until review resumes.
private struct PhoneImportReview: View {
    @EnvironmentObject private var session: MobileSession
    @State private var editing = false

    var body: some View {
        NavigationStack {
            if let preview = session.preview {
                if editing, let mapping = preview.mapping {
                    Form {
                        MappingEditor(mapping: mapping)
                        if !preview.headers.isEmpty {
                            Section("Columns in this file") {
                                Text(preview.headers.joined(separator: " · ")).foregroundStyle(PhoneStyle.muted)
                            }
                        }
                    }.phonePage().navigationTitle("CSV settings")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Back") { editing = false }
                            }
                        }
                } else {
                    entries(preview)
                }
            }
        }
        .tint(PhoneStyle.accent)
        .onChange(of: session.preview?.id) { editing = false }
        .alert("Check the statement", isPresented: Binding(get: { session.error != nil },
                                                          set: { if !$0 { session.error = nil } })) {
            Button("OK") { session.error = nil }
        } message: { Text(session.error ?? "") }
    }

    private func entries(_ preview: ImportPreview) -> some View {
        let destination = session.state.accounts.first { $0.id == preview.accountID }
        let count = preview.selectedRecordCount
        let enabled = !session.committing && destination != nil && preview.canCommit
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(destination?.name ?? "Account unavailable").font(.headline)
                    Text(preview.fileName).font(.subheadline).foregroundStyle(PhoneStyle.muted)
                }.padding(.vertical, 3)
                if let mapping = preview.mapping {
                    Button { editing = true } label: {
                        HStack {
                            ViewThatFits(in: .horizontal) {
                                HStack {
                                    Text("CSV settings").fixedSize()
                                    Spacer()
                                    Text(dateOrder(mapping)).foregroundStyle(PhoneStyle.muted).fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("CSV settings")
                                    Text(dateOrder(mapping)).font(.subheadline).foregroundStyle(PhoneStyle.muted)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("import.settings")
                }
            } header: {
                Text("Destination account").foregroundStyle(PhoneStyle.muted)
            }.listRowBackground(PhoneStyle.card)

            Section {
                if preview.unresolvedCount > 0 {
                    Text("Check the flagged entries before importing. Correct the file or exclude those entries.")
                        .font(.callout).foregroundStyle(PhoneStyle.gold)
                }
                if preview.rows.isEmpty {
                    Text("No transactions found. Check the file and its columns.").foregroundStyle(PhoneStyle.muted)
                }
                ForEach(preview.rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        Toggle(isOn: Binding(get: { row.isSelected }, set: { session.selectRow(row.id, selected: $0) })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.merchant.isEmpty ? "Missing merchant" : row.merchant).font(.headline)
                                Text(row.signedAmount?.formatted(.currency(code: "USD")) ?? "Invalid amount")
                                    .monospacedDigit().fontWeight(.medium)
                                Text(ImportEngine.isISODate(row.date) ? BookDate.label(row.date) : "Check date")
                                    .font(.subheadline).foregroundStyle(PhoneStyle.muted)
                                if row.isPending { Text("Pending").font(.subheadline).foregroundStyle(PhoneStyle.gold) }
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityLabel("Include \(row.merchant), \(BookDate.label(row.date)), \(row.signedAmount?.formatted(.currency(code: "USD")) ?? "invalid amount")\(row.isPending ? ", pending" : "")")
                        .accessibilityIdentifier("import.include.\(row.id)")
                        .disabled(!row.isReady && !row.isSelected)
                        ForEach(row.issues.indices, id: \.self) { index in
                            Text(row.issues[index]).font(.callout).foregroundStyle(PhoneStyle.gold)
                        }
                    }.padding(.vertical, 4)
                }
            } header: {
                Text("Transactions").foregroundStyle(PhoneStyle.muted)
            }.listRowBackground(PhoneStyle.card)
            if !preview.warnings.isEmpty {
                Section("File details") {
                    ForEach(preview.warnings.indices, id: \.self) { index in
                        Text(preview.warnings[index]).font(.callout).foregroundStyle(PhoneStyle.muted)
                    }
                }.listRowBackground(PhoneStyle.card)
            }
        }
        .phonePage().navigationTitle("Review import")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { session.cancelImport() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { session.commit() } label: {
                Text("Import \(count) \(count == 1 ? "transaction" : "transactions")")
                    .font(.headline).multilineTextAlignment(.center)
                    .foregroundStyle(enabled ? PhoneStyle.onAccent : PhoneStyle.muted)
                    .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 5)
                    .background(enabled ? PhoneStyle.accent : PhoneStyle.card, in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!enabled)
            .padding(.horizontal, 16).padding(.vertical, 8).background(PhoneStyle.page)
        }
    }

    private func dateOrder(_ mapping: CSVMapping) -> String {
        let order: String
        switch mapping.dateFormat {
        case "MM/dd/yyyy": order = "Month first"
        case "dd/MM/yyyy": order = "Day first"
        case "yyyy-MM-dd": order = "Year first"
        default: order = mapping.dateFormat
        }
        return order + (mapping.invertSign ? " · Signs reversed" : "")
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
