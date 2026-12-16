import Foundation
import CryptoKit
import PDFKit
import Vision
#if canImport(AppKit)
import AppKit
#endif

public struct CSVMapping: Codable, Equatable, Sendable {
    public var date: String
    public var merchant: String
    public var amount: String?
    public var debit: String?
    public var credit: String?
    public var category: String?
    public var transactionID: String?
    public var status: String?
    public var dateFormat: String
    public var decimalSeparator: String
    public var invertSign: Bool

    public init(date: String = "Date", merchant: String = "Description", amount: String? = "Amount", debit: String? = nil, credit: String? = nil, category: String? = nil, transactionID: String? = nil, status: String? = nil, dateFormat: String = "MM/dd/yyyy", decimalSeparator: String = ".", invertSign: Bool = false) {
        self.date = date; self.merchant = merchant; self.amount = amount; self.debit = debit; self.credit = credit
        self.category = category; self.transactionID = transactionID; self.status = status
        self.dateFormat = dateFormat; self.decimalSeparator = decimalSeparator; self.invertSign = invertSign
    }
}

public struct ImportRow: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var date: String
    public var merchant: String
    /// Positive means an account inflow; negative means an account outflow.
    public var signedAmount: Decimal?
    public var categoryHint: String?
    public var sourceID: String
    public var sourceRow: Int
    public var sourcePage: Int?
    public var originalText: String
    public var issues: [String]
    public var isSelected: Bool
    public var reviewed: Bool
    public var isPending: Bool
    public var kindOverride: TransactionKind?
    public var destinationAccountID: String?
    /// The remembered payee that supplied this row's classification, when one exists.
    public var payeeID: String?
    public var payeeName: String?

    public init(id: String = UUID().uuidString, date: String, merchant: String, signedAmount: Decimal?, categoryHint: String? = nil, sourceID: String, sourceRow: Int, sourcePage: Int? = nil, originalText: String = "", issues: [String] = [], isSelected: Bool = true, reviewed: Bool = false, isPending: Bool = false, kindOverride: TransactionKind? = nil, destinationAccountID: String? = nil, payeeID: String? = nil, payeeName: String? = nil) {
        self.id = id; self.date = date; self.merchant = merchant; self.signedAmount = signedAmount
        self.categoryHint = categoryHint; self.sourceID = sourceID; self.sourceRow = sourceRow; self.sourcePage = sourcePage
        self.originalText = originalText; self.issues = issues; self.isSelected = isSelected; self.reviewed = reviewed; self.isPending = isPending
        self.kindOverride = kindOverride; self.destinationAccountID = destinationAccountID
        self.payeeID = payeeID; self.payeeName = payeeName
    }

    public static let paymentIssue = "Choose Transfer, Refund, or Adjustment for this payment; it must not inflate income or spending."
    public static let transferIssue = "Choose another active account in the same currency for this transfer."
    public var requiresClassification: Bool { issues.contains(Self.paymentIssue) }

    /// A payee decision cannot confirm an individual amount, OCR result or suspected duplicate.
    public mutating func classify(_ kind: TransactionKind, categoryName: String?, destination: String?) {
        kindOverride = kind
        destinationAccountID = kind == .transfer ? destination : nil
        categoryHint = (kind == .transfer || kind == .adjustment) ? nil : categoryName
        if issues.allSatisfy({ $0 == Self.paymentIssue || $0 == Self.transferIssue }) { reviewed = true }
    }

    public var isReady: Bool {
        (!requiresClassification || kindOverride != nil) && (kindOverride != .transfer || destinationAccountID != nil) &&
        signedAmount != nil && ImportEngine.isISODate(date) && !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (issues.isEmpty || reviewed)
    }
}

public struct ImportPreview: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var environmentID: String
    public var accountID: String
    public var fileName: String
    public var fileHash: String
    public var format: String
    public var rows: [ImportRow]
    public var warnings: [String]
    public var headers: [String]
    public var mapping: CSVMapping?
    public var statementOpeningBalance: Decimal?
    public var statementClosingBalance: Decimal?
    public var statementDate: String?
    public var holdingRows: [ImportHoldingRow]
    public var activityRows: [ImportActivityRow]
    public var holdingsAreCompleteSnapshot: Bool
    /// Stable identity for this statement layout, so the next file from the same source
    /// resolves to the account that was chosen last time.
    public var fileSignature: String?

    public init(id: String = UUID().uuidString, environmentID: String, accountID: String, fileName: String, fileHash: String, format: String, rows: [ImportRow] = [], warnings: [String] = [], headers: [String] = [], mapping: CSVMapping? = nil, statementOpeningBalance: Decimal? = nil, statementClosingBalance: Decimal? = nil, statementDate: String? = nil, holdingRows: [ImportHoldingRow] = [], activityRows: [ImportActivityRow] = [], holdingsAreCompleteSnapshot: Bool = false, fileSignature: String? = nil) {
        self.id = id; self.environmentID = environmentID; self.accountID = accountID; self.fileName = fileName
        self.fileHash = fileHash; self.format = format; self.rows = rows; self.warnings = warnings; self.headers = headers; self.mapping = mapping
        self.statementOpeningBalance = statementOpeningBalance; self.statementClosingBalance = statementClosingBalance; self.statementDate = statementDate
        self.holdingRows = holdingRows; self.activityRows = activityRows; self.holdingsAreCompleteSnapshot = holdingsAreCompleteSnapshot
        self.fileSignature = fileSignature
    }

    public var selectedRows: [ImportRow] { rows.filter(\.isSelected) }
    public var selectedRecordCount: Int { selectedRows.count + holdingRows.filter(\.isSelected).count + activityRows.filter(\.isSelected).count }
    public var unresolvedCount: Int { selectedRows.filter { !$0.isReady }.count + holdingRows.filter { $0.isSelected && !$0.isReady }.count + activityRows.filter { $0.isSelected && !$0.isReady }.count }
    public var total: Decimal { selectedRows.reduce(0) { $0 + ($1.signedAmount ?? 0) } }
    public var canCommit: Bool { selectedRecordCount > 0 && unresolvedCount == 0 }
}

public enum ImportError: LocalizedError, Equatable {
    case unsupportedFormat(String), invalidFile(String), fileTooLarge, cancelled, unresolvedRows(Int), environmentMismatch
    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let format): return "The \(format) format is not supported. Choose CSV, OFX, QFX, or PDF."
        case .invalidFile(let detail): return detail
        case .fileTooLarge: return "This file exceeds the 25 MB import limit. Split it into smaller statements."
        case .cancelled: return "Import cancelled. No transactions were saved."
        case .unresolvedRows(let count): return "Review or exclude \(count) unresolved rows before importing."
        case .environmentMismatch: return "This import belongs to a different environment. Switch back to its original environment."
        }
    }
}

/// Import previews preserve the warnings from the file. When a reviewer
/// supplies a valid date, only the corresponding date prompt is resolved.
enum ImportDateIssue {
    private static let csvPrefix = "Correct the transaction date: "
    static func csv(_ raw: String) -> String { csvPrefix + (raw.isEmpty ? "missing" : raw) + "." }
    static let posted = "Correct the posted date."
    static let incomplete = "The date is incomplete or invalid. Enter a full date including year."
    static let holding = "Enter the date of this holdings snapshot."
    static let activity = "Enter the transaction date."

    static func matches(_ message: String) -> Bool {
        message.hasPrefix(csvPrefix) || [posted, incomplete, holding, activity].contains(message)
    }
}

public enum ImportEngine {
    public static func reviewIssues(_ issues: [String], date: String) -> [String] {
        guard !issues.isEmpty, isISODate(date) else { return issues }
        return issues.filter { !ImportDateIssue.matches($0) }
    }

    public static let maximumBytes = 25 * 1024 * 1024
    public static let maximumRows = 100_000

    public static func preview(url: URL, accountID: String, environmentID: String, mapping: CSVMapping? = nil) throws -> ImportPreview {
        try checkCancellation()
        let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard size <= maximumBytes else { throw ImportError.fileTooLarge }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard data.count <= maximumBytes else { throw ImportError.fileTooLarge }
        let hash = fingerprint(data)
        switch url.pathExtension.lowercased() {
        case "csv", "tsv":
            guard let text = decodeText(data) else { throw ImportError.invalidFile("Could not read this text encoding. Export UTF-8 CSV and try again.") }
            let delimiter: Character = url.pathExtension.lowercased() == "tsv" ? "\t" : detectDelimiter(text)
            let header = try parseCSV(text, delimiter: delimiter).first ?? []
            let keys = Set(header.map { normalizeHeader($0) })
            if keys.contains("symbol") || keys.contains("ticker") {
                if !keys.isDisjoint(with: ["action", "activity", "activitytype"]) { return try previewInvestmentCSV(text: text, fileName: url.lastPathComponent, fileHash: hash, accountID: accountID, environmentID: environmentID, delimiter: delimiter) }
                if !keys.isDisjoint(with: ["quantity", "shares", "units"]) { return try previewHoldingsCSV(text: text, fileName: url.lastPathComponent, fileHash: hash, accountID: accountID, environmentID: environmentID, delimiter: delimiter) }
            }
            return try previewCSV(text: text, fileName: url.lastPathComponent, fileHash: hash, accountID: accountID, environmentID: environmentID, mapping: mapping, delimiter: url.pathExtension.lowercased() == "tsv" ? "\t" : nil)
        case "ofx", "qfx":
            guard let text = decodeText(data) else { throw ImportError.invalidFile("Could not read this OFX file.") }
            return try previewOFX(text: text, fileName: url.lastPathComponent, fileHash: hash, accountID: accountID, environmentID: environmentID)
        case "pdf":
            return try previewPDF(data: data, fileName: url.lastPathComponent, fileHash: hash, accountID: accountID, environmentID: environmentID)
        default: throw ImportError.unsupportedFormat(url.pathExtension.uppercased())
        }
    }

    public static func fingerprint(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    public static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// RFC 4180-style state machine, including quoted commas, escaped quotes, and embedded newlines.
    public static func parseCSV(_ text: String, delimiter: Character = ",") throws -> [[String]] {
        var result: [[String]] = [], row: [String] = [], field = ""
        let characters = Array(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        var quoted = false, afterQuote = false, index = 0
        while index < characters.count {
            if index % 8192 == 0 { try checkCancellation() }
            let ch = characters[index]
            if quoted {
                if ch == "\"" {
                    if index + 1 < characters.count && characters[index + 1] == "\"" { field.append("\""); index += 1 }
                    else { quoted = false; afterQuote = true }
                } else { field.append(ch) }
            } else if ch == "\"" && field.trimmingCharacters(in: .whitespaces).isEmpty && !afterQuote {
                quoted = true; field = ""
            } else if ch == delimiter {
                row.append(field); field = ""; afterQuote = false
            } else if ch == "\n" || ch == "\r" || ch == "\r\n" {
                row.append(field)
                if row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { result.append(row) }
                guard result.count <= maximumRows + 1 else { throw ImportError.invalidFile("This file contains more than 100,000 rows. Split the export into smaller files.") }
                row = []; field = ""; afterQuote = false
                if ch == "\r" && index + 1 < characters.count && characters[index + 1] == "\n" { index += 1 }
            } else if afterQuote {
                guard ch == " " || ch == "\t" else { throw ImportError.invalidFile("Unexpected text after a quoted CSV field near row \(result.count + 1).") }
            } else { field.append(ch) }
            index += 1
        }
        guard !quoted else { throw ImportError.invalidFile("An opening quote has no closing quote in the CSV file.") }
        if !field.isEmpty || !row.isEmpty { row.append(field); result.append(row) }
        guard result.count <= maximumRows + 1 else { throw ImportError.invalidFile("This file contains more than 100,000 rows. Split the export into smaller files.") }
        return result
    }

    public static func detectMapping(headers: [String]) -> CSVMapping {
        let indexed = headers.map { (original: $0, key: normalizeHeader($0)) }
        func match(_ options: [String]) -> String? { indexed.first { options.contains($0.key) }?.original }
        let amount = match(["amount", "transactionamount", "signedamount", "netamount", "total"])
        let debit = match(["debit", "debits", "withdrawal", "withdrawals", "withdrawalamount", "moneyout", "charge", "charges"])
        let credit = match(["credit", "credits", "deposit", "deposits", "depositamount", "moneyin"])
        return CSVMapping(
            date: match(["date", "transactiondate", "postingdate", "posteddate", "postdate", "settledate", "settlementdate"]) ?? headers.first ?? "Date",
            merchant: match(["description", "merchant", "payee", "name", "transactiondescription", "memo", "details"]) ?? "Description",
            amount: amount, debit: debit, credit: credit,
            category: match(["category", "type", "transactioncategory"]),
            transactionID: match(["transactionid", "fitid", "reference", "referencenumber", "id"]),
            status: match(["status", "transactionstatus"])
        )
    }

    public static func previewCSV(text: String, fileName: String = "import.csv", fileHash: String? = nil, accountID: String, environmentID: String, mapping suppliedMapping: CSVMapping? = nil, delimiter suppliedDelimiter: Character? = nil) throws -> ImportPreview {
        let delimiter: Character = suppliedDelimiter ?? detectDelimiter(text)
        let records = try parseCSV(text, delimiter: delimiter)
        guard let rawHeaders = records.first, records.count > 1 else { throw ImportError.invalidFile("The CSV needs a header row and at least one transaction.") }
        let headers = rawHeaders.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let mapping = suppliedMapping ?? detectMapping(headers: headers)
        let hash = fileHash ?? fingerprint(Data(text.utf8))
        func index(_ name: String?) -> Int? {
            guard let name else { return nil }
            return headers.firstIndex { normalizeHeader($0) == normalizeHeader(name) }
        }
        let di = index(mapping.date), mi = index(mapping.merchant), ai = index(mapping.amount), debit = index(mapping.debit), credit = index(mapping.credit)
        let ci = index(mapping.category), si = index(mapping.status), ti = index(mapping.transactionID)
        let mappedNames = [mapping.date, mapping.merchant, mapping.amount, mapping.debit, mapping.credit, mapping.category, mapping.transactionID, mapping.status].compactMap { $0 }.map(normalizeHeader)
        let ambiguousHeaders = mappedNames.contains { key in headers.filter { normalizeHeader($0) == key }.count > 1 }
        var warnings: [String] = []
        if di == nil { warnings.append("Map the transaction date column.") }
        if mi == nil { warnings.append("Map the description or merchant column.") }
        if ai == nil && debit == nil && credit == nil { warnings.append("Map an amount column, or separate debit and credit columns.") }
        warnings.append("Money in is positive (+). Money out is negative (−). Check the signs against your statement.")
        let separator = mapping.decimalSeparator == "." ? "a period" : mapping.decimalSeparator == "," ? "a comma" : "“\(mapping.decimalSeparator)”"
        warnings.append("Dates use \(mapping.dateFormat) or YYYY-MM-DD. Amounts use \(separator) as the decimal separator.")
        var rows: [ImportRow] = []
        for (offset, record) in records.dropFirst().enumerated() {
            try checkCancellation()
            func value(_ i: Int?) -> String { guard let i, i < record.count else { return "" }; return record[i].trimmingCharacters(in: .whitespacesAndNewlines) }
            var issues: [String] = []
            if ambiguousHeaders { issues.append("Multiple columns share a mapped header. Rename them uniquely before importing, or verify and edit every affected value.") }
            if record.count != headers.count { issues.append("Column count differs from the header. Check the row mapping.") }
            let rawDate = value(di)
            let date = parseDate(rawDate, format: mapping.dateFormat) ?? ""
            if date.isEmpty { issues.append(ImportDateIssue.csv(rawDate)) }
            let merchant = value(mi)
            if merchant.isEmpty { issues.append("Enter a merchant or description.") }
            var amount: Decimal?
            if ai != nil { amount = parseAmount(value(ai), decimalSeparator: mapping.decimalSeparator) }
            else if debit != nil || credit != nil {
                let dr = value(debit), cr = value(credit)
                let d = dr.isEmpty ? Decimal.zero : parseAmount(dr, decimalSeparator: mapping.decimalSeparator)
                let c = cr.isEmpty ? Decimal.zero : parseAmount(cr, decimalSeparator: mapping.decimalSeparator)
                if (!dr.isEmpty || !cr.isEmpty), let d, let c { amount = absDecimal(c) - absDecimal(d) }
                if !dr.isEmpty && !cr.isEmpty && d != 0 && c != 0 { issues.append("Both debit and credit are populated. Verify the net amount.") }
            }
            if amount == nil { issues.append("Enter a valid amount.") }
            if mapping.invertSign, let a = amount { amount = -a }
            let transactionID = value(ti)
            let sourceID = transactionID.isEmpty ? "csv:\(hash):\(offset + 2)" : "institution:\(transactionID)"
            rows.append(ImportRow(date: date, merchant: merchant, signedAmount: amount, categoryHint: value(ci).isEmpty ? nil : value(ci), sourceID: sourceID, sourceRow: offset + 2, originalText: record.joined(separator: " | "), issues: issues, isPending: value(si).lowercased().contains("pending")))
        }
        let signature = "csv:" + headers.map(normalizeHeader).joined(separator: "|") + "|" + lettersOnly(fileName)
        return ImportPreview(environmentID: environmentID, accountID: accountID, fileName: fileName, fileHash: hash, format: "CSV", rows: rows, warnings: warnings, headers: headers, mapping: mapping, fileSignature: signature)
    }

    public static func previewOFX(text: String, fileName: String = "import.ofx", fileHash: String? = nil, accountID: String, environmentID: String) throws -> ImportPreview {
        let hash = fileHash ?? fingerprint(Data(text.utf8))
        guard text.range(of: "<OFX", options: .caseInsensitive) != nil else { throw ImportError.invalidFile("This file does not contain an OFX document.") }
        let accountIDs = Set(captures("(?is)<ACCTID\\s*>([^<\\r\\n]*)", in: text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let statementCount = captures("(?i)(<BANKTRANLIST\\b)", in: text).count
        guard accountIDs.count <= 1, statementCount <= 1 else { throw ImportError.invalidFile("This OFX contains multiple account statements. Export one account per file so records cannot be mixed.") }
        let blocks = captures("(?is)<STMTTRN\\s*>(.*?)(?:</STMTTRN>|(?=<STMTTRN\\s*>|</BANKTRANLIST>))", in: text)
        guard !blocks.isEmpty else { throw ImportError.invalidFile("No banking transactions were found. Investment OFX is not supported; use an investment CSV export.") }
        guard blocks.count <= maximumRows else { throw ImportError.invalidFile("This statement exceeds the 100,000-transaction limit.") }
        var rows: [ImportRow] = []
        for (offset, block) in blocks.enumerated() {
            try checkCancellation()
            let rawDate = tag("DTPOSTED", in: block) ?? tag("DTUSER", in: block) ?? ""
            let date = parseDate(rawDate, format: "OFX") ?? ""
            let amount = parseAmount(tag("TRNAMT", in: block) ?? "")
            let merchant = decodedEntities(tag("NAME", in: block) ?? tag("MEMO", in: block) ?? "")
            let fitID = tag("FITID", in: block)
            var issues: [String] = []
            if date.isEmpty { issues.append(ImportDateIssue.posted) }
            if amount == nil { issues.append("Correct the amount.") }
            if merchant.isEmpty { issues.append("Enter a description.") }
            rows.append(ImportRow(date: date, merchant: merchant, signedAmount: amount, sourceID: fitID.map { "institution:\($0)" } ?? "ofx:\(hash):\(offset)", sourceRow: offset + 1, originalText: block, issues: issues))
        }
        let closingBlock = captures("(?is)<LEDGERBAL\\s*>(.*?)(?:</LEDGERBAL>|</STMTRS>|</CCSTMTRS>)", in: text).first
        let closing = closingBlock.flatMap { tag("BALAMT", in: $0) }.flatMap { parseAmount($0) }
        let date = closingBlock.flatMap { tag("DTASOF", in: $0) }.flatMap { parseDate($0, format: "OFX") }
        let signature = accountIDs.first.map { "ofx:" + $0 } ?? "ofx:" + lettersOnly(fileName)
        return ImportPreview(environmentID: environmentID, accountID: accountID, fileName: fileName, fileHash: hash, format: "OFX/QFX", rows: rows, warnings: ["Review the destination account and totals before committing."], statementClosingBalance: closing, statementDate: date, fileSignature: signature)
    }

    public static func previewPDF(data: Data, fileName: String, fileHash: String? = nil, accountID: String, environmentID: String) throws -> ImportPreview {
        guard data.count <= maximumBytes else { throw ImportError.fileTooLarge }
        guard let document = PDFDocument(data: data) else { throw ImportError.invalidFile("This PDF could not be opened.") }
        guard !document.isLocked else { throw ImportError.invalidFile("This PDF is password-protected. Export an unlocked local copy and import it.") }
        guard document.pageCount <= 100 else { throw ImportError.invalidFile("This PDF exceeds 100 pages. Split it into smaller statements.") }
        let hash = fileHash ?? fingerprint(data)
        var rows: [ImportRow] = [], warnings = ["PDF candidates require review. Verify dates, descriptions, amounts, and whether each amount is an inflow or outflow."]
        var usedOCR = false
        for pageIndex in 0..<document.pageCount {
            try checkCancellation()
            guard let page = document.page(at: pageIndex) else { continue }
            var text = page.string ?? ""
            var ocr = false
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 25 {
                ocr = true; usedOCR = true
                #if canImport(AppKit)
                let thumbnail = page.thumbnail(of: NSSize(width: 1800, height: 2400), for: .mediaBox)
                var rect = NSRect(origin: .zero, size: thumbnail.size)
                if let cgImage = thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.usesLanguageCorrection = false
                    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    try handler.perform([request])
                    text = recognizedLines(request.results ?? [])
                }
                #else
                throw ImportError.unsupportedFormat("PDF OCR on iPhone; choose CSV/OFX/QFX")
                #endif
            }
            rows += extractPDFRows(text: text, fileHash: hash, page: pageIndex + 1, ocr: ocr)
        }
        if usedOCR { warnings.append("Some pages were read using on-device OCR. No document content was uploaded.") }
        if rows.isEmpty { warnings.append("No reliable transaction rows were detected in this layout. Use a CSV/OFX export or enter transactions manually. No financial values have been inferred.") }
        return ImportPreview(environmentID: environmentID, accountID: accountID, fileName: fileName, fileHash: hash, format: usedOCR ? "PDF + OCR" : "PDF", rows: rows, warnings: warnings, fileSignature: "pdf:" + lettersOnly(fileName))
    }

    /// Bounded generic support: a date at the start of a line and an amount at the end.
    public static func extractPDFRows(text: String, fileHash: String, page: Int, ocr: Bool = false) -> [ImportRow] {
        let pattern = #"^\s*(\d{4}-\d{2}-\d{2}|\d{1,2}/\d{1,2}/\d{2,4}|\d{1,2}/\d{1,2})\s+(.+?)\s+([+−\-]?(?:\$|€|£)?\(?[\d,]+\.\d{2}\)?(?:\s*(?:CR|DR))?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return text.components(separatedBy: .newlines).enumerated().compactMap { offset, line in
            let range = NSRange(line.startIndex..., in: line)
            guard let match = regex.firstMatch(in: line, range: range) else { return nil }
            func part(_ n: Int) -> String { Range(match.range(at: n), in: line).map { String(line[$0]) } ?? "" }
            let rawDate = part(1), merchant = part(2), rawAmount = part(3)
            let exclusions = ["opening balance", "closing balance", "beginning balance", "ending balance", "balance brought forward", "total payments", "total purchases"]
            guard !exclusions.contains(where: { merchant.lowercased().contains($0) }) else { return nil }
            let date = parseDate(rawDate, format: "MM/dd/yyyy") ?? ""
            let parsed = parseAmount(rawAmount)
            let explicitlySigned = rawAmount.hasPrefix("+") || rawAmount.hasPrefix("-") || rawAmount.hasPrefix("−") || rawAmount.contains("(") || rawAmount.uppercased().hasSuffix("CR") || rawAmount.uppercased().hasSuffix("DR")
            var issues = ["Verify this extracted PDF row and its account direction."]
            if date.isEmpty { issues.append(ImportDateIssue.incomplete) }
            if !explicitlySigned { issues.append("The PDF does not specify direction. Confirm whether this is an inflow or outflow.") }
            if ocr { issues.append("Verify the OCR text against the original page.") }
            // Unsigned amounts remain positive candidates and are blocked until explicitly reviewed.
            return ImportRow(date: date, merchant: merchant, signedAmount: parsed, sourceID: "pdf:\(fileHash):\(page):\(offset + 1)", sourceRow: offset + 1, sourcePage: page, originalText: line, issues: issues)
        }
    }

    public static func parseAmount(_ raw: String, decimalSeparator: String = ".") -> Decimal? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "−", with: "-")
        guard !text.isEmpty, [".", ","].contains(decimalSeparator) else { return nil }
        var negate = false
        if text.uppercased().hasSuffix("DR") { negate = true; text = String(text.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        if text.uppercased().hasSuffix("CR") { text = String(text.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        for symbol in ["$", "€", "£", "¥"] { text = text.replacingOccurrences(of: symbol, with: "") }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("(") && text.hasSuffix(")") { negate = true; text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces) }
        if text.hasSuffix("-") { negate = true; text.removeLast(); text = text.trimmingCharacters(in: .whitespaces) }
        if text.contains(" ") {
            guard text.range(of: #"^[+-]?\d{1,3}(?: \d{3})+(?:[.,]\d+)?$"#, options: .regularExpression) != nil else { return nil }
            text = text.replacingOccurrences(of: " ", with: "")
        }
        // A grouping separator must group three digits. A mismatched decimal convention must
        // require review, never silently turn 12,50 into 1250.
        let grouping = decimalSeparator == "," ? "." : ","
        let escapedGroup = NSRegularExpression.escapedPattern(for: grouping)
        let escapedDecimal = NSRegularExpression.escapedPattern(for: decimalSeparator)
        let groupedPattern = "^[+-]?(?:\\d+|\\d{1,3}(?:" + escapedGroup + "\\d{3})+)(?:" + escapedDecimal + "\\d+)?$"
        guard text.range(of: groupedPattern, options: .regularExpression) != nil else { return nil }
        if decimalSeparator == "," { text = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        else { text = text.replacingOccurrences(of: ",", with: "") }
        guard text.filter(\.isNumber).count <= 38, text.range(of: #"^[+-]?\d+(?:\.\d+)?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), !value.isNaN else { return nil }
        return negate ? -absDecimal(value) : value
    }

    public static func parseDate(_ raw: String, format: String = "MM/dd/yyyy") -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isISODate(value) { return value }
        if format == "OFX" {
            let first = String(value.prefix(8))
            guard first.count == 8, first.allSatisfy(\.isNumber) else { return nil }
            let array = Array(first)
            let iso = String(array[0..<4]) + "-" + String(array[4..<6]) + "-" + String(array[6..<8])
            return isISODate(iso) ? iso : nil
        }
        // A two-part date omits its year; do not invent one.
        guard value.filter({ $0 == "/" || $0 == "-" }).count >= 2 || value.rangeOfCharacter(from: .letters) != nil else { return nil }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.calendar = Calendar(identifier: .gregorian); formatter.isLenient = false
        let formats = format == "auto" ? ["yyyy-MM-dd", "MM/dd/yyyy", "MM/dd/yy"] : [format, format.replacingOccurrences(of: "yyyy", with: "yy")]
        for f in formats {
            formatter.dateFormat = f
            if let date = formatter.date(from: value) {
                formatter.dateFormat = "yyyy-MM-dd"
                let iso = formatter.string(from: date)
                if isISODate(iso) { return iso }
            }
        }
        return nil
    }

    public static func isISODate(_ value: String) -> Bool {
        guard value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return false }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1900...2200).contains(parts[0]), (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return false }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return false }
        let actual = calendar.dateComponents([.year, .month, .day], from: date)
        return actual.year == parts[0] && actual.month == parts[1] && actual.day == parts[2]
    }

    public static func possibleDuplicateKey(for row: ImportRow, accountID: String) -> String {
        duplicateKey(date: row.date, merchant: row.merchant, amount: row.signedAmount, accountID: accountID)
    }
    private static func duplicateKey(date: String, merchant: String, amount: Decimal?, accountID: String) -> String {
        let value = amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? "?"
        return "\(accountID)|\(date)|\(merchant.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))|\(value)"
    }

    /// A possible card payment needs an explicit type before it can be counted.
    /// Avoid treating arbitrary merchant names containing "card" as transfers.
    public static func isPossiblePayment(_ merchant: String) -> Bool {
        let name = merchant.lowercased()
        return name.contains("transfer") || name.contains("payment thank") || name.contains("autopay") ||
            name.contains("card payment") || name.contains("credit card pmt") || name.contains("cardmember serv web pymt")
    }

    public static func transferAccounts(_ accounts: [Account], for sourceID: String) -> [Account] {
        guard let source = accounts.first(where: { $0.id == sourceID && !$0.isArchived }) else { return [] }
        return accounts.filter { !$0.isArchived && $0.id != sourceID && $0.currency == source.currency }
    }

    /// Enrich a staging preview with existing-account context. This never changes the ledger.
    public static func review(_ preview: ImportPreview, in state: FinanceState) -> ImportPreview {
        var result = preview
        // Remembered payees resolve first: a classification you already made should not be
        // asked again, and it suppresses the generic transfer prompts below.
        PayeeMemory.applyMemory(to: &result, in: state)
        let account = state.accounts.first { $0.id == result.accountID }
        let eligible = Set(transferAccounts(state.accounts, for: result.accountID).map(\.id))
        for i in result.rows.indices where result.rows[i].kindOverride == .transfer {
            guard let other = result.rows[i].destinationAccountID, eligible.contains(other) else {
                result.rows[i].destinationAccountID = nil
                result.rows[i].reviewed = false
                if !result.rows[i].issues.contains(ImportRow.transferIssue) { result.rows[i].issues.append(ImportRow.transferIssue) }
                continue
            }
        }
        let existing = importedTransactions(in: state, accountID: result.accountID)
        let (bySource, ambiguousSources) = transactionSourceIndex(existing)
        let groups = Dictionary(grouping: result.rows.indices.filter { result.rows[$0].isSelected }, by: { result.rows[$0].sourceID })
        for indices in groups.values where indices.count > 1 {
            let first = indices[0]
            if indices.dropFirst().allSatisfy({ sameImportedTransaction(result.rows[first], result.rows[$0]) }) {
                for index in indices.dropFirst() { result.rows[index].isSelected = false; result.rows[index].issues.append("Exact duplicate institution ID in this file; excluded.") }
            } else {
                for index in indices { addIdentityIssue("Conflicting rows share one institution ID. Keep only the correct row or exclude them; review alone cannot choose a record.", to: &result.rows[index]) }
            }
        }
        var overlapSources: [String: Set<String>] = [:]
        for transaction in existing {
            let amount = transaction.kind == .transfer && transaction.destinationAccountID == result.accountID ? transaction.amount : transaction.signedAmount
            let key = duplicateKey(date: transaction.date, merchant: transaction.merchant, amount: amount, accountID: result.accountID)
            overlapSources[key, default: []].insert(transaction.sourceID ?? "")
        }
        for index in result.rows.indices {
            let row = result.rows[index]
            guard row.isSelected else { continue }
            if ambiguousSources.contains(row.sourceID) {
                addIdentityIssue("This institution ID matches multiple existing records. Resolve the duplicates in Transactions, or exclude this row.", to: &result.rows[index]); continue
            }
            if let exact = bySource[row.sourceID], !(exact.status == .pending && !row.isPending) {
                if matchesStatement(exact, row: row, accountID: result.accountID) {
                    result.rows[index].isSelected = false
                    if !result.rows[index].issues.contains("Already imported; excluded by default.") { result.rows[index].issues.append("Already imported; excluded by default.") }
                } else { addIdentityIssue("This institution ID already exists with different financial details. Edit the existing transaction or exclude this row; importing cannot overwrite it.", to: &result.rows[index]) }
                continue
            }
            let normalized = row.merchant.lowercased()
            if (account?.kind.isLiability == true && (row.signedAmount ?? 0) > 0 && !normalized.contains("refund")) || isPossiblePayment(normalized) {
                let issue = ImportRow.paymentIssue
                if row.kindOverride == nil && !result.rows[index].issues.contains(issue) { result.rows[index].issues.append(issue); result.rows[index].reviewed = false }
            }
            if let sources = overlapSources[possibleDuplicateKey(for: row, accountID: result.accountID)], sources.contains(where: { $0 != row.sourceID }) {
                let issue = "Possible overlapping-statement duplicate. Keep it only if this is a distinct purchase."
                if !result.rows[index].issues.contains(issue) { result.rows[index].issues.append(issue); result.rows[index].reviewed = false }
            }
        }
        // Layer 4: the same payee and amount within a few days is the month-boundary overlap
        // that statements without stable institution IDs cannot identify any other way.
        let repeatIndex = PayeeMemory.RepeatIndex(existing: existing)
        // Layer 4 only sees rows the earlier layers left clean; anything already flagged is
        // unresolved and cannot be committed regardless.
        for index in result.rows.indices where result.rows[index].isSelected && result.rows[index].issues.isEmpty {
            guard let repeat_ = repeatIndex.probableRepeat(of: result.rows[index], accountID: result.accountID) else { continue }
            let issue = "Probable repeat of \(repeat_.merchant) on \(repeat_.date)."
            if result.rows[index].reviewed {
                // The reviewer already approved this row, so the ledger changed underneath them.
                // Keep it visible and send it back for a decision instead of dropping it silently.
                if !result.rows[index].issues.contains(where: { $0.hasPrefix(issue) }) {
                    result.rows[index].issues.append(issue + " Exclude it, or confirm it is a separate charge before importing.")
                }
                result.rows[index].reviewed = false
            } else {
                result.rows[index].isSelected = false
                if !result.rows[index].issues.contains(where: { $0.hasPrefix(issue) }) {
                    result.rows[index].issues.append(issue + " Excluded; re-include it if this is a separate charge.")
                }
            }
        }
        return reviewInvestments(result, in: state)
    }

    public static func transactions(from preview: ImportPreview, in state: FinanceState, environmentID: String) throws -> [Transaction] {
        guard preview.environmentID == environmentID else { throw ImportError.environmentMismatch }
        guard let account = state.accounts.first(where: { $0.id == preview.accountID }), !account.isArchived else { throw ImportError.invalidFile("Select an active account in this environment.") }
        guard preview.unresolvedCount == 0 else { throw ImportError.unresolvedRows(preview.unresolvedCount) }
        let eligible = Set(transferAccounts(state.accounts, for: preview.accountID).map(\.id))
        var transactions: [Transaction] = []
        let existingRows = importedTransactions(in: state, accountID: preview.accountID)
        let (bySource, ambiguousSources) = transactionSourceIndex(existingRows)
        let selectedGroups = Dictionary(grouping: preview.selectedRows, by: \.sourceID)
        for group in selectedGroups.values where group.count > 1 {
            guard group.dropFirst().allSatisfy({ sameImportedTransaction(group[0], $0) }) else { throw ImportError.invalidFile("Conflicting rows share an institution ID. Keep only the correct row or exclude them before importing.") }
        }
        let purchases = PurchaseRules.index(in: state)
        let orderedRules = state.rules.filter { $0.exactPurchase != true }.sorted { $0.priority > $1.priority }
        var sourceIDs = Set<String>()
        for row in preview.selectedRows {
            guard let signed = row.signedAmount else { throw ImportError.unresolvedRows(1) }
            if !sourceIDs.insert(row.sourceID).inserted { continue }
            guard !ambiguousSources.contains(row.sourceID) else { throw ImportError.invalidFile("An institution ID matches multiple existing records. Resolve those duplicates in Transactions before importing this row.") }
            let existing = bySource[row.sourceID]
            if let existing, !(existing.status == .pending && !row.isPending) {
                guard matchesStatement(existing, row: row, accountID: preview.accountID) else { throw ImportError.invalidFile("An institution ID already exists with different financial details. Edit the existing transaction or exclude the incoming row.") }
                continue
            }
            let merchantLower = row.merchant.lowercased()
            let category = row.categoryHint.flatMap { hint in state.categories.first { $0.id == hint || $0.name.caseInsensitiveCompare(hint) == .orderedSame } }
            var kind = row.kindOverride ?? (signed < 0 ? .expense : .income)
            if row.kindOverride == nil && signed > 0 && merchantLower.contains("refund") { kind = .expense }
            if row.kindOverride == nil && account.kind.isLiability && signed > 0 && !merchantLower.contains("refund") {
                throw ImportError.invalidFile("Classify the credit on row \(row.sourceRow) as a transfer, refund, or adjustment before importing.")
            }
            if row.kindOverride == nil && isPossiblePayment(merchantLower) {
                throw ImportError.invalidFile("Choose an explicit transaction type for the possible transfer on row \(row.sourceRow).")
            }
            if kind == .transfer && !eligible.contains(row.destinationAccountID ?? "") { throw ImportError.invalidFile("Choose the other account for the transfer on row \(row.sourceRow).") }
            let amount: Decimal
            switch kind { case .expense: amount = -signed; case .transfer: amount = absDecimal(signed); case .income, .adjustment: amount = signed }
            let exact = !purchases.isEmpty && kind == .expense && signed < 0 && !isPossiblePayment(merchantLower)
                ? purchases[PurchaseRules.key(row.merchant)] : nil
            let ruleCategoryID = exact ?? orderedRules.first { merchantLower.contains($0.contains.lowercased()) }?.categoryID
            var transaction = Transaction(accountID: preview.accountID, date: row.date, merchant: row.merchant, amount: amount, kind: kind, categoryID: kind == .transfer || kind == .adjustment ? nil : (category?.id ?? ruleCategoryID), destinationAccountID: kind == .transfer ? row.destinationAccountID : nil, status: row.isPending ? .pending : .posted, sourceID: row.sourceID, importBatchID: preview.id, sourceRow: row.sourceRow, sourcePage: row.sourcePage, originalDescription: row.originalText)
            // The source leg of a transfer must be its outflow account.
            if kind == .transfer && signed > 0, let other = row.destinationAccountID { transaction.accountID = other; transaction.destinationAccountID = preview.accountID }
            if let existing {
                transaction.id = existing.id; transaction.revision = existing.revision + 1
                if row.kindOverride == nil {
                    transaction.kind = existing.kind; transaction.accountID = existing.accountID; transaction.destinationAccountID = existing.destinationAccountID
                    transaction.amount = existing.kind == .transfer ? absDecimal(signed) : existing.kind == .expense ? -signed : signed
                }
                transaction.categoryID = existing.categoryID ?? transaction.categoryID
                transaction.notes = existing.notes
                transaction.merchant = existing.merchant
                transaction.splits = existing.splits
            }
            transactions.append(transaction)
        }
        return transactions
    }

    /// Apply inside the caller's persisted atomic mutation. Existing pending rows are replaced, never duplicated.
    @discardableResult public static func commit(_ preview: ImportPreview, into state: inout FinanceState, environmentID: String) throws -> ImportCommitResult {
        guard preview.environmentID == environmentID else { throw ImportError.environmentMismatch }
        if !preview.holdingRows.isEmpty || !preview.activityRows.isEmpty { return try commitInvestments(preview, into: &state, environmentID: environmentID) }
        if state.importBatches.contains(where: { $0.fileHash == preview.fileHash && $0.accountID == preview.accountID }) { return ImportCommitResult(added: 0, updated: 0, skipped: preview.selectedRecordCount, transactionIDs: [], batchID: preview.id) }
        let currentPreview = review(preview, in: state)
        let incoming = try transactions(from: currentPreview, in: state, environmentID: environmentID)
        var candidate = state
        var added = 0, updated = 0
        var indices = Dictionary(candidate.transactions.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for transaction in incoming {
            if let index = indices[transaction.id] { candidate.transactions[index] = transaction; updated += 1 }
            else { indices[transaction.id] = candidate.transactions.count; candidate.transactions.append(transaction); added += 1 }
        }
        if !incoming.isEmpty {
            // Learn from this import: bump remembered payees and store the decisions the
            // reviewer made explicitly, so next month needs no corrections.
            PayeeMemory.record(imported: incoming, from: currentPreview, into: &candidate)
            let signature = PayeeMemory.signature(for: currentPreview)
            if let index = candidate.importProfiles.firstIndex(where: { $0.key == signature }) {
                candidate.importProfiles[index].accountID = preview.accountID
                candidate.importProfiles[index].fileName = preview.fileName
                candidate.importProfiles[index].lastImportDate = preview.fileHash.isEmpty ? nil : FinanceDate.today
                candidate.importProfiles[index].revision += 1
                if let mapping = preview.mapping { candidate.importProfiles[index].mapping = mapping }
            } else {
                candidate.importProfiles.append(ImportProfile(key: signature, accountID: preview.accountID, mapping: preview.mapping, fileName: preview.fileName, lastImportDate: FinanceDate.today))
            }
            candidate.importBatches.append(ImportBatch(id: preview.id, fileName: preview.fileName, fileHash: preview.fileHash, accountID: preview.accountID, transactionIDs: incoming.map(\.id), startDate: incoming.map(\.date).min(), endDate: incoming.map(\.date).max()))
            for index in candidate.reconciliations.indices where candidate.reconciliations[index].accountID == preview.accountID {
                if incoming.contains(where: { $0.date <= candidate.reconciliations[index].date }) { candidate.reconciliations[index].isStale = true }
            }
        }
        try FinanceEngine.validate(candidate)
        state = candidate
        return ImportCommitResult(added: added, updated: updated, skipped: preview.selectedRows.count - incoming.count, transactionIDs: incoming.map(\.id), batchID: preview.id)
    }

    private static func transactionSourceIndex(_ transactions: [Transaction]) -> ([String: Transaction], Set<String>) {
        var first: [String: Transaction] = [:], ambiguous = Set<String>()
        for transaction in transactions {
            guard let source = transaction.sourceID else { continue }
            if first[source] == nil { first[source] = transaction } else { ambiguous.insert(source) }
        }
        return (first, ambiguous)
    }
    private static func sameImportedTransaction(_ a: ImportRow, _ b: ImportRow) -> Bool {
        a.date == b.date && a.merchant == b.merchant && a.signedAmount == b.signedAmount && a.categoryHint == b.categoryHint && a.isPending == b.isPending && a.kindOverride == b.kindOverride && a.destinationAccountID == b.destinationAccountID
    }
    private static func matchesStatement(_ transaction: Transaction, row: ImportRow, accountID: String) -> Bool {
        let signed = transaction.kind == .transfer && transaction.destinationAccountID == accountID ? transaction.amount : transaction.signedAmount
        guard transaction.date == row.date, signed == row.signedAmount else { return false }
        if let kind = row.kindOverride, kind != transaction.kind { return false }
        if row.kindOverride == .transfer, let other = row.destinationAccountID {
            return (transaction.accountID == accountID ? transaction.destinationAccountID : transaction.accountID) == other
        }
        return true
    }
    private static func addIdentityIssue(_ issue: String, to row: inout ImportRow) {
        if !row.issues.contains(issue) { row.issues.append(issue); row.reviewed = false }
    }

    // An inflow transfer is stored on its outflow leg. Its batch still identifies the
    // statement account, so institution IDs remain deduplicated in the correct account.
    private static func importedTransactions(in state: FinanceState, accountID: String) -> [Transaction] {
        let origins = Dictionary(state.importBatches.map { ($0.id, $0.accountID) }, uniquingKeysWith: { first, _ in first })
        return state.transactions.filter { transaction in
            if let batch = transaction.importBatchID, let origin = origins[batch] { return origin == accountID }
            return transaction.accountID == accountID
        }
    }

    private static func recognizedLines(_ observations: [VNRecognizedTextObservation]) -> String {
        var groups: [[VNRecognizedTextObservation]] = []
        for observation in observations.sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
            if let index = groups.firstIndex(where: { group in
                guard let anchor = group.first else { return false }
                return abs(anchor.boundingBox.midY - observation.boundingBox.midY) < max(0.006, min(anchor.boundingBox.height, observation.boundingBox.height) * 0.55)
            }) { groups[index].append(observation) }
            else { groups.append([observation]) }
        }
        return groups.map { group in group.sorted { $0.boundingBox.minX < $1.boundingBox.minX }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "  ") }.joined(separator: "\n")
    }

    private static func normalizeHeader(_ value: String) -> String { value.lowercased().filter { $0.isLetter || $0.isNumber } }
    /// Letters from a file name only, so `chase-oct.csv` and `chase-nov.csv` share a signature.
    static func lettersOnly(_ value: String) -> String {
        // Statements are usually named per month; the month and year say nothing about the layout.
        let months: Set<String> = ["january","february","march","april","may","june","july","august","september","october","november","december",
                                   "jan","feb","mar","apr","jun","jul","aug","sep","sept","oct","nov","dec"]
        var text = value.lowercased()
        for month in months { text = text.replacingOccurrences(of: month, with: " ") }
        text = text.replacingOccurrences(of: #"\d+"#, with: " ", options: .regularExpression)
        return text.filter(\.isLetter)
    }
    private static func absDecimal(_ value: Decimal) -> Decimal { value < 0 ? -value : value }
    private static func checkCancellation() throws { if Task<Never, Never>.isCancelled { throw ImportError.cancelled } }
    private static func detectDelimiter(_ text: String) -> Character {
        let first = text.components(separatedBy: .newlines).first ?? ""
        let choices: [Character] = [",", ";", "\t"]
        return choices.max(by: { left, right in first.filter { $0 == left }.count < first.filter { $0 == right }.count }) ?? ","
    }
    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) else { return nil }; return String(text[r])
        }
    }
    private static func tag(_ name: String, in text: String) -> String? {
        captures("(?is)<\(name)\\s*>([^<\\r\\n]*)", in: text).first?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func decodedEntities(_ string: String) -> String {
        string.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
    }
}

public struct ImportCommitResult: Codable, Sendable {
    public var added: Int; public var updated: Int; public var skipped: Int; public var transactionIDs: [String]; public var batchID: String
    public init(added: Int, updated: Int, skipped: Int, transactionIDs: [String], batchID: String) { self.added = added; self.updated = updated; self.skipped = skipped; self.transactionIDs = transactionIDs; self.batchID = batchID }
}
