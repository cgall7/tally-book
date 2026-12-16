import Foundation
import FinanceCore
import LocalAuthentication
import Combine
import CryptoKit

/// USD entry uses the device's separators and at most two fractional digits.
/// Validate the complete string before Decimal, which accepts numeric prefixes.
enum PhoneAmount {
    static func parse(_ input: String, locale: Locale = .current, purchase: Bool = false) -> Decimal? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 128 else { return nil }
        let format = NumberFormatter()
        format.locale = locale
        format.numberStyle = .decimal
        let negative = text.hasPrefix("-") || text.hasPrefix("−")
        if negative || text.hasPrefix("+") { text.removeFirst() }
        if purchase && negative { return nil }

        let parts = text.components(separatedBy: format.decimalSeparator ?? ".")
        guard parts.count <= 2 else { return nil }
        func digits(_ string: String) -> String? {
            var result = ""
            for scalar in string.unicodeScalars {
                guard scalar.properties.numericType == .decimal, let value = scalar.properties.numericValue else { return nil }
                result += String(Int(value))
            }
            return result
        }

        var integer = parts[0]
        let separator = format.groupingSeparator ?? ""
        if !separator.isEmpty && separator.allSatisfy(\.isWhitespace) {
            for space in [" ", "\u{00A0}", "\u{202F}"] {
                integer = integer.replacingOccurrences(of: space, with: separator)
            }
        }
        let groups = separator.isEmpty ? [integer] : integer.components(separatedBy: separator)
        if groups.count > 1 {
            let primary = format.groupingSize
            let secondary = format.secondaryGroupingSize > 0 ? format.secondaryGroupingSize : primary
            guard primary > 0, secondary > 0, groups.last?.count == primary,
                  (1...secondary).contains(groups[0].count),
                  groups.dropFirst().dropLast().allSatisfy({ $0.count == secondary }) else { return nil }
        }
        guard let whole = digits(groups.joined()), whole.count <= (purchase ? 12 : 19) else { return nil }
        var normalized = whole.isEmpty ? "0" : whole
        if parts.count == 2 {
            guard let cents = digits(parts[1]), (1...2).contains(cents.count) else { return nil }
            normalized += "." + cents
        } else if whole.isEmpty { return nil }
        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value <= 1_000_000_000_000_000_000, !purchase || value > 0 else { return nil }
        return negative ? -value : value
    }
}

struct CompanionSnapshot: Codable {
    let document: VaultDocument
    let importedAt: Date
}

@MainActor final class MobileSession: ObservableObject {
    @Published private(set) var companion: CompanionSnapshot?
    @Published var state = FinanceState()
    @Published var error: String?
    @Published var authenticationError: String?
    var sessionToken: UUID { generation }
    @Published var preview: ImportPreview?
    @Published var unlocked = false
    @Published var committing = false
    @Published var receipt: String?
    private var store: VaultStore?
    var revision: Int { store?.document.revision ?? -1 }
    struct QuickChange: Identifiable {
        let id: String
        let month: String
        let label: String
    }
    private var lastChange: QuickChange?
    var recentCheckIn: QuickChange? {
        guard let lastChange, store?.document.history.last?.id == lastChange.id else { return nil }
        return lastChange
    }
    private var generation = UUID()
    private var previewGeneration: UUID?
    private var sourceURL: URL?
    #if targetEnvironment(simulator)
    private var environmentID: String { ProcessInfo.processInfo.arguments.contains("--mobile-evidence") ? "simulator-evidence" : "iphone-local" }
    #else
    private let environmentID = "iphone-local"
    #endif
    private var root: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(environmentID == "simulator-evidence" ? "TallyBookEvidence" : "TallyBook", isDirectory: true) }
    func unlock() async {
        let expected = generation
        do {
            let context = LAContext()
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your local ledger") else { return }
            guard expected == generation else { return }
            try open()
        } catch { if expected == generation { authenticationError = error.localizedDescription } }
    }
    private func open() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var url = root
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try url.setResourceValues(values)
        let database = root.appendingPathComponent("vault.sqlite")
        let exists = FileManager.default.fileExists(atPath: database.path)
        let key: Data
        if exists { key = try KeychainKeys.read(for: environmentID) }
        else { key = try KeychainKeys.random(); try KeychainKeys.store(key, for: environmentID) }
        store = try VaultStore(url: database, environmentID: environmentID, key: key, initial: exists ? nil : FinanceState())
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: database.path)
        if FileManager.default.fileExists(atPath: companionURL.path) {
            do {
                let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: companionURL))
                let bytes = try AES.GCM.open(sealed, using: companionKey(key))
                companion = try JSONDecoder().decode(CompanionSnapshot.self, from: bytes)
            } catch { self.error = "The saved companion copy could not be opened." }
        }
        state = store!.document.state; unlocked = true; generation = UUID()
    }
    private var companionURL: URL { root.appendingPathComponent("companion.sealed") }

    private func companionKey(_ key: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), info: Data("TallyBook companion v1".utf8), outputByteCount: 32)
    }

    func saveCompanion(_ document: VaultDocument) throws {
        guard unlocked else { throw VaultError.message("Unlock your ledger first.") }
        if FileManager.default.fileExists(atPath: companionURL.path) {
            guard companion?.document.environmentID == document.environmentID else {
                throw VaultError.message("This backup belongs to a different environment. Remove the saved companion copy before switching.")
            }
        }
        let next = CompanionSnapshot(document: document, importedAt: Date())
        let key = companionKey(try KeychainKeys.read(for: environmentID))
        let bytes = try JSONEncoder().encode(next)
        guard let sealed = try AES.GCM.seal(bytes, using: key).combined else { throw VaultError.message("Could not seal the companion copy.") }
        try sealed.write(to: companionURL, options: [.atomic, .completeFileProtection])
        companion = next
    }

    func removeCompanion() throws {
        guard unlocked else { throw VaultError.message("Unlock your ledger first.") }
        try FileManager.default.removeItem(at: companionURL)
        companion = nil
    }

    func lock() { lastChange = nil; companion = nil; error = nil; receipt = nil; authenticationError = nil; sourceURL = nil; preview = nil; previewGeneration = nil; state = FinanceState(); store = nil; unlocked = false; generation = UUID() }
    func addAccount(name: String, kind: AccountKind, balance: String, date: String) {
        perform {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw VaultError.message("Enter an account name.") }
            guard let store else { throw VaultError.message("Unlock the ledger first.") }
            guard let amount = PhoneAmount.parse(balance), ImportEngine.isISODate(date) else { throw VaultError.message("Enter a valid starting balance and choose a date.") }
            try store.mutate(label: "Add account") { $0.accounts.append(Account(name: name, kind: kind, openingBalance: amount, openingDate: date)) }
            state = store.document.state
        }
    }
    var purchaseAccounts: [Account] {
        state.accounts.filter { !$0.isArchived && $0.currency == "USD" && $0.valuationMode == .ledger && $0.openingDate <= FinanceDate.today }
    }

    func addPurchase(amount: Decimal, merchant: String, day: String, accountID: String, categoryID: String, token: UUID) throws {
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store, unlocked, generation == token,
              let account = purchaseAccounts.first(where: { $0.id == accountID }),
              !name.isEmpty, amount > 0, ImportEngine.isISODate(day), day <= FinanceDate.today else {
            throw VaultError.message("Reopen this purchase and check the account, name, date and amount.")
        }
        guard day >= account.openingDate else { throw VaultError.message("Choose a date on or after the opening balance date.") }
        try store.mutate(label: "Add purchase") { book in
            if !categoryID.isEmpty {
                guard book.spendingCategories.contains(where: { $0.id == categoryID }) else {
                    throw VaultError.message("Choose a current expense category.")
                }
                book.installStarterCategoriesIfNeeded()
            }
            book.transactions.append(.init(accountID: accountID, date: day, merchant: name, amount: amount,
                                           categoryID: categoryID.isEmpty ? nil : categoryID))
        }
        state = store.document.state
    }

    func review(_ row: FinanceCore.Transaction) -> SpendingReview {
        SpendingReview(entry: row, state: state, environmentID: environmentID)
    }

    func categorize(_ review: SpendingReview, category: FinanceCore.Category, remember: Bool, token: UUID) throws {
        guard let store, unlocked, token == generation else {
            throw VaultError.message("Unlock and reopen this purchase.")
        }
        let result = try store.mutate(label: "Categorize purchase") { state in
            try review.apply(category: category, remember: remember, in: &state, environmentID: environmentID)
        }
        lastChange = QuickChange(id: result.changeID, month: FinanceDate.month(review.entry.date),
                                 label: "\(review.entry.merchant) · \(category.name)" + (remember ? " · Remembered" : ""))
        state = store.document.state
    }

    func saveTarget(original: EverydayBudget?, proposed: EverydayBudget?, month: String,
                    token: UUID, revision: Int) throws {
        try checkIn(label: proposed == nil ? "Everyday budget removed" : "Everyday budget saved",
                    month: month, token: token, revision: revision) {
            try EverydayBudget.replace(original, with: proposed, month: month, in: &$0)
        }
    }

    func match(_ check: StatementCheck, month: String, token: UUID, revision: Int) throws {
        try checkIn(label: "\(check.account.name) · Statement matched", month: month, token: token, revision: revision) {
            try check.record(in: &$0)
        }
    }

    private func checkIn(label: String, month: String, token: UUID, revision: Int,
                         apply: (inout FinanceState) throws -> Void) throws {
        guard let store, unlocked, generation == token, self.revision == revision else {
            throw VaultError.message("Your book changed. Reopen this month and try again.")
        }
        let result = try store.mutate(label: label, apply)
        lastChange = QuickChange(id: result.changeID, month: month, label: label)
        state = store.document.state
    }

    func undoCheckIn(_ change: QuickChange) {
        perform {
            guard let store, unlocked, recentCheckIn?.id == change.id else {
                throw VaultError.message("This is no longer the latest change.")
            }
            try store.undo(changeID: change.id)
            lastChange = nil
            state = store.document.state
        }
    }

    func encryptedBackup(password: String) throws -> Data {
        guard let store, unlocked else { throw VaultError.message("Unlock the ledger first.") }
        return try PortableBackup.encrypt(store.document, password: password)
    }

    func canRecover(_ document: VaultDocument) -> Bool {
        unlocked && document.environmentID == environmentID && store?.document.revision == 0 && state == FinanceState()
    }

    func recover(_ document: VaultDocument) throws {
        guard let store, unlocked else { throw VaultError.message("Unlock the ledger first.") }
        guard document.environmentID == environmentID else { throw VaultError.message("Use a phone backup for recovery. Mac backups open as read-only companion copies.") }
        try store.restoreEmptyLedger(from: document)
        state = store.document.state
    }

    func stage(url: URL, accountID: String) {
        perform {
            guard let store, unlocked else { throw VaultError.message("Unlock the ledger first.") }
            guard ["csv", "ofx", "qfx"].contains(url.pathExtension.lowercased()) else { throw VaultError.message("Choose CSV, OFX or QFX.") }
            let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            preview = ImportEngine.review(try ImportEngine.preview(url: url, accountID: accountID, environmentID: environmentID, mapping: store.document.importMappings[accountID]), in: store.document.state)
            previewGeneration = generation
            sourceURL = url
        }
    }
    func receiveFile(_ result: Result<URL, Error>, accountID: String, token: UUID) {
        guard unlocked, token == generation else { return }
        switch result {
        case .success(let url): stage(url: url, accountID: accountID)
        case .failure(let failure): error = failure.localizedDescription
        }
    }
    func remap(_ mapping: CSVMapping) {
        guard let sourceURL, let preview else { return }
        perform {
            guard unlocked, previewGeneration == generation, let store else { throw VaultError.message("Import session expired.") }
            let access = sourceURL.startAccessingSecurityScopedResource()
            defer { if access { sourceURL.stopAccessingSecurityScopedResource() } }
            self.preview = ImportEngine.review(try ImportEngine.preview(url: sourceURL, accountID: preview.accountID, environmentID: environmentID, mapping: mapping), in: store.document.state)
        }
    }
    func cancelImport() { preview = nil; previewGeneration = nil; sourceURL = nil }
    func selectRow(_ id: String, selected: Bool) {
        guard let index = preview?.rows.firstIndex(where: { $0.id == id }),
              !selected || preview?.rows[index].isReady == true else { return }
        preview?.rows[index].isSelected = selected
    }
    func commit() {
        guard !committing else { return }
        committing = true
        defer { committing = false }
        perform {
            guard let store, unlocked, let preview, previewGeneration == generation else { throw VaultError.message("This import session expired. Select the file again.") }
            try store.mutate(label: "Import statement", mappingKey: preview.accountID, mapping: preview.mapping) { state in
                let current = ImportEngine.review(preview, in: state)
                guard current == preview else { throw VaultError.message("Ledger changed. Review the file again.") }
                _ = try ImportEngine.commit(current, into: &state, environmentID: environmentID)
            }
            state = store.document.state; cancelImport(); receipt = "Import saved. Ledger contains \(state.transactions.count) transactions."
        }
    }
    #if targetEnvironment(simulator)
    func runEvidence() {
        guard ProcessInfo.processInfo.arguments.contains("--mobile-evidence") else { return }
        do {
            if ProcessInfo.processInfo.arguments.contains("--reset-evidence") {
                try? FileManager.default.removeItem(at: root)
                KeychainKeys.remove(for: environmentID)
            }
            try open()
            if ProcessInfo.processInfo.arguments.contains("--amount-evidence") {
                let cases: [(String, String, Decimal?)] = [
                    ("en_US", "1,250.50", 1250.50), ("en_US", "-1,250.50", -1250.50),
                    ("en_US", "0", 0), ("en_US", ".50", 0.50), ("en_US", "1,2", nil),
                    ("en_US", "12,34.50", nil), ("en_US", "1,250.500", nil),
                    ("en_US", "1.250,50", nil), ("en_US", "12abc", nil), ("en_US", "1e3", nil),
                    ("en_US", "1.2.3", nil), ("en_US", "1.", nil), ("en_US", "", nil),
                    ("en_US", "1 2", nil), ("en_US", "1,,250", nil), ("en_US", "--1", nil),
                    ("de_DE", "1.250,50", 1250.50), ("de_DE", "12,30", 12.30),
                    ("de_DE", "1,250.50", nil), ("de_DE", "12.30", nil), ("de_DE", "0,001", nil),
                    ("fr_FR", "1\u{202f}250,50", 1250.50), ("fr_FR", "1 250,50", 1250.50),
                    ("ar_EG", "١٢٫٣٠", 12.30)
                ]
                for (region, input, expected) in cases {
                    let locale = Locale(identifier: region)
                    guard PhoneAmount.parse(input, locale: locale) == expected,
                          PhoneAmount.parse(input, locale: locale, purchase: true) == expected.flatMap({ $0 > 0 ? $0 : nil }) else {
                        throw VaultError.message("Incorrect amount in \(region) for \(input)")
                    }
                }
                addAccount(name: "Bad balance", kind: .checking, balance: "12xyz", date: FinanceDate.today)
                guard error != nil, state.accounts.isEmpty else { throw VaultError.message("Saved an invalid balance") }
                error = nil
                addAccount(name: "Valid balance", kind: .checking, balance: "1,250.50", date: FinanceDate.today)
                lock()
                try open()
                guard state.accounts.count == 1, state.accounts.first?.openingBalance == 1250.50 else {
                    throw VaultError.message("Wrong saved balance")
                }
                receipt = "Amount checks passed"
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--empty-evidence") { return }
            if ProcessInfo.processInfo.arguments.contains("--spending-evidence") {
                guard let store, state.transactions.isEmpty else { return }
                let today = FinanceDate.today
                let start = BookDate.monthStart(today)
                let grouped = ProcessInfo.processInfo.arguments.contains("--grouped-evidence")
                let matched = ProcessInfo.processInfo.arguments.contains("--matched-evidence")
                let partial = ProcessInfo.processInfo.arguments.contains("--partial-evidence")
                let opening = matched || partial ? BookDate.adding(-1, .month, to: start) : start
                var entries: [(String, Int, String?, Int)] = [
                    ("Millstone Market", 4870, nil, 13), ("Orchard Co-op", 38720, "groceries", 12),
                    ("Oak Street Café", 19640, "dining", 10), ("City Electric", 12500, "housing", 9),
                    ("Field Books", 13730, "shopping", 8), ("Field Books refund", -1000, "shopping", 7),
                    ("Maple Apartments", grouped ? 35000 : 40000, "housing", 1)
                ]
                if grouped {
                    entries += [("City Bus", 3000, "transport", 4), ("Museum", 2000, "family", 5)]
                }
                try store.mutate(label: "Fictional spending") { book in
                    book.accounts = [Account(id: "bank", name: "Checking", kind: .checking, openingBalance: 5000, openingDate: opening),
                                     Account(id: "card", name: "Credit card", kind: .creditCard, openingBalance: 0, openingDate: opening)]
                    book.installStarterCategoriesIfNeeded()
                    for (merchant, cents, category, day) in entries {
                        book.transactions.append(.init(accountID: category == nil ? "card" : "bank",
                            date: min(today, BookDate.adding(day - 1, to: start)), merchant: merchant,
                            amount: Decimal(cents) / 100, categoryID: category))
                    }
                    book.transactions.append(.init(accountID: "bank", date: today, merchant: "Card payment",
                                                   amount: 48.70, kind: .transfer, destinationAccountID: "card"))
                    book.transactions.append(.init(accountID: "card", date: today, merchant: "Pending café", amount: 12, status: .pending))
                    if matched || partial {
                        for (id, cents) in [("groceries", 43590), ("housing", 52500), ("dining", 29640), ("shopping", 17030)] {
                            book.transactions.append(.init(accountID: "bank", date: opening, merchant: id == "dining" ? "Park Café" : "Prior " + id,
                                                           amount: Decimal(cents) / 100, categoryID: id))
                        }
                    }
                    if ProcessInfo.processInfo.arguments.contains("--split-evidence") {
                        book.transactions.append(.init(accountID: "bank", date: today, merchant: "Split market", amount: 21.30,
                                                      splits: [.init(categoryID: "groceries", amount: 9.30), .init(categoryID: "dining", amount: 12)]))
                    }
                }
                if matched || partial {
                    try store.mutate(label: "Fictional statements") { book in
                        for account in book.accounts {
                            let end = account.id == "card" && partial ? BookDate.adding(-1, to: start) : today
                            let balance = FinanceEngine.balance(account, in: book, asOf: end)
                            try StatementCheck(account: account, start: opening, end: end, closing: balance, confirmed: true)
                                .record(in: &book)
                        }
                    }
                }
                state = store.document.state
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--companion-evidence") {
                var mac = VaultDocument(environmentID: "fictional-mac", state: FinanceState(householdName: "Fictional Mac"))
                mac.backupCreatedAt = Date()
                mac.backupSourceDevice = "Fixture Mac"
                try saveCompanion(mac)
                let original = try Data(contentsOf: companionURL)
                mac.environmentID = "other-environment"
                do { try saveCompanion(mac) } catch { /* Source mismatch must preserve bytes. */ }
                guard try Data(contentsOf: companionURL) == original else { throw VaultError.message("Wrong source replaced snapshot") }
                lock()
                guard companion == nil else { throw VaultError.message("Lock retained companion") }
                try open()
                guard companion?.document.environmentID == "fictional-mac", state == FinanceState() else { throw VaultError.message("Companion did not reopen independently") }
                return
            }
            if !ProcessInfo.processInfo.arguments.contains("--reset-evidence"), state.transactions.count > 1 { return }
            if state.accounts.isEmpty { addAccount(name: "Fictional checking", kind: .checking, balance: "0", date: "2026-01-01") }
            guard let account = state.accounts.first else { throw VaultError.message("Fixture account failed") }
            let file = root.appendingPathComponent("fixture.csv")
            try "Date,Description,Amount\n09/18/2026,Kimberton Whole Foods,-6.07\n".write(to: file, atomically: true, encoding: .utf8)
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
            try "Date,Description,Amount\n10/02/2026,Files fixture,-9.25\n".write(to: documents.appendingPathComponent("CSV_SAMPLE.csv"), atomically: true, encoding: .utf8)
            let ofx = "OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><ACCTID>FAKE</BANKACCTFROM><BANKTRANLIST><STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261003<TRNAMT>-10.25<FITID>mobile-fixture<NAME>Files OFX fixture</STMTTRN></BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>"
            for ext in ["ofx", "qfx"] { try ofx.write(to: documents.appendingPathComponent("\(ext.uppercased())_SAMPLE.\(ext)"), atomically: true, encoding: .utf8) }
            let before = state.transactions.count
            stage(url: file, accountID: account.id)
            cancelImport()
            guard state.transactions.count == before else { throw VaultError.message("Cancel mutated state") }
            stage(url: file, accountID: account.id); commit()
            guard state.transactions.count == 1 else { throw VaultError.message("Import failed") }
            stage(url: file, accountID: account.id); commit()
            guard state.transactions.count == 1 else { throw VaultError.message("Reimport duplicated") }
            error = nil; receipt = nil; cancelImport(); lock(); try open()
            guard state.transactions.count == 1 else { throw VaultError.message("Reopen lost records") }
            if ProcessInfo.processInfo.arguments.contains("--screen-review") {
                let reviewFile = root.appendingPathComponent("review.csv")
                let invalidRow = ProcessInfo.processInfo.arguments.contains("--invalid-row-evidence") ? "10/01/2026,Invalid row,wrong\n" : ""
                try "Date,Description,Amount\n10/01/2026,Fictional cafe,-12.50\n\(invalidRow)".write(to: reviewFile, atomically: true, encoding: .utf8)
                stage(url: reviewFile, accountID: account.id)
            }
            let oldToken = generation
            receipt = "Private count"; error = "Private file"; sourceURL = file
            lock()
            receiveFile(.failure(VaultError.message("Stale failure")), accountID: account.id, token: oldToken)
            receiveFile(.success(file), accountID: account.id, token: oldToken)
            guard receipt == nil, error == nil, sourceURL == nil, preview == nil, !unlocked else { throw VaultError.message("Lock retained private state") }
            try open()
            receiveFile(.failure(VaultError.message("Stale after reopen")), accountID: account.id, token: oldToken)
            guard error == nil else { throw VaultError.message("Old picker published after reopen") }
            if ProcessInfo.processInfo.arguments.contains("--screen-review") {
                stage(url: root.appendingPathComponent("review.csv"), accountID: account.id)
            }
            try "PASS lock clearing and stale picker rejection; native MobileSession stage/cancel/import/reimport/reopen; Files picker and authentication bypassed for isolated simulator fixture".write(to: root.appendingPathComponent("evidence.txt"), atomically: true, encoding: .utf8)
        } catch { self.error = error.localizedDescription }
    }
    #endif
    private func perform(_ body: () throws -> Void) { do { try body() } catch { self.error = error.localizedDescription } }
}
