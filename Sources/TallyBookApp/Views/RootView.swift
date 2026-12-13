import SwiftUI
import FinanceCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var commandPalette = false
    @FocusState private var navigationFocused: Bool
    @State private var searchCommand = ""
    @State private var environmentPopover = false
    private let workspacePages = ["Overview", "Weekly Review", "Transactions", "Budget", "Accounts", "Portfolio"]
    private let planningPages = ["Goals", "Reports"]
    private var pages: [String] { model.isLocked ? ["Overview", "Settings"] : workspacePages + planningPages + ["Settings"] }
    private var matches: [String] {
        let query = searchCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return pages.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topbar
                if model.selectedPage == "Settings" {
                    SettingsView().id((model.activeEnvironment?.id ?? "") + (model.isLocked ? "-locked" : "-open"))
                } else if model.environments.filter({ !$0.archived }).isEmpty {
                    VStack(spacing: 16) {
                        TallyBookBookIcon(size: 110)
                        Text("Welcome to Tally Book").font(.system(size: 32, weight: .medium, design: .serif)).accessibilityAddTraits(.isHeader)
                        Text("Bring your accounts together, review spending and plan for the month. Each environment keeps a separate encrypted book on this Mac.")
                            .multilineTextAlignment(.center).frame(maxWidth: 390).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                        Button("Create an environment") { model.showingNewEnvironment = true }.buttonStyle(TallyBookButtonStyle(prominent: true)).padding(.top, 6)
                        HStack(spacing: 20) {
                            Button("Explore fictional demo") { model.createEnvironment(name: "The Morgan family · Demo", demo: true) }
                            Button("Restore a backup…") { model.restore() }
                        }.buttonStyle(.link)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.state == nil {
                    EmptyState(icon: "lock", title: "Locked", detail: "Unlock \(model.activeEnvironment?.name ?? "your environment") to see your finances. Your financial records are encrypted on this Mac.", action: "Unlock environment", perform: { if let id = model.activeEnvironment?.id { model.unlockEnvironment(id: id) } })
                } else {
                    VStack(spacing: 0) {
                        pageContent.id(model.activeEnvironment?.id)
                        // One question bar, on every page, scoped to that page.
                        if model.hasActiveAccounts, let focus = AskFocus.page(model.selectedPage) {
                            AskBar(ask: model.ask, focus: focus)
                        }
                    }.id(model.activeEnvironment?.id)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(TallyBookTheme.canvas)
        }
        .frame(minWidth: 960, minHeight: 680)
        .foregroundStyle(TallyBookTheme.ink)
        .tint(TallyBookTheme.forest)
        .overlay(alignment: .bottom) { if let notice = model.notice { Text(notice).font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.canvas).padding(.horizontal, 17).padding(.vertical, 10).background(TallyBookTheme.ink, in: Capsule()).padding(.bottom, 16).onTapGesture { model.notice = nil } } }
        .onChange(of: model.isLocked) { _, locked in if locked { commandPalette = false; searchCommand = "" } }
        .onChange(of: model.activeEnvironment?.id) { _, _ in commandPalette = false; searchCommand = "" }
        .task(id: model.notice) {
            guard let notice = model.notice else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled && model.notice == notice { model.notice = nil }
        }
        .sheet(isPresented: $model.showingNewEnvironment) { EnvironmentEditor() }
        .sheet(isPresented: $model.showingTransaction) { TransactionEditor(transaction: nil) }
        .sheet(isPresented: $commandPalette, onDismiss: { searchCommand = "" }) { commandView }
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
            if model.isLocked {
                sidebarRow("Overview", compact: compact)
            } else {
            ForEach(workspacePages, id: \.self) { sidebarRow($0, compact: compact) }
            Eyebrow(text: "Planning", color: TallyBookTheme.sidebarSecondary).padding(.horizontal, 25).padding(.top, compact ? 18:26).padding(.bottom, compact ? 8:11)
            ForEach(planningPages, id: \.self) { sidebarRow($0, compact: compact) }
            }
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
                Text(model.activeEnvironment == nil ? "Local storage" : model.isLocked ? "Vault locked" : "Stored on this Mac").font(.system(size: 10)).foregroundStyle(TallyBookTheme.sidebarSecondary)
                Spacer()
                Button { model.lockCurrent() } label: { Image(systemName: "lock").font(.system(size: 11)) }.buttonStyle(.plain).help("Lock current environment").accessibilityLabel("Lock current environment").disabled(model.isLocked)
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
                Button { environmentPopover = false; model.openSettings(.environments) } label: { Label("Manage environments", systemImage: "person.2").font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
            }.padding(12).frame(width: 285).background(TallyBookTheme.canvas).foregroundStyle(TallyBookTheme.ink)
        }
    }
    private func sidebarRow(_ page: String, compact: Bool = false) -> some View {
        let selected = model.isLocked && model.selectedPage != "Settings" ? page == "Overview" : model.selectedPage == page
        return Button { model.selectedPage = page } label: {
            HStack(spacing: 12) {
                Image(systemName: icon(page)).font(.system(size: 14, weight: selected ? .semibold : .regular)).frame(width: 18)
                Text(page).font(.system(size: 12, weight: selected ? .semibold : .regular))
                Spacer()
                if page == "Transactions", let count = model.state?.transactions.filter({ $0.categoryID == nil && $0.kind == .expense && $0.splits.isEmpty }).count, count > 0 {
                    Text("\(count)").font(.system(size: 9, weight: .medium)).foregroundStyle(TallyBookTheme.sidebarSecondary).padding(.horizontal, 5).padding(.vertical, 2).background(TallyBookTheme.sidebarSurface, in: RoundedRectangle(cornerRadius: 4))
                }
            }.foregroundStyle(TallyBookTheme.sidebarInk).padding(.horizontal, 12).padding(.vertical, compact ? 9:11)
                .background(selected ? TallyBookTheme.sidebarSelection : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).padding(.horizontal, 14).padding(.vertical, 2)
    }
    private var topbar: some View {
        HStack(spacing: 12) {
            Text(model.isLocked && model.selectedPage != "Settings" ? "Overview" : model.selectedPage).font(.system(size: 12, weight: .semibold))
            Text("/").foregroundStyle(TallyBookTheme.line)
            Text(model.activeEnvironment?.name ?? "Welcome").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 230, alignment: .leading)
            if model.isBusy { ProgressView().controlSize(.small) }
            Spacer()
            Button { commandPalette = true } label: { HStack(spacing: 7) { Image(systemName: "magnifyingglass"); Text("Go to"); Text("⌘ K").foregroundStyle(TallyBookTheme.secondary) }.font(.system(size: 11)) }.buttonStyle(.plain).keyboardShortcut("k", modifiers: .command).padding(.trailing, 8)
            if model.hasActiveAccounts {
            Button { model.showingImport = true } label: { Label("Import", systemImage: "arrow.down.doc") }.buttonStyle(TallyBookButtonStyle()).disabled(model.state == nil).keyboardShortcut("i", modifiers: .command)
            Button { model.showingTransaction = true } label: { Label("Add transaction", systemImage: "plus") }.buttonStyle(TallyBookButtonStyle(prominent: true)).disabled(model.state == nil).keyboardShortcut("n", modifiers: .command)
            }
        }.padding(.horizontal, 32).frame(height: 64).overlay(alignment: .bottom) { Rectangle().fill(TallyBookTheme.line).frame(height: 1) }
    }
    @ViewBuilder private var pageContent: some View {
        if model.state?.accounts.isEmpty == true && ["Overview", "Accounts", "Weekly Review", "Transactions"].contains(model.selectedPage) {
            AccountStartView(page: model.selectedPage)
        } else {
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
    }
    private var commandView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Go to a page", text: $searchCommand)
                    .textFieldStyle(.plain).font(.system(size: 18)).focused($navigationFocused)
                    .onSubmit { if let first = matches.first { navigate(first) } }
                Button("Cancel") { commandPalette = false }.keyboardShortcut(.cancelAction)
            }.padding(8)
            Divider()
            if matches.isEmpty {
                Text("No matching pages").font(.headline).padding(.vertical, 8)
                if !model.isLocked {
                    Button("Search Transactions for “\(searchCommand)”") {
                        model.openTransactions(.init(name: "", query: searchCommand.trimmingCharacters(in: .whitespacesAndNewlines)))
                        commandPalette = false
                    }.buttonStyle(.link).lineLimit(2)
                }
            }
            ForEach(matches, id: \.self) { page in
                Button { navigate(page) } label: {
                    HStack {
                        Image(systemName: icon(page)).frame(width: 24)
                        Text(page)
                        Spacer()
                        if page == matches.first { Image(systemName: "arrow.turn.down.left") }
                    }.padding(9).contentShape(Rectangle())
                        .background(page == matches.first ? TallyBookTheme.mint : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            }
            Divider()
            Text(model.isLocked ? "Unlock an environment to see all pages." : "Use ⌘F in Transactions to search your records.")
                .font(.callout).foregroundStyle(TallyBookTheme.secondary)
        }.padding(20).frame(width: 460).background(TallyBookTheme.canvas)
            .onAppear { navigationFocused = true }
    }

    private func navigate(_ page: String) {
        model.selectedPage = page
        commandPalette = false
    }
    private func icon(_ page: String) -> String {
        switch page { case "Overview": "square.grid.2x2"; case "Weekly Review": "checklist"; case "Transactions": "arrow.left.arrow.right"; case "Budget": "chart.bar.xaxis"; case "Accounts": "wallet.bifold"; case "Portfolio": "chart.pie"; case "Goals": "flag"; case "Reports": "chart.xyaxis.line"; default: "gearshape" }
    }
}

struct AccountStartView: View {
    let page: String
    @State private var adding = false

    private var heading: String {
        switch page {
        case "Weekly Review": return "Start your weekly review"
        case "Transactions": return "Give transactions a home"
        case "Reports": return "See income and spending together"
        default: return "Start with one account"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "building.columns").font(.system(size: 26, weight: .light))
                .frame(width: 56, height: 56).foregroundStyle(TallyBookTheme.forest)
                .background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 16))
            Text(heading).font(.system(size: 30, weight: .medium, design: .serif)).accessibilityAddTraits(.isHeader)
            Text("Choose an account you use often. Enter its balance before the first transaction on your opening date.")
                .font(.body).lineSpacing(4)
            Text("Next, import a statement or add a transaction by hand. You can do both without connecting a bank.")
                .lineSpacing(4).foregroundStyle(TallyBookTheme.secondary)
            Button("Add your first account") { adding = true }.buttonStyle(TallyBookButtonStyle(prominent: true))
        }.padding(34).frame(maxWidth: 490, alignment: .leading)
            .background(TallyBookTheme.surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(TallyBookTheme.line))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: $adding) { AccountEditor(account: nil) }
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
