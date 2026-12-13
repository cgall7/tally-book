import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

enum ImportAmounts {
    /// An empty selection and an unreadable value both withhold the total.
    /// A verified zero remains a real amount.
    static func net(_ rows: [ImportRow]) -> Decimal? {
        var sum: Decimal?
        for row in rows where row.isSelected {
            guard let amount = row.signedAmount else { return nil }
            sum = (sum ?? 0) + amount
        }
        return sum
    }

    static func listed(_ rows: [ImportHoldingRow]) -> Decimal? {
        var sum: Decimal?
        for row in rows where row.isSelected {
            guard let quantity = row.quantity, quantity >= 0, let price = row.price, price >= 0 else { return nil }
            sum = (sum ?? 0) + quantity * price
        }
        return sum
    }
}

struct ImportWizard:View {
    var inboxException: InboxException? = nil
    @EnvironmentObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var environmentID=""
    @State private var environmentName=""
    @State private var accountID=""
    @State private var source:URL?
    @State private var preview:ImportPreview?
    @State private var loading=false
    @State private var localError:String?
    @State private var editingRow:ImportRow?
    @State private var editingGroup:PayeeGroup?
    @State private var groupExpansion: [String: Bool] = [:]
    @State private var editingHolding:ImportHoldingRow?
    @State private var editingActivity:ImportActivityRow?
    @State private var showMapping=false
    @State private var parseTask:Task<Void,Never>?
    @State private var mapping=CSVMapping()
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack(alignment:.top){
                VStack(alignment:.leading,spacing:7){Eyebrow(text:"Import");SheetHeading(title: "Import your statements");Text("Review before anything is saved.").font(.system(size:12)).foregroundStyle(TallyBookTheme.secondary)}
                Spacer();Pill(text:environmentName,icon:"person.crop.circle");Button{parseTask?.cancel();dismiss()}label:{Image(systemName:"xmark").padding(8)}.buttonStyle(.plain).accessibilityLabel("Close import")
            }.padding(28)
            Divider()
            HStack{
                Text("Import into").font(.system(size:12,weight:.medium))
                Picker("Account",selection:$accountID){Text("Choose an account").tag("");ForEach(model.state?.accounts.filter{!$0.isArchived} ?? []){Text($0.name).tag($0.id)}}.labelsHidden().frame(width:260)
                Spacer()
                if source != nil{if inboxException == nil { Button("Choose another file"){chooseFile()}.buttonStyle(TallyBookButtonStyle()) };if preview?.format=="CSV" || preview?.mapping != nil{Button("Column mapping"){mapping = preview?.mapping ?? CSVMapping(); showMapping=true}.buttonStyle(TallyBookButtonStyle())}}
            }.padding(.horizontal,28).padding(.vertical,18)
            if let localError{Label(localError,systemImage:"exclamationmark.triangle").font(.system(size:12)).foregroundStyle(TallyBookTheme.coral).padding(.horizontal,28).padding(.bottom,12)}
            if loading{VStack(spacing:16){ProgressView();Text("Reading file…").foregroundStyle(TallyBookTheme.secondary);Button("Cancel extraction"){parseTask?.cancel();loading=false}}.frame(maxWidth:.infinity,maxHeight:.infinity)}
            else if let preview{reviewContent(preview)}
            else if let inboxException {
                VStack(spacing: 12) {
                    Text(inboxException.file.lastPathComponent).font(.headline)
                    Text(accountID.isEmpty ? "Choose a destination account to review this file." : inboxException.reason)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            else{
                VStack(spacing:16){Image(systemName:"doc.badge.arrow.up").font(.system(size:38,weight:.light)).foregroundStyle(TallyBookTheme.forest);Text(accountID.isEmpty ? "Choose an account above" : "Choose a statement").font(.system(size:23,weight:.semibold,design:.serif));Text("Drop a CSV, OFX, QFX, or PDF statement here.\nYour files stay on this Mac.").font(.system(size:13)).foregroundStyle(TallyBookTheme.secondary).multilineTextAlignment(.center);Button("Choose a file…"){chooseFile()}.buttonStyle(TallyBookButtonStyle(prominent:true)).disabled(accountID.isEmpty);if model.state?.accounts.isEmpty==true{Text("Create an account first in Accounts.").font(.system(size:12)).foregroundStyle(TallyBookTheme.coral)}}
                    .frame(maxWidth:.infinity,maxHeight:.infinity).background(TallyBookTheme.raised.opacity(0.4),in:RoundedRectangle(cornerRadius:18)).padding(28)
                    .onDrop(of:[UTType.fileURL.identifier],isTargeted:nil){providers in guard !accountID.isEmpty,let p=providers.first else{return false};_ = p.loadObject(ofClass:URL.self){url,_ in guard let url else{return};Task{@MainActor in source=url;parse()}};return true}
            }
            Divider()
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    if let preview {
                        let excluded = preview.rows.count + preview.holdingRows.count + preview.activityRows.count - preview.selectedRecordCount
                        Text("\(preview.selectedRecordCount) selected · \(excluded) excluded · \(preview.unresolvedCount) to review")
                            .font(.system(size: 12, weight: .medium))
                        Text("Only selected records will be saved in \(environmentName).")
                            .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    } else { Text("CSV, OFX, QFX or PDF").font(.caption).foregroundStyle(TallyBookTheme.secondary) }
                }
                Spacer()
                Button("Cancel") { parseTask?.cancel(); dismiss() }.buttonStyle(TallyBookButtonStyle()).keyboardShortcut(.cancelAction)
                if let data = preview {
                    if data.unresolvedCount > 0 {
                        Button("Review next") { reviewNext(data) }.buttonStyle(TallyBookButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    } else {
                        let n = data.selectedRecordCount
                        Button(n == 0 ? "Import selected" : "Import \(n) \(n == 1 ? "record" : "records")") { commitPreview() }
                            .buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(!canCommit)
                    }
                }
            }.padding(20)
        }.frame(width:900,height:640).background(TallyBookTheme.canvas).foregroundStyle(TallyBookTheme.ink)
        .onAppear {
            environmentID = model.activeEnvironment?.id ?? ""
            environmentName = model.activeEnvironment?.name ?? ""
            if let inboxException {
                guard inboxException.environmentID == environmentID else { dismiss(); return }
                source = inboxException.file
                accountID = model.state?.accounts.first { !$0.isArchived && $0.id == inboxException.accountID }?.id ?? ""
            } else {
                accountID = model.state?.accounts.first { !$0.isArchived }?.id ?? ""
            }
        }
        .onChange(of: model.activeEnvironment?.id) { _, id in if id != environmentID { dismiss() } }
        .onChange(of: model.isLocked) { _, locked in if locked { parseTask?.cancel(); dismiss() } }
        .onChange(of: accountID) { _, _ in
            parseTask?.cancel()
            preview = nil
            localError = nil
            loading = false
            if !accountID.isEmpty && source != nil { parse() }
        }
        .onDisappear{parseTask?.cancel()}
        .sheet(item:$editingRow){row in ImportRowEditor(row:row,accounts:transferAccounts,categories:model.state?.categories ?? []){updated in if let i=preview?.rows.firstIndex(where:{$0.id==updated.id}){preview?.rows[i]=updated}}}
        .sheet(item:$editingGroup){group in PayeeGroupEditor(group:group,accounts:transferAccounts,categories:model.state?.categories ?? [],currency:currency){kind,categoryName,destination in applyGroup(group,kind:kind,categoryName:categoryName,destination:destination)}}
        .sheet(item:$editingHolding){row in ImportHoldingEditor(row:row){updated in if let i=preview?.holdingRows.firstIndex(where:{$0.id==updated.id}){preview?.holdingRows[i]=updated}}}
        .sheet(item:$editingActivity){row in ImportActivityEditor(row:row,accountID:accountID,state:model.state ?? FinanceState()){updated in if let i=preview?.activityRows.firstIndex(where:{$0.id==updated.id}){preview?.activityRows[i]=updated}}}
        .sheet(isPresented:$showMapping){mappingSheet}
    }
    private var transferAccounts: [Account] {
        ImportEngine.transferAccounts(model.state?.accounts ?? [], for: accountID)
    }
    private func reviewNext(_ data: ImportPreview) {
        if let row = data.rows.first(where: { $0.isSelected && !$0.isReady }) { editingRow = row }
        else if let row = data.holdingRows.first(where: { $0.isSelected && !$0.isReady }) { editingHolding = row }
        else if let row = data.activityRows.first(where: { $0.isSelected && !$0.isReady }) { editingActivity = row }
    }

    private var isInvestment: Bool { !(preview?.holdingRows.isEmpty ?? true) || !(preview?.activityRows.isEmpty ?? true) }
    private var accountIsInvestment: Bool { model.state?.accounts.contains { $0.id == accountID && $0.kind.isInvestment && $0.valuationMode == .holdings } == true }
    private var canCommit: Bool {
        guard let preview, !model.isLocked, !accountID.isEmpty else { return false }
        let dates = Set(preview.holdingRows.filter(\.isSelected).map(\.priceDate))
        return preview.canCommit && !loading && preview.accountID == accountID && model.activeEnvironment?.id == environmentID && (!isInvestment || accountIsInvestment) && (!preview.holdingsAreCompleteSnapshot || dates.count == 1)
    }
    private var currency: String { model.state?.accounts.first { $0.id == accountID }?.currency ?? model.state?.currency ?? "USD" }
    private func reviewContent(_ data: ImportPreview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(data.fileName, systemImage: "doc.text").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                Pill(text: data.format)
                if data.selectedRecordCount > 0 && data.activityRows.isEmpty {
                    if data.holdingRows.isEmpty {
                        if let total = ImportAmounts.net(data.rows) {
                            Text("Net change " + tallyMoney(total, currency: currency, decimals: 2)).monospacedDigit()
                        } else {
                            Text("Review missing amounts to see net change").foregroundStyle(TallyBookTheme.coral)
                        }
                    } else if let total = ImportAmounts.listed(data.holdingRows) {
                        Text("Listed value " + tallyMoney(total, currency: currency, decimals: 2)).monospacedDigit()
                    } else {
                        Text("Review quantities and prices to see listed value").foregroundStyle(TallyBookTheme.coral)
                    }
                }
            }
            ForEach(data.warnings.prefix(3), id: \.self) { Text($0).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(2) }
            if isInvestment && !accountIsInvestment {
                Label("Choose an account valued as Investment cash + holdings. In Accounts, set its opening balance to cash only before importing positions or trades.", systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(TallyBookTheme.coral)
            }
            if !data.holdingRows.isEmpty {
                Toggle("This file is a complete snapshot of every position on one date", isOn: Binding(get: { preview?.holdingsAreCompleteSnapshot ?? false }, set: { preview?.holdingsAreCompleteSnapshot = $0 })).font(.system(size: 11))
                if data.holdingsAreCompleteSnapshot {
                    Text("Positions omitted from this file will be recorded as zero on the snapshot date. All selected rows must use the same date.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.coral)
                }
                holdingsTable(data)
            } else if !data.activityRows.isEmpty {
                activitiesTable(data)
            } else {
                bankTable(data)
            }
        }.padding(.horizontal, 28).padding(.bottom, 20)
    }
    private func bankTable(_ data: ImportPreview) -> some View {
        let state = model.state ?? FinanceState()
        let rowsByID = Dictionary(data.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = PayeeMemory.groups(of: data.rows, in: state, includeExcluded: true)
        return VStack(spacing: 8) {
            HStack { Text("INCLUDE").frame(width: 50); Text("DATE").frame(width: 90, alignment: .leading); Text("DESCRIPTION").frame(maxWidth: .infinity, alignment: .leading); Text("AMOUNT").frame(width: 110, alignment: .trailing); Text("REVIEW").frame(width: 85, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary).padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if data.rows.isEmpty {
                        VStack(spacing: 8) {
                            Text("Nothing new in this file").font(.system(size: 15, weight: .semibold))
                            Text("Every row is already in your ledger. Importing it again would duplicate those transactions.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                    ForEach(groups) { group in
                        let rows = group.rowIDs.compactMap { rowsByID[$0] }
                        payeeGroupHeader(group, rows: rows)
                        Divider().overlay(TallyBookTheme.line)
                        if isExpanded(group, rows: rows) {
                            ForEach(group.rowIDs, id: \.self) { id in
                                if let row = rowsByID[id] {
                                    bankRow(row, showSelection: group.count > 1)
                                    Divider().overlay(TallyBookTheme.line)
                                }
                            }
                        }
                    }
                }
            }.background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    /// One counterparty, one decision. The header carries the shared classification; the
    /// rows beneath it are the individual charges that decision applies to.
    private func payeeGroupHeader(_ group: PayeeGroup, rows: [ImportRow]) -> some View {
        let selections = rows.map(rowSelection)
        let selected = rows.filter(\.isSelected)
        let total = ImportAmounts.net(selected)
        let needsDecision = selected.contains { $0.requiresClassification && $0.kindOverride == nil }
        let unclassified = group.kind == nil && group.categoryID == nil && group.destinationAccountID == nil
        let label = selected.isEmpty ? "Excluded" : total.map { tallyMoney($0, currency: currency, decimals: 2) } ?? "Missing amount"
        return HStack(spacing: 10) {
            Toggle("Include \(group.displayName)", sources: selections, isOn: \.self)
                .labelsHidden().toggleStyle(.checkbox).frame(width: 38)
            if group.count > 1 {
                let expanded = isExpanded(group, rows: rows)
                Button {
                    groupExpansion[group.key] = !expanded
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 24)
                        .contentShape(Rectangle())
                        .accessibilityLabel("\(expanded ? "Hide" : "Show") \(group.displayName) charges")
                }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.secondary)
            }
            Text(group.count > 1 ? "\(group.count) charges" : groupDate(rows)).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).frame(width: 90, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(group.displayName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if group.isRemembered { Pill(text: "Remembered", color: TallyBookTheme.forest, icon: "checkmark") }
                }
                Text(groupDescription(group, needsDecision: needsDecision)).font(.system(size: 10)).foregroundStyle(needsDecision ? TallyBookTheme.coral : TallyBookTheme.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(label).monospacedDigit().font(.system(size: 12, weight: .medium))
                .foregroundStyle(total == nil && !selected.isEmpty ? TallyBookTheme.coral : TallyBookTheme.ink)
                .frame(width: 110, alignment: .trailing)
            Button(unclassified ? "Classify" : "Change") {
                guard let total else { return }
                var included = group
                included.rowIDs = selected.map(\.id)
                included.total = total
                editingGroup = included
            }.buttonStyle(TallyBookButtonStyle(prominent: needsDecision)).frame(width: 85, alignment: .trailing)
                .disabled(total == nil)
        }.padding(.vertical, 10).padding(.horizontal, 8).background(needsDecision ? TallyBookTheme.coral.opacity(0.04) : TallyBookTheme.raised.opacity(0.35))
    }

    private func rowSelection(_ row: ImportRow) -> Binding<Bool> {
        Binding(get: { row.isSelected }, set: { value in
            if let index = preview?.rows.firstIndex(where: { $0.id == row.id }) {
                preview?.rows[index].isSelected = value
            }
        })
    }

    private func bankRow(_ row: ImportRow, showSelection: Bool) -> some View {
        HStack(spacing: 12) {
            if showSelection {
                Toggle("Include row \(row.sourceRow)", isOn: rowSelection(row))
                    .labelsHidden().toggleStyle(.checkbox).frame(width: 38)
            } else {
                Color.clear.frame(width: 38, height: 1).accessibilityHidden(true)
            }
            Text(importDateLabel(row.date)).lineLimit(1).minimumScaleFactor(0.8).font(.system(size: 11)).frame(width: 90, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) { Text(row.merchant.isEmpty ? "Missing description" : row.merchant).lineLimit(1).font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary); if !row.isReady { Text(row.issues.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(TallyBookTheme.coral).lineLimit(2) } }.frame(maxWidth: .infinity, alignment: .leading)
            Text(row.signedAmount.map { tallyMoney($0, currency: currency, decimals: 2) } ?? "Missing").monospacedDigit().font(.system(size: 12)).frame(width: 110, alignment: .trailing)
            Button(row.isReady ? "Edit" : "Review") { editingRow = row }.buttonStyle(TallyBookButtonStyle(prominent: !row.isReady)).frame(width: 85, alignment: .trailing)
        }.padding(.vertical, 7).padding(.horizontal, 8).padding(.leading, 22)
    }

    private func importDateLabel(_ date: String) -> String {
        date.isEmpty ? "Missing date" : BookDate.label(date)
    }

    private func groupDate(_ rows: [ImportRow]) -> String { rows.first.map { importDateLabel($0.date) } ?? "" }

    private func isExpanded(_ group: PayeeGroup, rows: [ImportRow]) -> Bool {
        if group.count == 1 { return true }
        if let expanded = groupExpansion[group.key] { return expanded }
        return rows.contains { $0.isSelected && !$0.isReady }
    }

    private func groupDescription(_ group: PayeeGroup, needsDecision: Bool) -> String {
        if needsDecision { return "Needs a classification" }
        if group.kind == .transfer {
            let name = model.state?.accounts.first { $0.id == group.destinationAccountID }?.name ?? "another account"
            return group.isRemembered ? "Transfer · \(name) · applied automatically" : "Transfer · \(name)"
        }
        let category = group.categoryID.flatMap { id in model.state?.categories.first { $0.id == id }?.name }
        switch group.kind {
        case .income: return group.isRemembered ? "Income · applied automatically" : "Income"
        case .adjustment: return "Balance adjustment"
        case .expense: return category.map { "\($0)" } ?? "Expense, uncategorized"
        case .transfer: return "Transfer"
        case nil: return category ?? "Uncategorized"
        }
    }
    private func holdingsTable(_ data: ImportPreview) -> some View {
        VStack(spacing: 8) {
            HStack { Text("INCLUDE").frame(width: 50); Text("POSITION").frame(maxWidth: .infinity, alignment: .leading); Text("QUANTITY").frame(width: 90, alignment: .trailing); Text("PRICE").frame(width: 90, alignment: .trailing); Text("AS OF").frame(width: 85, alignment: .trailing); Text("REVIEW").frame(width: 85, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary).padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(data.holdingRows) { row in
                        HStack(spacing: 10) {
                            Toggle("Include position \(row.symbol)", isOn: Binding(get: { preview?.holdingRows.first { $0.id == row.id }?.isSelected ?? false }, set: { value in if let i = preview?.holdingRows.firstIndex(where: { $0.id == row.id }) { preview?.holdingRows[i].isSelected = value } })).labelsHidden().toggleStyle(.checkbox).frame(width: 40)
                            VStack(alignment: .leading, spacing: 4) { Text(row.symbol.isEmpty ? "Missing symbol" : row.symbol).font(.system(size: 12, weight: .semibold)); Text(row.isReady ? row.name : row.issues.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(row.isReady ? TallyBookTheme.secondary : TallyBookTheme.coral).lineLimit(2) }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.quantity.map(Money.exactString) ?? "Missing").font(.system(size: 11)).monospacedDigit().frame(width: 90, alignment: .trailing)
                            Text(row.price.map { tallyUnitPrice($0, currency: currency) } ?? "Missing").font(.system(size: 11)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width: 90, alignment: .trailing)
                            Text(importDateLabel(row.priceDate)).lineLimit(1).minimumScaleFactor(0.8).font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary).frame(width: 85, alignment: .trailing)
                            Button(row.isReady ? "Edit" : "Review") { editingHolding = row }.buttonStyle(TallyBookButtonStyle(prominent: !row.isReady)).frame(width: 85, alignment: .trailing)
                        }.padding(.vertical, 10).padding(.horizontal, 8).background(row.isReady ? Color.clear : TallyBookTheme.coral.opacity(0.04))
                        Divider().overlay(TallyBookTheme.line)
                    }
                }
            }.background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private func activitiesTable(_ data: ImportPreview) -> some View {
        VStack(spacing: 8) {
            HStack { Text("INCLUDE").frame(width: 50); Text("DATE").frame(width: 85, alignment: .leading); Text("ACTIVITY").frame(maxWidth: .infinity, alignment: .leading); Text("QUANTITY").frame(width: 85, alignment: .trailing); Text("CASH").frame(width: 100, alignment: .trailing); Text("REVIEW").frame(width: 85, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(TallyBookTheme.secondary).padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(data.activityRows) { row in
                        HStack(spacing: 10) {
                            Toggle("Include activity row \(row.sourceRow)", isOn: Binding(get: { preview?.activityRows.first { $0.id == row.id }?.isSelected ?? false }, set: { value in if let i = preview?.activityRows.firstIndex(where: { $0.id == row.id }) { preview?.activityRows[i].isSelected = value } })).labelsHidden().toggleStyle(.checkbox).frame(width: 40)
                            Text(importDateLabel(row.date)).lineLimit(1).minimumScaleFactor(0.8).font(.system(size: 11)).frame(width: 85, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) { Text(row.symbol + " · " + (row.kind?.rawValue.capitalized ?? "Unknown activity")).font(.system(size: 12, weight: .medium)); if !row.isReady { Text(row.issues.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(TallyBookTheme.coral).lineLimit(2) } }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.quantity.map(Money.exactString) ?? "Missing").font(.system(size: 11)).monospacedDigit().frame(width: 85, alignment: .trailing)
                            Text(row.amount.map { tallyMoney($0, currency: currency, decimals: 2) } ?? "Missing").font(.system(size: 11)).monospacedDigit().frame(width: 100, alignment: .trailing)
                            Button(row.isReady ? "Edit" : "Review") { editingActivity = row }.buttonStyle(TallyBookButtonStyle(prominent: !row.isReady)).frame(width: 85, alignment: .trailing)
                        }.padding(.vertical, 10).padding(.horizontal, 8).background(row.isReady ? Color.clear : TallyBookTheme.coral.opacity(0.04))
                        Divider().overlay(TallyBookTheme.line)
                    }
                }
            }.background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private var mappingSheet:some View{
        EditorFrame(title:"Map your columns",subtitle:"Use your bank’s headers and date convention.",saveTitle:"Apply mapping",cancel:{showMapping=false},save:{showMapping=false;parse(useMapping:true)}){
            VStack(spacing:16){mappingPicker("Date",selection:$mapping.date);mappingPicker("Description",selection:$mapping.merchant);optionalMappingPicker("Signed amount",selection:$mapping.amount);optionalMappingPicker("Debit / money out",selection:$mapping.debit);optionalMappingPicker("Credit / money in",selection:$mapping.credit);Field(title:"Date format"){Picker("Date format",selection:$mapping.dateFormat){Text("Month first · 12/31/2026").tag("MM/dd/yyyy");Text("Day first · 31/12/2026").tag("dd/MM/yyyy");Text("Year first · 2026-12-31").tag("yyyy-MM-dd")}.labelsHidden()};Toggle("Invert amount signs",isOn:$mapping.invertSign);Field(title:"Decimal separator"){Picker("Decimal separator",selection:$mapping.decimalSeparator){Text("Period (123.45)").tag(".");Text("Comma (123,45)").tag(",")}.labelsHidden()}}
        }
    }
    private func mappingPicker(_ title:String,selection:Binding<String>)->some View{Field(title:title){Picker(title,selection:selection){ForEach(preview?.headers ?? [],id:\.self){Text($0).tag($0)}}.labelsHidden()}}
    private func optionalMappingPicker(_ title:String,selection:Binding<String?>)->some View{Field(title:title){Picker(title,selection:selection){Text("Not used").tag(String?.none);ForEach(preview?.headers ?? [],id:\.self){Text($0).tag(Optional($0))}}.labelsHidden()}}
    private func applyGroup(_ group: PayeeGroup, kind: TransactionKind, categoryName: String?, destination: String?) {
        guard var staged = preview else { return }
        let members = Set(group.rowIDs)
        for i in staged.rows.indices where members.contains(staged.rows[i].id) {
            staged.rows[i].classify(kind, categoryName: categoryName, destination: destination)
        }
        preview = staged
    }
    private func commitPreview(){
        guard let current=preview,let state=model.state,model.activeEnvironment?.id==environmentID else{return}
        let updated=ImportEngine.review(current,in:state)
        preview=updated
        guard current.selectedRecordCount == updated.selectedRecordCount, canCommit else{localError="Your records changed during review. Check the updated rows before importing.";return}
        model.commitImport(updated,source:source)
        if model.error==nil{dismiss()}
    }
    private func chooseFile(){let panel=NSOpenPanel();panel.allowsMultipleSelection=false;panel.allowedContentTypes=[.commaSeparatedText,.tabSeparatedText,.pdf,.data];panel.message="Choose a local bank or card statement.";if panel.runModal() == .OK,let url=panel.url{source=url;parse()}}
    private func parse(useMapping:Bool=false){
        groupExpansion.removeAll()
        guard let source,!accountID.isEmpty,let state=model.state else{return};parseTask?.cancel();loading=true;localError=nil;preview=nil
        let env=environmentID,account=accountID,map=useMapping ? mapping : ((inboxException?.accountID == account ? inboxException?.mapping : nil) ?? model.savedImportMapping(accountID: account))
        parseTask=Task{
            do{let job=Task.detached(priority:.userInitiated){let p=try ImportEngine.preview(url:source,accountID:account,environmentID:env,mapping:map);return ImportEngine.review(p,in:state)};let p=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()});guard !Task.isCancelled else{return}
                try inboxException?.validate(p)
                preview=p;if let m=p.mapping{mapping=m}}
            catch{if !Task.isCancelled{localError=error.localizedDescription}}
            if !Task.isCancelled{loading=false}
        }
    }
}
private struct ImportRowEditor: View {
    @Environment(\.dismiss) var dismiss
    @State var row: ImportRow
    let accounts: [Account]
    let categories: [FinanceCore.Category]
    let save: (ImportRow) -> Void
    @State private var amount = ""
    @State private var kind = "automatic"
    private var canSave: Bool {
        guard ImportEngine.isISODate(row.date), !row.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              tallyDecimal(amount) != nil, !row.requiresClassification || kind != "automatic" else { return false }
        return kind != "transfer" || accounts.contains { $0.id == row.destinationAccountID }
    }
    var body: some View {
        EditorFrame(title: "Review imported transaction", subtitle: "Source row \(row.sourceRow)" + (row.sourcePage.map { " · Page \($0)" } ?? ""), canSave: canSave, cancel: { dismiss() }, save: saveRow) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(ImportEngine.reviewIssues(row.issues, date: row.date), id: \.self) { issue in
                    Label(issue, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(TallyBookTheme.coral)
                }
                Field(title: "Date") { TallyDateField(title: "Transaction date", value: $row.date, use: .recorded) }
                Field(title: "Description") { TextField("Merchant or description", text: $row.merchant) }
                Field(title: "Signed amount · negative = money out") { TextField("-42.50", text: $amount) }
                Field(title: "Classification") {
                    Picker("Kind", selection: $kind) {
                        Text("Use import suggestion").tag("automatic")
                        Text("Expense / refund").tag("expense")
                        Text("Income").tag("income")
                        Text("Transfer").tag("transfer")
                        Text("Balance adjustment").tag("adjustment")
                    }.labelsHidden()
                }
                if kind == "transfer" {
                    Field(title: "Other account") {
                        Picker("Other account", selection: $row.destinationAccountID) {
                            Text("Choose account").tag(String?.none)
                            ForEach(accounts) { Text($0.name).tag(Optional($0.id)) }
                        }.labelsHidden()
                    }
                    if accounts.isEmpty { Text(ImportRow.transferIssue).foregroundStyle(TallyBookTheme.coral).font(.caption) }
                } else if kind != "adjustment" {
                Field(title: "Category") {
                    Picker("Category", selection: $row.categoryHint) {
                        Text("Uncategorized").tag(String?.none)
                        ForEach(categories) { Text($0.name).tag(Optional($0.name)) }
                    }.labelsHidden()
                }
                }
                if !amount.isEmpty && tallyDecimal(amount) == nil {
                    Text("Use a decimal point, for example -42.50.").font(.caption).foregroundStyle(TallyBookTheme.coral)
                }
                Text("Original: " + row.originalText).font(.system(size: 10, design: .monospaced)).foregroundStyle(TallyBookTheme.secondary).textSelection(.enabled)
                Text("Saving confirms the amount, date, and classification, and remembers this payee for future imports.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }
        }.onAppear {
            amount = row.signedAmount.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
            kind = row.kindOverride?.rawValue ?? "automatic"
            if !accounts.contains(where: { $0.id == row.destinationAccountID }) { row.destinationAccountID = nil }
        }
    }
    private func saveRow() {
        row.signedAmount = tallyDecimal(amount)
        guard canSave else { return }
        row.kindOverride = TransactionKind(rawValue: kind)
        if row.kindOverride != .transfer { row.destinationAccountID = nil }
        if row.kindOverride == .transfer || row.kindOverride == .adjustment { row.categoryHint = nil }
        // A category chosen here is a decision, so it needs a kind to be learnable. The
        // sign of the amount is the honest default when the reviewer left kind untouched.
        if row.kindOverride == nil, row.categoryHint != nil, let amount = row.signedAmount {
            row.kindOverride = amount < 0 ? .expense : .income
        }
        row.reviewed = true
        save(row)
        dismiss()
    }
}

/// One decision for every charge from the same counterparty. The chosen classification is
/// written to each staged row and, at import, becomes the remembered payee.
private struct PayeeGroupEditor: View {
    @Environment(\.dismiss) var dismiss
    let group: PayeeGroup
    let accounts: [Account]
    let categories: [FinanceCore.Category]
    let currency: String
    let save: (TransactionKind, String?, String?) -> Void
    @State private var kind = TransactionKind.expense
    @State private var categoryID = ""
    @State private var destination = ""
    var body: some View {
        let total = tallyMoney(group.total, currency: currency, decimals: 2)
        EditorFrame(
            title: group.displayName,
            subtitle: "\(group.count) \(group.count == 1 ? "charge" : "charges") · \(total)",
            saveTitle: "Apply to \(group.count) \(group.count == 1 ? "row" : "rows")",
            canSave: kind != .transfer || accounts.contains { $0.id == destination },
            cancel: { dismiss() },
            save: {
                let name = categories.first { $0.id == categoryID }?.name
                save(kind, name, kind == .transfer ? destination : nil)
                dismiss()
            }
        ) {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Classification", selection: $kind) {
                    Text("Expense").tag(TransactionKind.expense)
                    Text("Income").tag(TransactionKind.income)
                    Text("Transfer").tag(TransactionKind.transfer)
                    Text("Adjustment").tag(TransactionKind.adjustment)
                }.pickerStyle(.segmented)
                if kind == .transfer {
                    Field(title: "Other account") {
                        Picker("Other account", selection: $destination) {
                            Text("Choose account").tag("")
                            ForEach(accounts.filter { !$0.isArchived }) { Text($0.name).tag($0.id) }
                        }.labelsHidden()
                    }
                    if accounts.isEmpty { Text(ImportRow.transferIssue).foregroundStyle(TallyBookTheme.coral).font(.caption) }
                } else if kind != .adjustment {
                    Field(title: "Category") {
                        Picker("Category", selection: $categoryID) {
                            Text("Uncategorized").tag("")
                            ForEach(categories) { Text($0.name).tag($0.id) }
                        }.labelsHidden()
                    }
                }
                Text("Check individual warnings separately, including possible duplicates.").font(.caption)
                Text(group.isRemembered
                     ? "Changes this remembered payee and applies it to these rows. Future imports follow the new classification."
                     : "Applies to the selected \(group.count) \(group.count == 1 ? "row" : "rows") and remembers \(group.displayName) for future imports. Delete it later in Settings → Imports → Payees.")
                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
            }
        }.onAppear {
            kind = group.kind ?? (group.total < 0 ? .expense : .income)
            categoryID = group.categoryID ?? ""
            destination = accounts.first { $0.id == group.destinationAccountID }?.id ?? ""
        }
    }
}
