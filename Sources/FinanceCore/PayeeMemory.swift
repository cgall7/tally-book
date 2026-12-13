import Foundation

/// A payee decision the user already made, projected back onto the import staging area.
public struct PayeeGroup: Identifiable, Equatable, Sendable, Codable {
    public var id: String { key }
    public var key: String
    public var displayName: String
    public var payeeID: String?
    public var categoryID: String?
    public var kind: TransactionKind?
    public var destinationAccountID: String?
    public var rowIDs: [String]
    public var total: Decimal
    public var count: Int { rowIDs.count }
    public var isRemembered: Bool { payeeID != nil }
    public init(key: String, displayName: String, payeeID: String?, categoryID: String?, kind: TransactionKind?, destinationAccountID: String?, rowIDs: [String], total: Decimal) {
        self.key=key; self.displayName=displayName; self.payeeID=payeeID; self.categoryID=categoryID
        self.kind=kind; self.destinationAccountID=destinationAccountID; self.rowIDs=rowIDs; self.total=total
    }
}

/// Deterministic merchant descriptor → payee key mapping, plus the learning rules that
/// turn one correction into a permanent answer.
public enum PayeeMemory {
    /// Words a payment processor adds that never identify the counterparty.
    private static let noise: Set<String> = [
        "POS","ACH","DEBIT","CREDIT","WEB","PMT","PAYMENT","PURCHASE","AUTOPAY","RECURRING","INST","XFER",
        "TRANSFER","CHECKCARD","VISA","MASTERCARD","AMEX","DISCOVER","WITHDRAWAL","DEPOSIT","BILLPAY",
        "ONLINE","DES","INDN","PPD","CCD","TEL","ENTRY","CLASS","TERMINAL","STORE","SALE","CARD","PURCH",
        "REF","AUTH","AUTHORIZED","TRN","ID","THE","AND","OF","INC","LLC","CO","USA","US","PMNT","BILL",
        "ON","AT","TO","FROM","DATE","TIME","TRACE","DESC","DESCRIPTION","SELLER","MERCHANT"
    ]

    // MARK: Normalization

    /// Produces a stable key from a statement descriptor. Statement noise is removed so
    /// every monthly variant of one counterparty resolves to the same profile.
    public static func normalize(_ descriptor: String) -> String {
        var text = descriptor.uppercased()
        for pattern in [#"\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b"#, #"\b\d{4}-\d{2}-\d{2}\b"#, #"(?:X{2,}|\*{2,})\d{2,6}"#, #"#\w*"#, #"\b\d{5,}\b"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"[^A-Z0-9&\- ]"#, with: " ", options: .regularExpression)
        let tokens = text.split(separator: " ").map(String.init).filter { token in
            if token.count == 1 { return token.first!.isLetter }
            if token.allSatisfy(\.isNumber) { return false }
            return !noise.contains(token)
        }
        let leading = Array(tokens.prefix(3))
        if !leading.isEmpty { return leading.joined(separator: " ") }
        // A descriptor made entirely of noise or digits still needs a stable identity.
        let fallback = descriptor.uppercased().split(separator: " ").prefix(3).joined(separator: " ")
        return String(fallback.prefix(60))
    }

    /// A readable name derived from the statement text, with reference numbers removed.
    public static func displayName(_ descriptor: String) -> String {
        var text = descriptor
        for pattern in [#"(?:X{2,}|\*{2,})\d{2,6}"#, #"\b\d{4}-\d{2}-\d{2}\b"#, #"\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b"#, #"\b\d{5,}\b"#, #"#\w*"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        let raw = text.replacingOccurrences(of: #"[^A-Za-z0-9&\- ]"#, with: " ", options: .regularExpression)
            .split(separator: " ").map(String.init)
        // Processor noise reads like a machine, not like a name.
        let kept = raw.filter { !noise.contains($0.uppercased()) }
        let words = Array((kept.isEmpty ? raw : kept).prefix(6))
        guard !words.isEmpty else { return "Unnamed payee" }
        let titled = words.map { word -> String in
            if word.count <= 3 && word == word.uppercased() { return word }
            return word.prefix(1).uppercased() + word.dropFirst().lowercased()
        }
        return titled.joined(separator: " ")
    }

    /// Tokens of a key, used for prefix matching between "FRANKLIN MINT" and "FRANKLIN MINT FC".
    private static func tokens(_ key: String) -> [String] { key.split(separator: " ").map(String.init) }

    // MARK: Looking up a remembered decision

    /// Finds the payee profile that describes a descriptor. Account-specific profiles win
    /// over household-wide ones, and an exact key wins over a prefix match.
    public static func profile(for descriptor: String, accountID: String?, in state: FinanceState) -> Payee? {
        let key = normalize(descriptor)
        guard !key.isEmpty else { return nil }
        let candidates = state.payees.filter { $0.autoApply && $0.hasAssignment }
        func preferred(_ list: [Payee]) -> Payee? {
            list.first(where: { $0.accountID != nil && $0.accountID == accountID })
                ?? list.first(where: { $0.accountID == nil })
                ?? list.first
        }
        if let exact = preferred(candidates.filter { $0.key == key }) { return exact }
        let keyTokens = tokens(key)
        let prefixes = candidates.filter { candidate in
            guard candidate.accountID == nil || candidate.accountID == accountID else { return false }
            let candidateTokens = tokens(candidate.key)
            return candidateTokens.count >= 2 && keyTokens.count >= candidateTokens.count && Array(keyTokens.prefix(candidateTokens.count)) == candidateTokens
        }.sorted { tokens($0.key).count > tokens($1.key).count }
        return preferred(prefixes)
    }

    // MARK: Applying memory to a staged import

    /// Resolves remembered payees onto staged rows. Only fills unknowns; anything the
    /// user typed in review is preserved.
    public static func applyMemory(to preview: inout ImportPreview, in state: FinanceState) {
        let categories = Dictionary(state.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let accountIDs = Set(state.accounts.map(\.id))
        for index in preview.rows.indices {
            let row = preview.rows[index]
            guard let payee = profile(for: row.merchant, accountID: preview.accountID, in: state) else { continue }
            preview.rows[index].payeeID = payee.id
            preview.rows[index].payeeName = payee.displayName
            if preview.rows[index].kindOverride == nil, let kind = payee.kind { preview.rows[index].kindOverride = kind }
            if (preview.rows[index].kindOverride == nil || preview.rows[index].kindOverride == .transfer), preview.rows[index].destinationAccountID == nil, let destination = payee.destinationAccountID, accountIDs.contains(destination) {
                preview.rows[index].destinationAccountID = destination
                if preview.rows[index].kindOverride == nil { preview.rows[index].kindOverride = .transfer }
            }
            if preview.rows[index].kindOverride == nil, payee.kind == nil, preview.rows[index].destinationAccountID != nil {
                preview.rows[index].kindOverride = .transfer
            }
            if !row.reviewed, preview.rows[index].kindOverride != .transfer, preview.rows[index].kindOverride != .adjustment, preview.rows[index].categoryHint == nil, let categoryID = payee.categoryID, let category = categories[categoryID] {
                preview.rows[index].categoryHint = category.name
            }
        }
    }

    /// Groups staged rows by payee key so one decision covers every row from that
    /// counterparty instead of one row at a time.
    public static func groups(of rows: [ImportRow], in state: FinanceState, includeExcluded: Bool = false) -> [PayeeGroup] {
        // Review shows every staged row; callers that only reason about the import use the
        // default, which ignores rows the reviewer already excluded.
        let staged = includeExcluded ? rows : rows.filter { $0.isSelected }
        let buckets = Dictionary(grouping: staged, by: { normalize($0.merchant) })
        let categoryIDsByName = Dictionary(state.categories.map { ($0.name.lowercased(), $0.id) }, uniquingKeysWith: { first, _ in first })
        return buckets.map { key, rows in
            let first = rows[0]
            // categoryHint carries a name; the group needs the identity behind it.
            let categoryID = first.categoryHint.map { hint in
                categoryIDsByName[hint.lowercased()] ?? state.categories.first { $0.id == hint }?.id
            } ?? nil
            return PayeeGroup(key: key, displayName: first.payeeName ?? displayName(first.merchant), payeeID: first.payeeID,
                              categoryID: categoryID, kind: first.kindOverride, destinationAccountID: first.destinationAccountID,
                              rowIDs: rows.map(\.id), total: rows.reduce(Decimal(0)) { $0 + ($1.signedAmount ?? 0) })
        }.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    // MARK: Learning

    /// Derives the payee profile implied by a manual edit. Returns nil when the edit did
    /// not change the classification, so saving a note never creates a rule.
    public static func learnedProfile(from original: Transaction, edited: Transaction, in state: FinanceState) -> Payee? {
        let classificationChanged = original.kind != edited.kind
            || original.categoryID != edited.categoryID
            || original.destinationAccountID != edited.destinationAccountID
        guard classificationChanged else { return nil }
        let descriptor = edited.originalDescription ?? edited.merchant
        let key = normalize(descriptor)
        guard !key.isEmpty else { return nil }
        var payee = state.payees.first { $0.key == key && $0.accountID == nil }
            ?? state.payees.first { $0.key == key }
            ?? Payee(key: key, displayName: displayName(descriptor), source: .learned)
        payee.kind = edited.kind
        payee.categoryID = edited.categoryID
        payee.destinationAccountID = edited.destinationAccountID
        payee.autoApply = true
        payee.source = .learned
        return payee
    }

    /// Inserts or replaces a profile, matching on identity or on the same key and scope.
    public static func upsert(_ payee: Payee, into state: inout FinanceState) {
        if let index = state.payees.firstIndex(where: { $0.id == payee.id }) { state.payees[index] = payee; return }
        if let index = state.payees.firstIndex(where: { $0.key == payee.key && $0.accountID == payee.accountID }) {
            var merged = payee
            merged.id = state.payees[index].id
            merged.createdAt = state.payees[index].createdAt
            merged.timesSeen = max(state.payees[index].timesSeen, payee.timesSeen)
            state.payees[index] = merged
            return
        }
        state.payees.append(payee)
    }

    /// Records the payees an import actually used: bumps sightings on remembered profiles
    /// and creates a profile for every row the user classified explicitly during review.
    public static func record(imported transactions: [Transaction], from preview: ImportPreview, into state: inout FinanceState) {
        let rowsBySource = Dictionary(preview.selectedRows.map { ($0.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
        for transaction in transactions {
            guard let source = transaction.sourceID, let row = rowsBySource[source] else { continue }
            let key = normalize(row.merchant)
            guard !key.isEmpty else { continue }
            let otherAccount = transaction.destinationAccountID == preview.accountID ? transaction.accountID : transaction.destinationAccountID
            if let payeeID = row.payeeID, let index = state.payees.firstIndex(where: { $0.id == payeeID }) {
                // An explicit decision during review outranks what the profile remembered.
                if row.kindOverride != nil || row.destinationAccountID != nil {
                    state.payees[index].kind = transaction.kind
                    state.payees[index].categoryID = transaction.categoryID
                    state.payees[index].destinationAccountID = otherAccount
                    state.payees[index].source = .learned
                }
                state.payees[index].timesSeen += 1
                state.payees[index].lastSeen = transaction.date
                continue
            }
            // Only an explicit classification is worth remembering. Defaults are not evidence.
            guard row.kindOverride != nil || row.destinationAccountID != nil else { continue }
            if let index = state.payees.firstIndex(where: { $0.key == key && $0.accountID == nil }) {
                state.payees[index].kind = transaction.kind
                state.payees[index].categoryID = transaction.categoryID
                state.payees[index].destinationAccountID = otherAccount
                state.payees[index].timesSeen += 1
                state.payees[index].lastSeen = transaction.date
                state.payees[index].source = .learned
                continue
            }
            var payee = Payee(key: key, displayName: displayName(row.merchant), source: .learned)
            payee.kind = transaction.kind
            payee.categoryID = transaction.categoryID
            payee.destinationAccountID = otherAccount
            payee.timesSeen = 1
            payee.lastSeen = transaction.date
            state.payees.append(payee)
        }
    }

    /// Layer 4 of duplicate detection, indexed so a large ledger stays linear.
    public struct RepeatIndex: Sendable {
        private struct Candidate: Sendable { var date: Date; var transaction: Transaction }
        private var buckets: [String: [Candidate]]

        public init(existing: [Transaction]) {
            var buckets: [String: [Candidate]] = [:]
            for transaction in existing {
                guard let day = FinanceDate.date(transaction.date) else { continue }
                let key = Self.bucket(accountID: transaction.accountID, signedAmount: transaction.signedAmount, payee: normalize(transaction.merchant))
                guard key != "" else { continue }
                buckets[key, default: []].append(Candidate(date: day, transaction: transaction))
            }
            self.buckets = buckets
        }

        private static func bucket(accountID: String, signedAmount: Decimal, payee: String) -> String {
            guard !payee.isEmpty else { return "" }
            return accountID + "|" + "\(signedAmount)" + "|" + payee
        }

        /// The nearest recorded transaction from a different statement within the window.
        public func probableRepeat(of row: ImportRow, accountID: String, window: Int = 4) -> Transaction? {
            guard let amount = row.signedAmount, let rowDate = FinanceDate.date(row.date) else { return nil }
            let key = Self.bucket(accountID: accountID, signedAmount: amount, payee: normalize(row.merchant))
            guard key != "", let candidates = buckets[key] else { return nil }
            var best: (transaction: Transaction, distance: Int)?
            for candidate in candidates {
                guard candidate.transaction.sourceID != row.sourceID else { continue }
                let distance = abs(FinanceDate.calendar.dateComponents([.day], from: candidate.date, to: rowDate).day ?? 99)
                guard distance <= window else { continue }
                if best == nil || distance < best!.distance { best = (candidate.transaction, distance) }
            }
            return best?.transaction
        }
    }

    /// Layer 4 of duplicate detection: the same payee, the same amount, within a few days,
    /// already recorded from a different statement. Catches month-boundary overlap that has
    /// no stable institution ID to compare.
    public static func probableRepeat(of row: ImportRow, accountID: String, existing: [Transaction], window: Int = 4) -> Transaction? {
        RepeatIndex(existing: existing).probableRepeat(of: row, accountID: accountID, window: window)
    }

    /// The file signature that binds a statement layout to an account.
    public static func signature(for preview: ImportPreview) -> String {
        if let stored = preview.fileSignature, !stored.isEmpty { return stored }
        if !preview.headers.isEmpty { return "csv:" + preview.headers.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }.joined(separator: "|") }
        return "file:" + preview.fileName.lowercased()
    }

    /// The profile that already knows which account this file belongs to.
    public static func profile(forFileSignature signature: String, in state: FinanceState) -> ImportProfile? {
        state.importProfiles.first { $0.key == signature }
    }
}

public extension ImportProfile {
    /// Recognizes a statement file from an approved inbox folder.
    static func matches(_ file: URL, in state: FinanceState) -> ImportProfile? {
        let name = file.lastPathComponent.lowercased()
        return state.importProfiles.first { profile in
            guard let stored = profile.fileName?.lowercased() else { return false }
            return stored == name
        }
    }
}
