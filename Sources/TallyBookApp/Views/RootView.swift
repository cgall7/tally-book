import SwiftUI
import FinanceCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var commandPalette = false
    @State private var newTransaction = false
    @State private var searchCommand = ""
    @State private var environmentPopover = false
    private let workspacePages = ["Overview", "Weekly Review", "Transactions", "Budget", "Accounts", "Portfolio"]
    private let planningPages = ["Goals", "Reports"]
    private var pages: [String] { workspacePages + planningPages + ["Settings"] }
    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topbar
                if model.selectedPage == "Settings" {
                    SettingsView()
                } else if model.environments.filter({ !$0.archived }).isEmpty {
                    VStack(spacing: 0) {
                        EmptyState(icon: "house.and.flag", title: "No environments yet", detail: "Create a private environment, or open the demo household.", brandMark: true, action: "Create an environment", perform: { model.showingNewEnvironment = true })
                        Button("Explore the fictional demo →") { model.createEnvironment(name: "The Morgan family · Demo", demo: true) }.buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(TallyBookTheme.forest).padding(.bottom, 70)
                    }
                } else if model.state == nil {
                    EmptyState(icon: "lock", title: "Locked", detail: "Unlock \(model.activeEnvironment?.name ?? "your environment") to see your finances. Everything stays on this Mac.", action: "Unlock environment", perform: { if let id = model.activeEnvironment?.id { model.unlockEnvironment(id: id) } })
                } else {
                    VStack(spacing: 0) {
                        pageContent.id(model.activeEnvironment?.id)
                        // One question bar, on every page, scoped to that page.
                        if let focus = AskFocus.page(model.selectedPage) {
                            AskBar(ask: model.ask, focus: focus)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(TallyBookTheme.canvas)
        }
        .frame(minWidth: 960, minHeight: 680)
        .foregroundStyle(TallyBookTheme.ink)
        .tint(TallyBookTheme.forest)
        .overlay(alignment: .bottom) { if let notice = model.notice { Text(notice).font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.canvas).padding(.horizontal, 17).padding(.vertical, 10).background(TallyBookTheme.ink, in: Capsule()).padding(.bottom, 16).onTapGesture { model.notice = nil } } }
        .task(id: model.notice) {
            guard let notice = model.notice else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled && model.notice == notice { model.notice = nil }
        }
        .sheet(isPresented: $model.showingNewEnvironment) { EnvironmentEditor() }
        .sheet(isPresented: $newTransaction) { TransactionEditor(transaction: nil) }
        .sheet(isPresented: $commandPalette) { commandView }
        .alert("Something needs your attention", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
    private var sidebar: some View {
        GeometryReader { geometry in
        let compact = geometry.size.height < 850
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                TallyBookBrandMark(size: 34)
                Text("tally book").font(.system(size: 23, weight: .semibold, design: .serif)).tracking(-0.8)
            }.frame(height:34).fixedSize(horizontal:false,vertical:true).padding(.horizontal, 22).padding(.top, 30).padding(.bottom, compact ? 21:29)
            environmentMenu.padding(.horizontal, 14)
            Eyebrow(text: "Your workspace", color: TallyBookTheme.sidebarSecondary).padding(.horizontal, 25).padding(.top, compact ? 22:30).padding(.bottom, compact ? 8:11)
            ForEach(workspacePages, id: \.self) { sidebarRow($0, compact: compact) }
            Eyebrow(text: "Planning", color: TallyBookTheme.sidebarSecondary).padding(.horizontal, 25).padding(.top, compact ? 18:26).padding(.bottom, compact ? 8:11)
            ForEach(planningPages, id: \.self) { sidebarRow($0, compact: compact) }
            Spacer(minLength: compact ? 8:20)
            if model.activeEnvironment?.isDemo == true && !compact {
                VStack(alignment: .leading, spacing: 7) {
                    HStack { Image(systemName: "sparkles"); Text("Demo environment").fontWeight(.medium) }.font(.system(size: 11))
                    Text("These are fictional finances. Create an environment for your own.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.sidebarSecondary).lineSpacing(3)
                    Button("Create environment") { model.showingNewEnvironment = true }.font(.system(size: 10, weight: .semibold)).buttonStyle(.plain).padding(.top, 3)
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(TallyBookTheme.sidebarSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 12)).padding(14)
            }
            sidebarRow("Settings", compact: compact)
            HStack(spacing: 7) {
                Circle().fill(model.state == nil ? TallyBookTheme.ochre : TallyBookTheme.chart).frame(width: 5, height: 5)
                Text(model.state == nil ? "Vault locked" : "Stored on this Mac").font(.system(size: 10)).foregroundStyle(TallyBookTheme.sidebarSecondary)
                Spacer()
                Button { model.lockCurrent() } label: { Image(systemName: "lock").font(.system(size: 11)) }.buttonStyle(.plain).help("Lock current environment")
            }.fixedSize(horizontal:false,vertical:true).padding(.horizontal, 24).padding(.top, compact ? 10:20).padding(.bottom, compact ? 20:24)
        }.foregroundStyle(TallyBookTheme.sidebarInk).frame(width:218,height:geometry.size.height,alignment:.top)
        }.frame(width: 218).background(TallyBookTheme.sidebar)
            .overlay(alignment: .trailing) { Rectangle().fill(TallyBookTheme.sidebarLine).frame(width: 1) }
    }
    private var environmentMenu: some View {
        Button { environmentPopover.toggle() } label: {
            HStack(spacing: 10) {
                Text(String((model.activeEnvironment?.name ?? "T").prefix(1)).uppercased())
                    .font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30)
                    .background(TallyBookTheme.sidebarSurface, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.activeEnvironment?.name ?? "Your environment").font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    Text(model.activeEnvironment?.isDemo == true ? "DEMO ENVIRONMENT" : "LOCAL ENVIRONMENT").font(.system(size: 8, weight: .medium)).tracking(0.45).foregroundStyle(TallyBookTheme.sidebarSecondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(TallyBookTheme.sidebarSecondary)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle()).background(TallyBookTheme.sidebarSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(TallyBookTheme.sidebarLine.opacity(0.7), lineWidth: 1))
        }.buttonStyle(.plain).foregroundStyle(TallyBookTheme.sidebarInk)
        .accessibilityLabel("Switch environment. Current environment: " + (model.activeEnvironment?.name ?? "None"))
        .popover(isPresented: $environmentPopover, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "Your environments").padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
                ForEach(model.environments.filter { !$0.archived }) { environment in
                    Button {
                        environmentPopover = false
                        model.selectEnvironment(id: environment.id)
                    } label: {
                        HStack(spacing: 10) {
                            Text(String(environment.name.prefix(1))).font(.system(size: 13, weight: .semibold)).frame(width: 31, height: 31).background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(environment.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                                Text(environment.isDemo ? "Fictional demo" : "Private local vault").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                            }
                            Spacer()
                            if environment.id == model.activeEnvironment?.id { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(TallyBookTheme.forest) }
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            .background(environment.id == model.activeEnvironment?.id ? TallyBookTheme.raised : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                }
                Divider().padding(.vertical, 5)
                Button { environmentPopover = false; model.showingNewEnvironment = true } label: { Label("Create an environment", systemImage: "plus").font(.system(size: 12, weight: .medium)).padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                Button { environmentPopover = false; model.selectedPage = "Settings" } label: { Label("Manage environments", systemImage: "person.2").font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
            }.padding(12).frame(width: 285).background(TallyBookTheme.canvas).foregroundStyle(TallyBookTheme.ink)
        }
    }
    private func sidebarRow(_ page: String, compact: Bool = false) -> some View {
        let selected = model.selectedPage == page
        return Button { model.selectedPage = page } label: {
            HStack(spacing: 12) {
                Image(systemName: icon(page)).font(.system(size: 14, weight: selected ? .semibold : .regular)).frame(width: 18)
                Text(page).font(.system(size: 12, weight: selected ? .semibold : .regular))
                Spacer()
                if page == "Transactions", let count = model.state?.transactions.filter({ $0.categoryID == nil && $0.kind == .expense }).count, count > 0 {
                    Text("\(count)").font(.system(size: 9, weight: .medium)).foregroundStyle(TallyBookTheme.sidebarSecondary).padding(.horizontal, 5).padding(.vertical, 2).background(TallyBookTheme.sidebarSurface, in: RoundedRectangle(cornerRadius: 4))
                }
            }.foregroundStyle(TallyBookTheme.sidebarInk).padding(.horizontal, 12).padding(.vertical, compact ? 9:11)
                .background(selected ? TallyBookTheme.sidebarSelection : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 2)
    }
    private var topbar: some View {
        HStack(spacing: 12) {
            Text(model.selectedPage).font(.system(size: 12, weight: .semibold))
            Text("/").foregroundStyle(TallyBookTheme.line)
            Text(model.activeEnvironment?.name ?? "Welcome").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 230, alignment: .leading)
            if model.isBusy { ProgressView().controlSize(.small) }
            Spacer()
            Button { commandPalette = true } label: { HStack(spacing: 7) { Image(systemName: "magnifyingglass"); Text("Search"); Text("⌘ K").foregroundStyle(TallyBookTheme.secondary) }.font(.system(size: 11)) }.buttonStyle(.plain).keyboardShortcut("k", modifiers: .command).padding(.trailing, 8)
            Button { model.showingImport = true } label: { Label("Import", systemImage: "arrow.down.doc") }.buttonStyle(TallyBookButtonStyle()).disabled(model.state == nil).keyboardShortcut("i", modifiers: .command)
            Button { newTransaction = true } label: { Label("Add transaction", systemImage: "plus") }.buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(model.state == nil).keyboardShortcut("n", modifiers: .command)
        }.padding(.horizontal, 32).frame(height: 75).overlay(alignment: .bottom) { Rectangle().fill(TallyBookTheme.line).frame(height: 1) }
    }
    @ViewBuilder private var pageContent: some View {
        switch model.selectedPage {
        case "Weekly Review": WeeklyReviewView()
        case "Transactions": TransactionsView()
        case "Budget": BudgetView()
        case "Accounts": AccountsView()
        case "Portfolio": PortfolioView()
        case "Goals": GoalsView()
        case "Reports": ReportsView()
        case "Settings": SettingsView()
        default: OverviewView()
        }
    }
    private var commandView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Image(systemName: "magnifyingglass"); TextField("Where would you like to go?", text: $searchCommand).textFieldStyle(.plain).font(.system(size: 18)) }.padding(10)
            Divider()
            ForEach(pages.filter { searchCommand.isEmpty || $0.localizedCaseInsensitiveContains(searchCommand) }, id: \.self) { page in
                Button { model.selectedPage = page; commandPalette = false; searchCommand = "" } label: { HStack { Image(systemName: icon(page)).frame(width: 24); Text(page); Spacer(); Image(systemName: "arrow.turn.down.left").foregroundStyle(TallyBookTheme.secondary) }.padding(10).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            Divider()
            Text("Searching within \(model.activeEnvironment?.name ?? "Tally Book")").font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
        }.padding(20).frame(width: 460).background(TallyBookTheme.canvas)
    }
    private func icon(_ page: String) -> String {
        switch page { case "Overview": "square.grid.2x2"; case "Weekly Review": "checklist"; case "Transactions": "arrow.left.arrow.right"; case "Budget": "chart.bar.xaxis"; case "Accounts": "wallet.bifold"; case "Portfolio": "chart.pie"; case "Goals": "flag"; case "Reports": "chart.xyaxis.line"; default: "gearshape" }
    }
}

struct EnvironmentEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var demo = false
    var body: some View {
        EditorFrame(title: "New environment", subtitle: "Choose how to start your private vault.", saveTitle: "Create environment", canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty, cancel: { dismiss() }, save: {
            model.createEnvironment(name: name.trimmingCharacters(in: .whitespaces), demo: demo)
            if model.error == nil { dismiss() }
        }) {
            VStack(alignment: .leading, spacing: 24) {
                Field(title: "Environment name") { TextField("Personal or Household", text: $name) }
                Field(title: "Starting data") {
                    Picker("Starting data", selection: $demo) {
                        Text("Empty vault").tag(false)
                        Text("Fictional demo").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Label("Your accounts, transactions, and goals stay separate from every other environment.", systemImage: "lock.shield").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
            }
        }
    }
}
