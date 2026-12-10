import Foundation

public struct HistoricalQueryTool: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue
}

/// Pure read queries. Callers must supply only authorized accounts and transactions.
public enum HistoricalQueries {
    public static let tools: [HistoricalQueryTool] = {
        let text: JSONValue = .object(["type":.string("string"),"minLength":.number(1),"maxLength":.number(200)])
        let month: JSONValue = .object(["type":.string("string"),"pattern":.string("^[0-9]{4}-(0[1-9]|1[0-2])$")])
        let common: [String:JSONValue] = ["merchant":text,"start_month":month,"end_month":month]
        func tool(_ name:String,_ description:String,_ fields:[String:JSONValue],_ required:[String]=[]) -> HistoricalQueryTool {
            HistoricalQueryTool(name:name,description:description,inputSchema:.object(["type":.string("object"),"properties":.object(fields),"required":.array(required.map{.string($0)}),"additionalProperties":.bool(false)]))
        }
        var page=common
        page["limit"] = .object(["type":.string("integer"),"minimum":.number(1),"maximum":.number(100)])
        page["offset"] = .object(["type":.string("integer"),"minimum":.number(0),"maximum":.number(1_000_000)])
        return [tool("resolve_merchants","Find actual merchant descriptors, including normalized statement aliases. Choose a candidate; do not merge ambiguous candidates.",["query":text],["query"]),tool("get_history_coverage","Discover observed ledger dates; observations do not prove complete statement coverage.",[:]),tool("get_monthly_spending","Exact posted expense totals and refunds by month. Missing history is unknown, never proven zero. Resolve merchant first; merchant matches an exact descriptor.",common),tool("get_supporting_transactions","Page posted expenses supporting monthly totals, in date/ID order. Raw statement text omitted.",page)]
    }()
    private static func money(_ value:Decimal)->JSONValue{.string(NSDecimalNumber(decimal:value).stringValue)}
    private static func monthIndex(_ value:String)throws->Int {
        guard value.range(of:#"^[0-9]{4}-(0[1-9]|1[0-2])$"#,options:.regularExpression) != nil,let y=Int(value.prefix(4)),let m=Int(value.suffix(2)),y>0 else{throw VaultError.message("INVALID_ARGUMENT: Invalid calendar month")}
        return y*12+m-1
    }
    private static func monthName(_ index:Int)->String{String(format:"%04d-%02d",index/12,index%12+1)}
    /// Candidate names are suggestions. Only a selected descriptor or an explicitly
    /// approved alias may contribute transactions to a merchant total.
    public static func merchantCandidates(for query: String, among names: Set<String>) -> [String] {
        let normalized = PayeeMemory.normalize(query)
        return names.filter {
            $0.localizedCaseInsensitiveContains(query)
                || (!normalized.isEmpty && PayeeMemory.normalize($0).contains(normalized))
        }.sorted()
    }

    public static func postedExpenses(in transactions: [Transaction], from startMonth: String, through endMonth: String,
                                      merchant: String?, approvedAliases: [HistoricalMerchantAlias] = []) -> [Transaction] {
        transactions.filter { transaction in
            let month = FinanceDate.month(transaction.date)
            guard transaction.kind == .expense, transaction.status == .posted,
                  startMonth <= month, month <= endMonth else { return false }
            guard let merchant else { return true }
            return transaction.merchant.caseInsensitiveCompare(merchant) == .orderedSame || approvedAliases.contains {
                $0.accountID == transaction.accountID && $0.startMonth <= month && month <= $0.endMonth
                    && $0.merchant.caseInsensitiveCompare(merchant) == .orderedSame
                    && $0.alias.caseInsensitiveCompare(transaction.merchant) == .orderedSame
            }
        }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    /// Account and alias scope come from trusted local UI state, outside the model tool schema.
    public static func execute(tool: String, arguments: [String: JSONValue], state: FinanceState,
                               accountID: String? = nil, approvedAliases: [HistoricalMerchantAlias] = []) throws -> JSONValue {
        guard let spec=tools.first(where:{$0.name==tool}),let fields=spec.inputSchema.objectValue?["properties"]?.objectValue else{throw VaultError.message("UNKNOWN_TOOL")}
        for (key,value) in arguments where key != "environment_id" {
            guard fields[key] != nil else{throw VaultError.message("INVALID_ARGUMENT: Unknown field \(key)")}
            if key == "limit" || key == "offset" {
                guard case .number = value, let n=value.intValue,n >= (key == "limit" ? 1:0),n <= (key == "limit" ? 100:1_000_000) else{throw VaultError.message("INVALID_ARGUMENT: Invalid pagination")}
            }else{guard let s=value.stringValue,!s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,s.count<=200 else{throw VaultError.message("INVALID_ARGUMENT: Invalid text")}}
        }
        let scopedAccounts = state.accounts.filter { accountID == nil || $0.id == accountID }
        guard accountID == nil || !scopedAccounts.isEmpty else {
            throw VaultError.message("INVALID_ARGUMENT: Unknown account scope")
        }
        let scopedAccount = accountID == nil ? nil : scopedAccounts.first
        let transactions = state.transactions.filter { accountID == nil || $0.accountID == accountID }
        let dates=transactions.map(\.date).sorted()
        let first=dates.first,last=dates.last
        let coverage:JSONValue = .object(["first_date":first.map{.string($0)} ?? .null,"last_date":last.map{.string($0)} ?? .null,"completeness":.string("unknown: transaction observations do not prove complete statements"),"account_ids":.array(scopedAccounts.map{.string($0.id)}),"currency":.string(state.currency)])
        if tool == "get_history_coverage" {return coverage}
        if tool == "resolve_merchants" {
            guard let query=arguments["query"]?.stringValue else{throw VaultError.message("INVALID_ARGUMENT: query required")}
            let names = merchantCandidates(for: query, among: Set(transactions.map(\.merchant)))
            return .object(["candidates":.array(names.prefix(100).map{.string($0)}),"total":.number(Decimal(names.count)),"truncated":.bool(names.count>100),"matching":.string("Exact descriptor required for merchant filter; normalized aliases are candidates only")])
        }
        let start=try arguments["start_month"]?.stringValue.map(monthIndex) ?? first.map{try monthIndex(String($0.prefix(7)))}
        let end=try arguments["end_month"]?.stringValue.map(monthIndex) ?? last.map{try monthIndex(String($0.prefix(7)))}
        guard let start,let end else{return .object(["coverage":coverage,"months":.array([]),"average":.null,"denominator":.number(0)])}
        guard end>=start,end-start<1200 else{throw VaultError.message("INVALID_ARGUMENT: Range must be ordered and at most 1200 months")}
        let merchant=arguments["merchant"]?.stringValue
        let startMonth = monthName(start), endMonth = monthName(end)
        let aliases = approvedAliases.filter { approval in
            approval.accountID == accountID && approval.startMonth <= endMonth && startMonth <= approval.endMonth
                && merchant.map { approval.merchant.caseInsensitiveCompare($0) == .orderedSame } == true
        }
        let aliasEvidence: JSONValue = .array(aliases.map(\.evidence))
        let matchPolicy: JSONValue = .string(aliases.isEmpty ? "exact" : "approved_aliases")
        let matches = postedExpenses(in: transactions, from: startMonth, through: endMonth,
                                     merchant: merchant, approvedAliases: aliases)
        let matchedAccounts=Set(matches.map(\.accountID))
        guard !state.accounts.contains(where:{matchedAccounts.contains($0.id) && $0.currency != state.currency}) else{throw VaultError.message("MIXED_CURRENCY: Monthly spending requires accounts in the environment currency; no FX conversion is inferred")}
        if tool == "get_supporting_transactions" {
            let offset=arguments["offset"]?.intValue ?? 0,limit=arguments["limit"]?.intValue ?? 50
            return .object(["coverage":coverage,"merchant_match":matchPolicy,"applied_aliases":aliasEvidence,"total":.number(Decimal(matches.count)),"next_offset":offset+limit<matches.count ? .number(Decimal(offset+limit)):.null,"transactions":.array(matches.dropFirst(offset).prefix(limit).map{t in .object(["id":.string(t.id),"account_id":.string(t.accountID),"date":.string(t.date),"merchant":.string(t.merchant),"currency":.string(state.accounts.first(where:{$0.id==t.accountID})?.currency ?? state.currency),"expense_amount":money(t.amount)])})])
        }
        let grouped=Dictionary(grouping:matches,by:{String($0.date.prefix(7))})
        var total:Decimal=0
        let today = FinanceDate.today
        let rows=(start...end).map{index -> JSONValue in
            let name=monthName(index),items=grouped[name] ?? []
            let gross=items.filter{$0.amount>0}.reduce(Decimal(0)){$0+$1.amount},refunds=items.filter{$0.amount<0}.reduce(Decimal(0)){$0-$1.amount}
            total += gross-refunds
            let outside=first == nil || name<String(first!.prefix(7)) || name>String(last!.prefix(7))
            let edge=name==first.map{String($0.prefix(7))} || name==last.map{String($0.prefix(7))} || name==FinanceDate.month(today)
            let endOfMonth = FinanceDate.endOfMonth(name)
            var statementIDs: [String] = []
            if let account = scopedAccount, account.valuationMode != .manual, endOfMonth <= today {
                let accountCoverage = FinanceEngine.accountCoverage(account, in: state, from: name + "-01",
                                                                   through: endOfMonth, evidenceThrough: today)
                if accountCoverage.unverifiedPeriods.isEmpty {
                    statementIDs = accountCoverage.statementReconciliationIDs
                }
            }
            return .object(["month":.string(name),"gross":money(gross),"refunds":money(refunds),"net":money(gross-refunds),"transaction_count":.number(Decimal(items.count)),"coverage":.string(!statementIDs.isEmpty ? "statement_covered" : outside ? "outside_observed_history" : edge ? "partial_or_unknown" : "unknown"),"statement_backed_zero":.bool(items.isEmpty && !statementIDs.isEmpty),"statement_reconciliation_ids":.array(statementIDs.map{.string($0)}),"zero_observed_spending":.bool(items.isEmpty)])
        }
        return .object(["coverage":coverage,"merchant_match":matchPolicy,"applied_aliases":aliasEvidence,"months":.array(rows),"net":money(total),"average":money(total/Decimal(end-start+1)),"denominator":.number(Decimal(end-start+1)),"average_basis":.string("All requested calendar months including zero observed months; incomplete history can understate spending"),"policy":.string("Posted expense records only; positive amounts are spending, negative expense amounts refunds. Income, transfers, adjustments and pending records excluded. No FX conversion.")])
    }
}
