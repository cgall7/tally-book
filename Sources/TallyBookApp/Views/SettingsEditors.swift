import SwiftUI
import FinanceCore

struct CategoryEditor: View {
    let original: FinanceCore.Category
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = "tag"
    @State private var isIncome = false
    @State private var environmentID = ""
    var body: some View {
        EditorFrame(title: "Edit category", subtitle: original.name, canSave: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, cancel: { dismiss() }, save: save) {
            VStack(alignment: .leading, spacing: 20) {
                Field(title: "Category name") { TextField("Category", text: $name) }
                Field(title: "Symbol") { Picker("Symbol", selection: $icon) { ForEach(Array(Set([original.icon, "tag", "bag", "cart", "house", "car", "heart", "fork.knife", "airplane", "graduationcap", "gift", "banknote"])).sorted(), id: \.self) { Label($0, systemImage: $0).tag($0) } }.labelsHidden() }
                Field(title: "Category type") {
                    Picker("Category type", selection: $isIncome) {
                        Text("Expense").tag(false)
                        Text("Income").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Text("Category type organizes planning suggestions. Existing transaction types and amounts are unchanged.").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
            }
        }.onAppear { name=original.name; icon=original.icon; isIncome=original.isIncome; environmentID=model.activeEnvironment?.id ?? "" }
    }
    private func save() {
        guard environmentID == model.activeEnvironment?.id else { model.error="Reopen this category in its original environment."; return }
        model.mutate(label: "Edited category") { state in
            guard let index=state.categories.firstIndex(where:{$0.id==original.id}),state.categories[index]==original else { throw FinanceError.invalid("This category changed while you were editing. Reopen it to review the current version.") }
            let cleaned=name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !state.categories.contains(where:{$0.id != original.id && $0.name.caseInsensitiveCompare(cleaned) == .orderedSame}) else { throw FinanceError.invalid("A category with that name already exists.") }
            state.categories[index].name=cleaned;state.categories[index].icon=icon;state.categories[index].isIncome=isIncome
        }
        if model.error==nil { dismiss() }
    }
}

struct RuleEditor: View {
    let original: CategorizationRule
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var match=""
    @State private var categoryID=""
    @State private var priority=0
    @State private var environmentID=""
    var body: some View {
        EditorFrame(title:"Edit rule",subtitle:original.exactPurchase == true ? "Matches this entire merchant name on future purchases." : "Rules suggest categories for future imported transactions.",canSave:!match.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !categoryID.isEmpty,cancel:{dismiss()},save:save) {
            VStack(alignment:.leading,spacing:20) {
                Field(title:original.exactPurchase == true ? "Exact merchant name" : "Merchant contains"){TextField("Description to match",text:$match)}
                Field(title:"Category"){Picker("Category",selection:$categoryID){
                    ForEach((model.state?.categories ?? []).filter { original.exactPurchase != true || !$0.isIncome }){Text($0.name).tag($0.id)}
                }.labelsHidden()}
                if original.exactPurchase == true {
                    Text("Capitalization and extra spaces are ignored. Past transactions and explicit categories stay as they are.")
                } else {
                    Field(title:"Priority · higher numbers match first"){Stepper("\(priority)",value:$priority,in:-100...100)}
                    Text("Past transactions keep their reviewed category. A specific rule can use a higher priority than a broad rule.").font(.system(size:11)).foregroundStyle(TallyBookTheme.secondary)
                }
            }
        }.onAppear{match=original.contains;categoryID=original.categoryID;priority=original.priority;environmentID=model.activeEnvironment?.id ?? ""}
    }
    private func save(){
        guard environmentID==model.activeEnvironment?.id else{model.error="Reopen this rule in its original environment.";return}
        model.mutate(label:"Edited categorization rule"){state in
            guard let index=state.rules.firstIndex(where:{$0.id==original.id}),state.rules[index]==original else{throw FinanceError.invalid("This rule changed while you were editing. Reopen it to review the current version.")}
            state.rules[index].contains=match.trimmingCharacters(in:.whitespacesAndNewlines);state.rules[index].categoryID=categoryID;state.rules[index].priority=priority
        }
        if model.error==nil{dismiss()}
    }
}

struct RecurringSuggestionsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: RecurringItem?
    @State private var suggestions:[RecurringSuggestion]=[]
    private var revision:Int{model.currentStore?.document.revision ?? -1}
    var body: some View {
        VStack(alignment:.leading,spacing:20){
            HStack{VStack(alignment:.leading,spacing:7){SheetHeading(title: "Suggested recurring items");Text("Possible monthly patterns from the last six months.").font(.system(size:12)).foregroundStyle(TallyBookTheme.secondary)};Spacer();Button("Done"){dismiss()}.buttonStyle(TallyBookButtonStyle())}
            Text("At least three consecutive monthly observations, with similar dates and amounts. Review each suggestion before adding it to your cash forecast.").font(.system(size:12)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
            if suggestions.isEmpty{EmptyState(icon:"repeat",title:"No suggestions yet",detail:"Import more history, or add a recurring item yourself.").frame(height:220)}
            else{ScrollView{LazyVStack(spacing:14){ForEach(suggestions){suggestion in
                HStack(spacing:16){Image(systemName:suggestion.item.kind == .income ? "arrow.down.left":"repeat").font(.system(size:20)).foregroundStyle(TallyBookTheme.forest);VStack(alignment:.leading,spacing:5){Text(suggestion.item.name).font(.system(size:13,weight:.medium));Text("\(suggestion.observedMonths) months · around day \(suggestion.item.dayOfMonth)").font(.system(size:10)).foregroundStyle(TallyBookTheme.secondary);Text(model.state?.accounts.first{$0.id==suggestion.item.accountID}?.name ?? "").font(.system(size:10)).foregroundStyle(TallyBookTheme.secondary)};Spacer();Text(tallyMoney(suggestion.item.amount,currency:model.state?.accounts.first{$0.id==suggestion.item.accountID}?.currency ?? "USD",decimals:2)).font(.system(size:13,weight:.medium)).monospacedDigit();Button("Review"){selected=suggestion.item}.buttonStyle(TallyBookButtonStyle())}.padding(16).background(TallyBookTheme.surface,in:RoundedRectangle(cornerRadius:12))
            }}}.frame(maxHeight:400)}
        }.padding(28).frame(width:660).background(TallyBookTheme.canvas).foregroundStyle(TallyBookTheme.ink)
        .task(id:revision){guard let state=model.state else{return};let result=await Task.detached{RecurringDetector.suggestions(in:state)}.value;guard !Task.isCancelled else{return};suggestions=result}
        .sheet(item:$selected){RecurringEditor(item:$0,persisted:false)}
    }
}

struct StatementLibrary: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:20){
            HStack{VStack(alignment:.leading,spacing:7){SheetHeading(title: "Retained statements");Text(model.activeEnvironment?.name ?? "").font(.system(size:12)).foregroundStyle(TallyBookTheme.secondary)};Spacer();Button("Done"){dismiss()}.buttonStyle(TallyBookButtonStyle())}
            Text("Original import files are retained inside this encrypted vault. Exporting saves a readable copy to a location you choose.").font(.system(size:12)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
            let attachments=model.currentStore?.document.attachments ?? []
            if attachments.isEmpty{EmptyState(icon:"doc.text",title:"No statements yet",detail:"Imported statement files appear here, stored inside this vault.").frame(height:220)}
            else{ScrollView{LazyVStack(spacing:12){ForEach(attachments){attachment in
                HStack(spacing:12){Image(systemName:"doc.text").font(.system(size:23)).foregroundStyle(TallyBookTheme.forest);VStack(alignment:.leading,spacing:5){Text(attachment.fileName).font(.system(size:12,weight:.medium)).lineLimit(2);Text(ByteCountFormatter.string(fromByteCount:Int64(attachment.data.count),countStyle:.file)).font(.system(size:10)).foregroundStyle(TallyBookTheme.secondary)};Spacer();Button("Export copy…"){if let id=model.activeEnvironment?.id{model.exportStatement(id:attachment.id,environmentID:id)}}.buttonStyle(TallyBookButtonStyle())}.padding(14).background(TallyBookTheme.surface,in:RoundedRectangle(cornerRadius:11))
            }}}.frame(maxHeight:400)}
        }.padding(28).frame(width:640).background(TallyBookTheme.canvas).foregroundStyle(TallyBookTheme.ink)
    }
}
