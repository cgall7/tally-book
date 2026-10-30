import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

struct ImportWizard:View {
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
    @State private var editingHolding:ImportHoldingRow?
    @State private var editingActivity:ImportActivityRow?
    @State private var showMapping=false
    @State private var parseTask:Task<Void,Never>?
    @State private var mapping=CSVMapping()
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack(alignment:.top){
                VStack(alignment:.leading,spacing:7){Eyebrow(text:"Bring your finances together");Text("Import your statements").font(.system(size:27,weight:.semibold));Text("Review every detail before anything changes.").font(.system(size:12)).foregroundStyle(HearthTheme.secondary)}
                Spacer();Pill(text:environmentName,icon:"person.crop.circle");Button{parseTask?.cancel();dismiss()}label:{Image(systemName:"xmark").padding(8)}.buttonStyle(.plain)
            }.padding(28)
            Divider()
            HStack{
                Text("Import into").font(.system(size:12,weight:.medium))
                Picker("Account",selection:$accountID){Text("Choose an account").tag("");ForEach(model.state?.accounts.filter{!$0.isArchived} ?? []){Text($0.name).tag($0.id)}}.labelsHidden().frame(width:260)
                Spacer()
                if source != nil{Button("Choose another file"){chooseFile()}.buttonStyle(HearthButtonStyle());if preview?.format=="CSV" || preview?.mapping != nil{Button("Column mapping"){showMapping=true}.buttonStyle(HearthButtonStyle())}}
            }.padding(.horizontal,28).padding(.vertical,18)
            if let localError{Label(localError,systemImage:"exclamationmark.triangle").font(.system(size:12)).foregroundStyle(HearthTheme.coral).padding(.horizontal,28).padding(.bottom,12)}
            if loading{VStack(spacing:16){ProgressView();Text("Reading locally on your Mac…").foregroundStyle(HearthTheme.secondary);Button("Cancel extraction"){parseTask?.cancel();loading=false}}.frame(maxWidth:.infinity,maxHeight:.infinity)}
            else if let preview{reviewContent(preview)}
            else{
                VStack(spacing:16){Image(systemName:"doc.badge.arrow.up").font(.system(size:38,weight:.light)).foregroundStyle(HearthTheme.forest);Text("A clearer picture starts here.").font(.system(size:23,weight:.semibold));Text("Drop a CSV, OFX, QFX, or PDF statement here.\nYour files stay on this Mac.").font(.system(size:13)).foregroundStyle(HearthTheme.secondary).multilineTextAlignment(.center);Button("Choose a statement"){chooseFile()}.buttonStyle(HearthButtonStyle(prominent:true)).disabled(accountID.isEmpty);if model.state?.accounts.isEmpty==true{Text("Create an account first in Accounts.").font(.system(size:12)).foregroundStyle(HearthTheme.coral)}}
                    .frame(maxWidth:.infinity,maxHeight:.infinity).background(HearthTheme.raised.opacity(0.4),in:RoundedRectangle(cornerRadius:18)).padding(28)
                    .onDrop(of:[UTType.fileURL.identifier],isTargeted:nil){providers in guard !accountID.isEmpty,let p=providers.first else{return false};_ = p.loadObject(ofClass:URL.self){url,_ in guard let url else{return};Task{@MainActor in source=url;parse()}};return true}
            }
            Divider()
            HStack{VStack(alignment:.leading,spacing:3){Text(preview.map{"\($0.selectedRecordCount) selected · \($0.unresolvedCount) need review"} ?? "Nothing is saved until you import.").font(.system(size:11,weight:.medium));Text("Import destination stays bound to \(environmentName).").font(.system(size:10)).foregroundStyle(HearthTheme.secondary)};Spacer();Button("Cancel"){parseTask?.cancel();dismiss()}.buttonStyle(HearthButtonStyle()).keyboardShortcut(.cancelAction);Button("Import \(preview?.selectedRecordCount ?? 0) records"){commitPreview()}.buttonStyle(HearthButtonStyle(prominent:true)).disabled(!canCommit)}.padding(20)
        }.frame(width:900,height:640).background(HearthTheme.canvas).foregroundStyle(HearthTheme.ink)
        .onAppear{environmentID=model.activeEnvironment?.id ?? "";environmentName=model.activeEnvironment?.name ?? "";accountID=model.state?.accounts.first(where:{!$0.isArchived})?.id ?? ""}
        .onChange(of:accountID){_,_ in if source != nil{parse()}}
        .onDisappear{parseTask?.cancel()}
        .sheet(item:$editingRow){row in ImportRowEditor(row:row,accounts:model.state?.accounts ?? [],categories:model.state?.categories ?? []){updated in if let i=preview?.rows.firstIndex(where:{$0.id==updated.id}){preview?.rows[i]=updated}}}
        .sheet(item:$editingHolding){row in ImportHoldingEditor(row:row){updated in if let i=preview?.holdingRows.firstIndex(where:{$0.id==updated.id}){preview?.holdingRows[i]=updated}}}
        .sheet(item:$editingActivity){row in ImportActivityEditor(row:row,accountID:accountID,state:model.state ?? FinanceState()){updated in if let i=preview?.activityRows.firstIndex(where:{$0.id==updated.id}){preview?.activityRows[i]=updated}}}
        .sheet(isPresented:$showMapping){mappingSheet}
    }
    private var isInvestment: Bool { !(preview?.holdingRows.isEmpty ?? true) || !(preview?.activityRows.isEmpty ?? true) }
    private var accountIsInvestment: Bool { model.state?.accounts.contains { $0.id == accountID && $0.kind.isInvestment && $0.valuationMode == .holdings } == true }
    private var canCommit: Bool {
        guard let preview else { return false }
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
                if !data.holdingRows.isEmpty {
                    let total = data.holdingRows.filter(\.isSelected).reduce(Decimal(0)) { $0 + ($1.quantity ?? 0) * ($1.price ?? 0) }
                    Text("Listed value " + hearthMoney(total, currency: currency, decimals: 2)).font(.system(size: 12)).monospacedDigit()
                } else if data.activityRows.isEmpty {
                    Text("Net change " + hearthMoney(data.total, currency: currency, decimals: 2)).font(.system(size: 12)).monospacedDigit()
                }
            }
            ForEach(data.warnings.prefix(3), id: \.self) { Text($0).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary).lineSpacing(2) }
            if isInvestment && !accountIsInvestment {
                Label("Choose an account valued as Investment cash + holdings. In Accounts, set its opening balance to cash only before importing positions or trades.", systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(HearthTheme.coral)
            }
            if !data.holdingRows.isEmpty {
                Toggle("This file is a complete snapshot of every position on one date", isOn: Binding(get: { preview?.holdingsAreCompleteSnapshot ?? false }, set: { preview?.holdingsAreCompleteSnapshot = $0 })).font(.system(size: 11))
                if data.holdingsAreCompleteSnapshot {
                    Text("Positions omitted from this file will be recorded as zero on the snapshot date. All selected rows must use the same date.").font(.system(size: 10)).foregroundStyle(HearthTheme.coral)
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
        VStack(spacing: 8) {
            HStack { Text("INCLUDE").frame(width: 50); Text("DATE").frame(width: 90, alignment: .leading); Text("DESCRIPTION").frame(maxWidth: .infinity, alignment: .leading); Text("AMOUNT").frame(width: 110, alignment: .trailing); Text("REVIEW").frame(width: 85, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HearthTheme.secondary).padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(data.rows) { row in
                        HStack(spacing: 12) {
                            Toggle("Include row \(row.sourceRow)", isOn: Binding(get: { preview?.rows.first { $0.id == row.id }?.isSelected ?? false }, set: { value in if let i = preview?.rows.firstIndex(where: { $0.id == row.id }) { preview?.rows[i].isSelected = value } })).labelsHidden().toggleStyle(.checkbox).frame(width: 38)
                            Text(row.date).font(.system(size: 11)).frame(width: 90, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) { Text(row.merchant.isEmpty ? "Missing description" : row.merchant).lineLimit(1).font(.system(size: 12)); if !row.isReady { Text(row.issues.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(HearthTheme.coral).lineLimit(2) } }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.signedAmount.map { hearthMoney($0, currency: currency, decimals: 2) } ?? "Missing").monospacedDigit().font(.system(size: 12)).frame(width: 110, alignment: .trailing)
                            Button(row.isReady ? "Edit" : "Review") { editingRow = row }.buttonStyle(HearthButtonStyle(prominent: !row.isReady)).frame(width: 85, alignment: .trailing)
                        }.padding(.vertical, 10).padding(.horizontal, 8).background(row.isReady ? Color.clear : HearthTheme.coral.opacity(0.04))
                        Divider().overlay(HearthTheme.line)
                    }
                }
            }.background(HearthTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private func holdingsTable(_ data: ImportPreview) -> some View {
        VStack(spacing: 8) {
            HStack { Text("INCLUDE").frame(width: 50); Text("POSITION").frame(maxWidth: .infinity, alignment: .leading); Text("QUANTITY").frame(width: 90, alignment: .trailing); Text("PRICE").frame(width: 90, alignment: .trailing); Text("AS OF").frame(width: 85, alignment: .trailing); Text("REVIEW").frame(width: 85, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HearthTheme.secondary).padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(data.holdingRows) { row in
                        HStack(spacing: 10) {
                            Toggle("Include position \(row.symbol)", isOn: Binding(get: { preview?.holdingRows.first { $0.id == row.id }?.isSelected ?? false }, set: { value in if let i = preview?.holdingRows.firstIndex(where: { $0.id == row.id }) { preview?.holdingRows[i].isSelected = value } })).labelsHidden().toggleStyle(.checkbox).frame(width: 40)
                            VStack(alignment: .leading, spacing: 4) { Text(row.symbol.isEmpty ? "Missing symbol" : row.symbol).font(.system(size: 12, weight: .semibold)); Text(row.isReady ? row.name : row.issues.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(row.isReady ? HearthTheme.secondary : HearthTheme.coral).lineLimit(2) }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.quantity.map(Money.exactString) ?? "Missing").font(.system(size: 11)).monospacedDigit().frame(width: 90, alignment: .trailing)
                            Text(row.price.map { hearthUnitPrice($0, currency: currency) } ?? "Missing").font(.system(size: 11)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width: 90, alignment: .trailing)
                            Text(row.priceDate).font(.system(size: 10)).foregroundStyle(HearthTheme.secondary).frame(width: 85, alignment: .trailing)
                            Button(row.isReady ? "Edit" : "Review") { editingHolding = row }.buttonStyle(HearthButtonStyle(prominent: !row.isReady)).frame(width: 85, alignment: .trailing)
                        }.padding(.vertical, 10).padding(.horizontal, 8).background(row.isReady ? Color.clear : HearthTheme.coral.opacity(0.04))
                        Divider().overlay(HearthTheme.line)
                    }
                }
            }.background(HearthTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private func activitiesTable(_ data: ImportPreview) -> some View {
        VStack(spacing: 8) {
            HStack { Text("INCLUDE").frame(width: 50); Text("DATE").frame(width: 85, alignment: .leading); Text("ACTIVITY").frame(maxWidth: .infinity, alignment: .leading); Text("QUANTITY").frame(width: 85, alignment: .trailing); Text("CASH").frame(width: 100, alignment: .trailing); Text("REVIEW").frame(width: 85, alignment: .trailing) }.font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(HearthTheme.secondary).padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(data.activityRows) { row in
                        HStack(spacing: 10) {
                            Toggle("Include activity row \(row.sourceRow)", isOn: Binding(get: { preview?.activityRows.first { $0.id == row.id }?.isSelected ?? false }, set: { value in if let i = preview?.activityRows.firstIndex(where: { $0.id == row.id }) { preview?.activityRows[i].isSelected = value } })).labelsHidden().toggleStyle(.checkbox).frame(width: 40)
                            Text(row.date).font(.system(size: 11)).frame(width: 85, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) { Text(row.symbol + " · " + (row.kind?.rawValue.capitalized ?? "Unknown activity")).font(.system(size: 12, weight: .medium)); if !row.isReady { Text(row.issues.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(HearthTheme.coral).lineLimit(2) } }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.quantity.map(Money.exactString) ?? "Missing").font(.system(size: 11)).monospacedDigit().frame(width: 85, alignment: .trailing)
                            Text(row.amount.map { hearthMoney($0, currency: currency, decimals: 2) } ?? "Missing").font(.system(size: 11)).monospacedDigit().frame(width: 100, alignment: .trailing)
                            Button(row.isReady ? "Edit" : "Review") { editingActivity = row }.buttonStyle(HearthButtonStyle(prominent: !row.isReady)).frame(width: 85, alignment: .trailing)
                        }.padding(.vertical, 10).padding(.horizontal, 8).background(row.isReady ? Color.clear : HearthTheme.coral.opacity(0.04))
                        Divider().overlay(HearthTheme.line)
                    }
                }
            }.background(HearthTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private var mappingSheet:some View{
        EditorFrame(title:"Map your columns",subtitle:"Use your bank’s headers and date convention.",saveTitle:"Apply mapping",cancel:{showMapping=false},save:{showMapping=false;parse(useMapping:true)}){
            VStack(spacing:16){mappingPicker("Date",selection:$mapping.date);mappingPicker("Description",selection:$mapping.merchant);optionalMappingPicker("Signed amount",selection:$mapping.amount);optionalMappingPicker("Debit / money out",selection:$mapping.debit);optionalMappingPicker("Credit / money in",selection:$mapping.credit);Field(title:"Date format"){Picker("Date format",selection:$mapping.dateFormat){Text("MM/dd/yyyy").tag("MM/dd/yyyy");Text("dd/MM/yyyy").tag("dd/MM/yyyy");Text("yyyy-MM-dd").tag("yyyy-MM-dd")}.labelsHidden()};Toggle("Invert amount signs",isOn:$mapping.invertSign);Field(title:"Decimal separator"){Picker("Decimal separator",selection:$mapping.decimalSeparator){Text("Period (123.45)").tag(".");Text("Comma (123,45)").tag(",")}.labelsHidden()}}
        }
    }
    private func mappingPicker(_ title:String,selection:Binding<String>)->some View{Field(title:title){Picker(title,selection:selection){ForEach(preview?.headers ?? [],id:\.self){Text($0).tag($0)}}.labelsHidden()}}
    private func optionalMappingPicker(_ title:String,selection:Binding<String?>)->some View{Field(title:title){Picker(title,selection:selection){Text("Not used").tag(String?.none);ForEach(preview?.headers ?? [],id:\.self){Text($0).tag(Optional($0))}}.labelsHidden()}}
    private func commitPreview() {
        guard let current=preview,let state=model.state,model.activeEnvironment?.id==environmentID else{return}
        let updated=ImportEngine.review(current,in:state)
        preview=updated
        guard canCommit else{localError="Your records changed during review. Check the updated rows before importing.";return}
        model.commitImport(updated,source:source)
        if model.error==nil{dismiss()}
    }
    private func chooseFile(){let panel=NSOpenPanel();panel.allowsMultipleSelection=false;panel.allowedContentTypes=[.commaSeparatedText,.tabSeparatedText,.pdf,.data];panel.message="Choose a local bank or card statement.";if panel.runModal() == .OK,let url=panel.url{source=url;parse()}}
    private func parse(useMapping:Bool=false){
        guard let source,!accountID.isEmpty,let state=model.state else{return};parseTask?.cancel();loading=true;localError=nil;preview=nil
        let env=environmentID,account=accountID,map=useMapping ? mapping:model.savedImportMapping(accountID:accountID)
        parseTask=Task{
            do{let job=Task.detached(priority:.userInitiated){let p=try ImportEngine.preview(url:source,accountID:account,environmentID:env,mapping:map);return ImportEngine.review(p,in:state)};let p=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()});guard !Task.isCancelled else{return};preview=p;if let m=p.mapping{mapping=m}}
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
    var body: some View {
        EditorFrame(title: "Review imported transaction", subtitle: "Source row \(row.sourceRow)" + (row.sourcePage.map { " · Page \($0)" } ?? ""), canSave: ImportEngine.isISODate(row.date) && !row.merchant.isEmpty && hearthDecimal(amount) != nil, cancel: { dismiss() }, save: saveRow) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(row.issues, id: \.self) { issue in
                    Label(issue, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(HearthTheme.coral)
                }
                Field(title: "Date (YYYY-MM-DD)") { TextField("2026-10-29", text: $row.date) }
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
                }
                Field(title: "Category") {
                    Picker("Category", selection: $row.categoryHint) {
                        Text("Uncategorized").tag(String?.none)
                        ForEach(categories) { Text($0.name).tag(Optional($0.name)) }
                    }.labelsHidden()
                }
                Text("Original: " + row.originalText).font(.system(size: 10, design: .monospaced)).foregroundStyle(HearthTheme.secondary).textSelection(.enabled)
                Text("Saving confirms that you reviewed the amount, date, and classification.").font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
            }
        }.onAppear {
            amount = row.signedAmount.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
            kind = row.kindOverride?.rawValue ?? "automatic"
        }
    }
    private func saveRow() {
        row.signedAmount = hearthDecimal(amount)
        row.kindOverride = TransactionKind(rawValue: kind)
        row.reviewed = true
        save(row)
        dismiss()
    }
}
