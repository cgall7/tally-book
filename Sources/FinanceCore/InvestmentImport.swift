import Foundation

public struct ImportHoldingRow: Codable, Identifiable, Equatable, Sendable {
    public var id: String; public var symbol: String; public var name: String; public var assetClass: String
    public var quantity: Decimal?; public var price: Decimal?; public var priceDate: String; public var costBasis: Decimal?
    public var sourceID: String; public var sourceRow: Int; public var originalText: String; public var issues: [String]; public var isSelected: Bool; public var reviewed: Bool
    public init(id: String = UUID().uuidString, symbol: String, name: String, assetClass: String = "Equity", quantity: Decimal?, price: Decimal?, priceDate: String, costBasis: Decimal? = nil, sourceID: String, sourceRow: Int, originalText: String = "", issues: [String] = [], isSelected: Bool = true, reviewed: Bool = false) {
        self.id=id;self.symbol=symbol;self.name=name;self.assetClass=assetClass;self.quantity=quantity;self.price=price;self.priceDate=priceDate;self.costBasis=costBasis;self.sourceID=sourceID;self.sourceRow=sourceRow;self.originalText=originalText;self.issues=issues;self.isSelected=isSelected;self.reviewed=reviewed
    }
    public var isReady: Bool { !symbol.isEmpty && quantity != nil && price != nil && (quantity ?? -1) >= 0 && (price ?? -1) >= 0 && (costBasis == nil || (costBasis ?? -1) >= 0) && ImportEngine.isISODate(priceDate) && (issues.isEmpty || reviewed) }
}

public struct ImportActivityRow: Codable, Identifiable, Equatable, Sendable {
    public var id: String; public var date: String; public var symbol: String; public var kind: InvestmentActivityKind?
    public var quantity: Decimal?; public var price: Decimal?; public var amount: Decimal?
    public var sourceID: String; public var sourceRow: Int; public var originalText: String; public var issues: [String]; public var isSelected: Bool; public var reviewed: Bool
    public var afterSnapshotID: String?; public var afterSnapshotRevision: Int?
    public init(id: String = UUID().uuidString, date: String, symbol: String, kind: InvestmentActivityKind?, quantity: Decimal?, price: Decimal?, amount: Decimal?, sourceID: String, sourceRow: Int, originalText: String = "", issues: [String] = [], isSelected: Bool = true, reviewed: Bool = false, afterSnapshotID: String? = nil, afterSnapshotRevision: Int? = nil) {
        self.id=id;self.date=date;self.symbol=symbol;self.kind=kind;self.quantity=quantity;self.price=price;self.amount=amount;self.sourceID=sourceID;self.sourceRow=sourceRow;self.originalText=originalText;self.issues=issues;self.isSelected=isSelected;self.reviewed=reviewed;self.afterSnapshotID=afterSnapshotID;self.afterSnapshotRevision=afterSnapshotRevision
    }
    public var isReady: Bool { !symbol.isEmpty && kind != nil && quantity != nil && price != nil && amount != nil && (quantity ?? -1) >= 0 && (price ?? -1) >= 0 && (amount ?? -1) >= 0 && ImportEngine.isISODate(date) && (issues.isEmpty || reviewed) && (kind != .split || (quantity ?? 0) > 0) }
}

public extension ImportEngine {
    static func previewHoldingsCSV(text: String, fileName: String = "holdings.csv", fileHash: String? = nil, accountID: String, environmentID: String, delimiter: Character = ",") throws -> ImportPreview {
        let table = try parseCSV(text, delimiter: delimiter)
        guard let headers = table.first, table.count > 1 else { throw ImportError.invalidFile("A holdings CSV needs headers and at least one position.") }
        let hash = fileHash ?? fingerprint(Data(text.utf8))
        let columns = InvestmentColumns(headers)
        let si=columns.find(["symbol","ticker"]), ni=columns.find(["name","description","security","securityname"]), qi=columns.find(["quantity","shares","units"]), pi=columns.find(["price","shareprice","unitprice","lastprice"]), di=columns.find(["date","pricedate","asof","valuationdate","snapshotdate"]), bi=columns.find(["costbasis","totalcost","basis"]), ai=columns.find(["assetclass","class","type"])
        var rows: [ImportHoldingRow] = []
        for (offset, record) in table.dropFirst().enumerated() {
            if Task<Never, Never>.isCancelled { throw ImportError.cancelled }
            let value = { (index: Int?) -> String in guard let index, index < record.count else { return "" }; return record[index].trimmingCharacters(in: .whitespacesAndNewlines) }
            let symbol=value(si).uppercased(), quantity=parseAmount(value(qi)), price=parseAmount(value(pi)), date=parseDate(value(di)) ?? ""
            var issues: [String] = []
            if record.count != headers.count { issues.append("Column count differs from the header. Check this row against the source file.") }
            if symbol.isEmpty { issues.append("Enter the security symbol.") }
            if quantity == nil || (quantity ?? 0) < 0 { issues.append("Enter a nonnegative quantity.") }
            if price == nil || (price ?? 0) < 0 { issues.append("Enter a nonnegative unit price.") }
            if date.isEmpty { issues.append("Enter the date of this holdings snapshot.") }
            let rawBasis=value(bi), basis=rawBasis.isEmpty ? nil : parseAmount(rawBasis)
            if !rawBasis.isEmpty && (basis == nil || (basis ?? 0) < 0) { issues.append("Correct or clear the total cost basis.") }
            let isCash=["CASH","USD","US DOLLAR","CASH BALANCE"].contains(symbol)
            if isCash { issues.append("Cash is excluded. Record brokerage cash separately so it is not counted twice.") }
            rows.append(ImportHoldingRow(symbol:symbol,name:value(ni).isEmpty ? symbol:value(ni),assetClass:value(ai).isEmpty ? "Equity":value(ai),quantity:quantity,price:price,priceDate:date,costBasis:basis,sourceID:"holdings:\(hash):\(offset+2)",sourceRow:offset+2,originalText:record.joined(separator:" | "),issues:issues,isSelected:!isCash))
        }
        return ImportPreview(environmentID:environmentID,accountID:accountID,fileName:fileName,fileHash:hash,format:"Holdings CSV",warnings:["This updates the listed position snapshots. Earlier history is preserved.","Enable complete snapshot only if this file lists every holding for one date. Omitted positions will then be set to zero for that date.","Account opening balance represents investment cash only; exclude holdings already represented here."],headers:headers,holdingRows:rows)
    }

    static func previewInvestmentCSV(text: String, fileName: String = "investment-activity.csv", fileHash: String? = nil, accountID: String, environmentID: String, delimiter: Character = ",") throws -> ImportPreview {
        let table = try parseCSV(text, delimiter: delimiter)
        guard let headers = table.first, table.count > 1 else { throw ImportError.invalidFile("An investment activity CSV needs headers and at least one activity.") }
        let hash=fileHash ?? fingerprint(Data(text.utf8)), columns=InvestmentColumns(headers)
        let si=columns.find(["symbol","ticker"]), ki=columns.find(["action","activity","activitytype"]), di=columns.find(["date","transactiondate","tradedate"]), qi=columns.find(["quantity","shares","units","ratio"]), pi=columns.find(["price","shareprice","unitprice"]), ai=columns.find(["amount","cashamount","total","netamount"]), ti=columns.find(["transactionid","id","reference"])
        var rows: [ImportActivityRow] = []
        for (offset, record) in table.dropFirst().enumerated() {
            if Task<Never, Never>.isCancelled { throw ImportError.cancelled }
            let value = { (index: Int?) -> String in guard let index, index < record.count else { return "" }; return record[index].trimmingCharacters(in: .whitespacesAndNewlines) }
            let symbol=value(si).uppercased(), kind=activityKind(value(ki)), date=parseDate(value(di)) ?? ""
            let quantity=parseAmount(value(qi)) ?? (value(qi).isEmpty && [.dividend,.fee].contains(kind) ? Decimal.zero:nil)
            let price=parseAmount(value(pi)) ?? (value(pi).isEmpty && [.dividend,.fee,.split,.transferIn,.transferOut].contains(kind) ? Decimal.zero:nil)
            let rawAmount=parseAmount(value(ai)), amount=rawAmount.map { $0 < 0 ? -$0:$0 } ?? (value(ai).isEmpty && [.split,.transferIn,.transferOut].contains(kind) ? Decimal.zero:nil)
            var issues: [String] = []
            if record.count != headers.count { issues.append("Column count differs from the header. Check this row against the source file.") }
            if symbol.isEmpty { issues.append("Enter the security symbol, or CASH for an account-level fee.") }
            if kind == nil { issues.append("Choose a supported activity type.") }
            if date.isEmpty { issues.append("Enter the transaction date.") }
            if quantity == nil || (quantity ?? 0) < 0 { issues.append("Enter a nonnegative quantity or split ratio.") }
            if price == nil || (price ?? 0) < 0 { issues.append("Enter a nonnegative unit price.") }
            if amount == nil { issues.append("Enter the cash amount. Its direction follows the activity type.") }
            let sourceID=value(ti).isEmpty ? "activity:\(hash):\(offset+2)":"investment-institution:\(value(ti))"
            rows.append(ImportActivityRow(date:date,symbol:symbol,kind:kind,quantity:quantity,price:price,amount:amount,sourceID:sourceID,sourceRow:offset+2,originalText:record.joined(separator:" | "),issues:issues))
        }
        return ImportPreview(environmentID:environmentID,accountID:accountID,fileName:fileName,fileHash:hash,format:"Investment activity CSV",warnings:["Buy/sell amounts are cash paid/received. Fees must be represented once, either in cash amounts or as separate fee activities.","Only activity after a position's snapshot date changes its quantity. Earlier trades are already represented by that snapshot."],headers:headers,activityRows:rows)
    }

    @discardableResult static func commitInvestments(_ preview: ImportPreview, into state: inout FinanceState, environmentID: String) throws -> ImportCommitResult {
        guard preview.environmentID == environmentID else { throw ImportError.environmentMismatch }
        guard let accountIndex=state.accounts.firstIndex(where:{$0.id==preview.accountID && !$0.isArchived}),state.accounts[accountIndex].kind.isInvestment else { throw ImportError.invalidFile("Choose an investment account for this file.") }
        if state.importBatches.contains(where:{$0.fileHash==preview.fileHash && $0.accountID==preview.accountID}) { return ImportCommitResult(added:0,updated:0,skipped:preview.selectedRecordCount,transactionIDs:[],batchID:preview.id) }
        guard state.accounts[accountIndex].valuationMode == .holdings else { throw ImportError.invalidFile("Configure this account as Investment cash + holdings in Accounts first. Its opening balance must contain cash only.") }
        let preview = reviewInvestments(preview, in: state)
        guard preview.canCommit else { throw ImportError.unresolvedRows(max(1,preview.unresolvedCount)) }
        var candidate=state, added=0, updated=0, skipped=0, ids:[String]=[]
        let holdingRows=preview.holdingRows.filter(\.isSelected)
        var seenSymbols=Set<String>()
        let previousKeys = Set(state.holdings.filter { $0.accountID == preview.accountID }.map { $0.symbol.uppercased()+":"+$0.snapshotDate })
        for row in holdingRows {
            guard let quantity=row.quantity,let price=row.price else { throw ImportError.unresolvedRows(1) }
            let key=row.symbol.uppercased()+":"+row.priceDate
            guard seenSymbols.insert(key).inserted else { throw ImportError.invalidFile("The file contains multiple snapshots for \(row.symbol) on \(row.priceDate). Combine or exclude duplicate position rows.") }
            let replacesExisting = previousKeys.contains(key)
            let holding=Holding(id:preview.accountID+":"+row.sourceID,accountID:preview.accountID,symbol:row.symbol,name:row.name,assetClass:row.assetClass,quantity:quantity,price:price,priceDate:row.priceDate,costBasis:row.costBasis,sourceID:row.sourceID,importBatchID:preview.id,sourceRow:row.sourceRow,originalDescription:row.originalText)
            candidate.holdings.append(holding);ids.append(holding.id)
            if replacesExisting { updated += 1 } else { added += 1 }
        }
        if preview.holdingsAreCompleteSnapshot && !holdingRows.isEmpty {
            let dates=Set(holdingRows.map(\.priceDate));guard dates.count==1,let date=dates.first else { throw ImportError.invalidFile("A complete holdings snapshot must use one common date.") }
            let included=Set(holdingRows.map{$0.symbol.uppercased()})
            for old in FinanceEngine.currentHoldings(state,accountID:preview.accountID,asOf:date) where !included.contains(old.symbol.uppercased()) {
                let zero=Holding(accountID:preview.accountID,symbol:old.symbol,name:old.name,assetClass:old.assetClass,quantity:0,price:old.price,priceDate:date,costBasis:0)
                candidate.holdings.append(zero);ids.append(zero.id);updated += 1
            }
        }
        let selectedGroups = Dictionary(grouping: preview.activityRows.filter(\.isSelected), by: \.sourceID)
        for group in selectedGroups.values where group.count > 1 {
            guard group.dropFirst().allSatisfy({ sameImportedActivity(group[0], $0) }) else { throw ImportError.invalidFile("Conflicting activities share an institution ID. Keep only the correct row or exclude them.") }
        }
        var existingActivityIDs = Set(candidate.investmentActivities.map(\.id))
        let existingBySource = Dictionary(grouping: state.investmentActivities.filter { $0.accountID == preview.accountID && $0.sourceID != nil }, by: { $0.sourceID! })
        for row in preview.activityRows where row.isSelected {
            guard let kind=row.kind,let quantity=row.quantity,let price=row.price,let amount=row.amount else { throw ImportError.unresolvedRows(1) }
            let id=preview.accountID+":"+row.sourceID
            if let known = existingBySource[row.sourceID] {
                guard known.count == 1, activityMatches(known[0], row: row) else { throw ImportError.invalidFile("An investment institution ID matches conflicting existing activity. Correct the existing activity or exclude this row.") }
                skipped += 1; continue
            }
            if !existingActivityIDs.insert(id).inserted { skipped += 1;continue }
            candidate.investmentActivities.append(InvestmentActivity(id:id,accountID:preview.accountID,symbol:row.symbol,date:row.date,kind:kind,quantity:quantity,price:price,amount:amount,sourceID:row.sourceID,importBatchID:preview.id,sourceRow:row.sourceRow,originalDescription:row.originalText,afterSnapshotID:row.afterSnapshotID,afterSnapshotRevision:row.afterSnapshotRevision));ids.append(id);added += 1
        }
        if !ids.isEmpty { candidate.importBatches.append(ImportBatch(id:preview.id,fileName:preview.fileName,fileHash:preview.fileHash,accountID:preview.accountID,transactionIDs:ids)) }
        try FinanceEngine.validate(candidate)
        state=candidate
        return ImportCommitResult(added:added,updated:updated,skipped:skipped,transactionIDs:ids,batchID:preview.id)
    }

    static func reviewInvestments(_ preview: ImportPreview, in state: FinanceState) -> ImportPreview {
        var result = preview
        guard !result.holdingRows.isEmpty || !result.activityRows.isEmpty else { return result }
        if state.importBatches.contains(where: { $0.fileHash == result.fileHash && $0.accountID == result.accountID }) {
            for i in result.holdingRows.indices { result.holdingRows[i].isSelected = false }
            for i in result.activityRows.indices { result.activityRows[i].isSelected = false }
            result.warnings.append("This file was already imported into this account. Its records are excluded.")
            return result
        }
        var holdingsByDate: [String: [String: Holding]] = [:]
        func current(_ date: String, symbol: String) -> Holding? {
            if holdingsByDate[date] == nil {
                holdingsByDate[date] = Dictionary(FinanceEngine.currentHoldings(state, accountID: result.accountID, asOf: date).map { ($0.symbol.uppercased(), $0) }, uniquingKeysWith: { first, _ in first })
            }
            return holdingsByDate[date]?[symbol.uppercased()]
        }
        for i in result.holdingRows.indices {
            let row = result.holdingRows[i]
            if let existing = current(row.priceDate, symbol: row.symbol), existing.snapshotDate == row.priceDate, existing.quantity != row.quantity || existing.price != row.price || existing.costBasis != row.costBasis {
                let issue = "A different position snapshot exists on this date. Review before replacing its anchor."
                if !result.holdingRows[i].issues.contains(issue) { result.holdingRows[i].issues.append(issue); result.holdingRows[i].reviewed = false }
            }
        }
        let groups = Dictionary(grouping: result.activityRows.indices.filter { result.activityRows[$0].isSelected }, by: { result.activityRows[$0].sourceID })
        for indices in groups.values where indices.count > 1 {
            let first = indices[0]
            if indices.dropFirst().allSatisfy({ sameImportedActivity(result.activityRows[first], result.activityRows[$0]) }) {
                for i in indices.dropFirst() { result.activityRows[i].isSelected = false; result.activityRows[i].issues.append("Exact duplicate institution ID in this file; excluded.") }
            } else {
                for i in indices { addActivityIdentityIssue("Conflicting activities share one institution ID. Keep only the correct row or exclude them.", to: &result.activityRows[i]) }
            }
        }
        let existingSources = Dictionary(grouping: state.investmentActivities.filter { $0.accountID == result.accountID && $0.sourceID != nil }, by: { $0.sourceID! })
        for i in result.activityRows.indices {
            let row = result.activityRows[i]
            guard row.isSelected else { continue }
            if let known = existingSources[row.sourceID] {
                if known.count == 1 && activityMatches(known[0], row: row) { result.activityRows[i].isSelected = false }
                else { addActivityIdentityIssue("This institution ID matches conflicting existing activity. Correct the existing activity or exclude this row.", to: &result.activityRows[i]) }
                continue
            }
            if let kind = row.kind, [.buy, .sell, .reinvestment, .split, .transferIn, .transferOut].contains(kind), row.afterSnapshotID == nil,
               current(row.date, symbol: row.symbol)?.snapshotDate == row.date {
                let issue = "A same-day position snapshot exists. Confirm this movement happened after it, or exclude the row."
                if !result.activityRows[i].issues.contains(issue) { result.activityRows[i].issues.append(issue); result.activityRows[i].reviewed = false }
            }
        }
        return result
    }

    private static func sameImportedActivity(_ a: ImportActivityRow, _ b: ImportActivityRow) -> Bool {
        a.date == b.date && a.symbol == b.symbol && a.kind == b.kind && a.quantity == b.quantity && a.price == b.price && a.amount == b.amount && a.afterSnapshotID == b.afterSnapshotID && a.afterSnapshotRevision == b.afterSnapshotRevision
    }
    private static func activityMatches(_ activity: InvestmentActivity, row: ImportActivityRow) -> Bool {
        activity.date == row.date && activity.symbol.caseInsensitiveCompare(row.symbol) == .orderedSame && activity.kind == row.kind && activity.quantity == row.quantity && activity.price == row.price && activity.amount == row.amount
    }
    private static func addActivityIdentityIssue(_ issue: String, to row: inout ImportActivityRow) {
        if !row.issues.contains(issue) { row.issues.append(issue); row.reviewed = false }
    }

    private static func activityKind(_ raw: String) -> InvestmentActivityKind? {
        switch raw.lowercased().filter(\.isLetter) {
        case "buy","bought","purchase":return .buy
        case "sell","sold","sale":return .sell
        case "dividend","cashdividend":return .dividend
        case "reinvestment","reinvest","dividendreinvestment":return .reinvestment
        case "fee","fees":return .fee
        case "split","stocksplit":return .split
        case "transferin","receive","received":return .transferIn
        case "transferout","send","sent":return .transferOut
        default:return nil
        }
    }
}

private struct InvestmentColumns {
    var names:[String]
    init(_ headers:[String]){names=headers.map{$0.lowercased().filter(\.isLetter)}}
    func find(_ options:[String])->Int?{names.firstIndex{options.contains($0)}}
}
