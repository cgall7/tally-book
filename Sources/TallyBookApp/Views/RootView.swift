import SwiftUI
import FinanceCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var commandPalette = false
    @FocusState private var navigationFocused: Bool
    @State private var searchCommand = ""
    @State private var environmentPopover = false
    @State private var moreOpen = false
    @State private var showAsk = false
    @State private var importAfterCommand = false
    private let tools = ["Overview", "Accounts", "Budget", "Goals", "Portfolio", "Reports"]
    private var pages: [String] {
        model.isLocked ? ["Home", "Settings"] : ["Home", "Transactions"] + tools + ["Weekly Review", "Settings"]
    }
    private var home: Bool { model.selectedPage == "Home" || (model.isLocked && model.selectedPage != "Settings") }
    private var matches: [String] {
        let query = searchCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        var results = pages.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        let keyword = query.lowercased()
        if !model.isLocked, ["bills", "recurring", "subscriptions"].contains(keyword) { results.append("Weekly Review") }
        if model.hasActiveAccounts, keyword.count >= 2,
           "import statement".hasPrefix(keyword) || ["statement", "csv", "ofx", "qfx"].contains(keyword) {
            results.insert("Import statement", at: 0)
        }
        return results
    }

    var body: some View {
        VStack(spacing: 0) {
            topbar
            Group {
                if model.selectedPage == "Settings" {
                    SettingsView().id((model.activeEnvironment?.id ?? "") + (model.isLocked ? "-locked" : "-open"))
                } else if model.environments.filter({ !$0.archived }).isEmpty {
                    VStack(spacing: 16) {
                        TallyBookBookIcon(size: 110)
                        Text("Welcome to Tally Book").font(.system(size: 32, weight: .medium, design: .serif)).accessibilityAddTraits(.isHeader)
                        Text("See where your money goes. Start with one account and import a statement, or add purchases as you go. Your book stays encrypted on this Mac.")
                            .multilineTextAlignment(.center).frame(maxWidth: 390).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                        Button("Create a book") { model.showingNewEnvironment = true }.buttonStyle(TallyBookButtonStyle(prominent: true)).padding(.top, 6)
                        HStack(spacing: 20) {
                            Button("Explore fictional demo") { model.createEnvironment(name: "The Morgan family · Demo", demo: true) }
                            Button("Restore a backup…") { model.restore() }
                        }.buttonStyle(.link)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.state == nil {
                    EmptyState(icon: "lock", title: "Your book is locked", detail: "Unlock \(model.activeEnvironment?.name ?? "your environment") to see your finances. Your financial records are encrypted on this Mac.", action: "Unlock", perform: { if let id = model.activeEnvironment?.id { model.unlockEnvironment(id: id) } })
                } else {
                    VStack(spacing: 0) {
                        pageContent.id(model.activeEnvironment?.id)
                        if model.hasActiveAccounts, showAsk || (!home && model.selectedPage != "Transactions"), let focus = AskFocus.page(model.selectedPage) {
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
        .onChange(of: model.selectedPage) { showAsk = false }
        .onChange(of: model.isLocked) { _, locked in if locked { closePanels() } }
        .onChange(of: model.activeEnvironment?.id) { _, _ in closePanels() }
        .task(id: model.notice) {
            guard let notice = model.notice else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled && model.notice == notice { model.notice = nil }
        }
        .sheet(isPresented: $model.showingNewEnvironment) { EnvironmentEditor() }
        .sheet(isPresented: $model.showingTransaction) { TransactionEditor(transaction: nil) }
        .sheet(isPresented: $commandPalette, onDismiss: {
            searchCommand = ""
            if importAfterCommand && model.hasActiveAccounts { model.showingImport = true }
            importAfterCommand = false
        }) { commandView }
        .alert("Something needs your attention", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
    private func closePanels() {
        searchCommand = ""
        importAfterCommand = false
        commandPalette = false
        moreOpen = false
        environmentPopover = false
        showAsk = false
    }

    private var topbar: some View {
        HStack(spacing: 14) {
            Button { model.selectedPage = "Home" } label: {
                HStack(spacing: 7) {
                    TallyBookBookIcon(size: 38).accessibilityHidden(true)
                    Text("Tally Book").font(.system(size: 22, weight: .medium, design: .serif)).tracking(-0.6)
                }
            }.buttonStyle(.plain).accessibilityLabel("Tally Book Home")
            Spacer(minLength: 5)
            if !model.isLocked {
                HStack(spacing: 4) {
                    Button { model.selectedPage = "Home" } label: { tab("Home", selected: home) }
                        .keyboardShortcut("1", modifiers: .command)
                    Button { model.selectedPage = "Transactions" } label: {
                        tab("Transactions", selected: model.selectedPage == "Transactions")
                    }.keyboardShortcut("2", modifiers: .command)
                    Button { moreOpen.toggle() } label: {
                        tab("More", selected: moreOpen || (!home && model.selectedPage != "Transactions"))
                    }
                    .keyboardShortcut("3", modifiers: .command)
                    .popover(isPresented: $moreOpen, arrowEdge: .bottom) { more }
                }.buttonStyle(.plain).fixedSize()
            } else {
                Button(model.selectedPage == "Settings" ? "Back to Home" : "Settings") {
                    model.selectedPage = model.selectedPage == "Settings" ? "Home" : "Settings"
                }.buttonStyle(.plain)
            }
            Spacer(minLength: 6)
            HStack(spacing: 5) {
                if model.isBusy { ProgressView().controlSize(.small).colorScheme(.dark) }
                if !model.isLocked {
                    Button { commandPalette = true } label: { utility("magnifyingglass", "Go to a page or search transactions") }
                        .keyboardShortcut("k", modifiers: .command).help("Go to a page or search transactions (⌘K)")
                    if model.hasActiveAccounts {
                        if model.selectedPage == "Transactions" {
                            Button { showAsk.toggle() } label: {
                                utility(showAsk ? "bubble.left.fill" : "bubble.left", showAsk ? "Close Ask" : "Ask Tally Book")
                            }.keyboardShortcut("j", modifiers: .command).help("Ask Tally Book (⌘J)")
                        }
                        if !home {
                            Button { model.showingImport = true } label: { utility("arrow.down.doc", "Import a statement") }
                                .help("Import a statement (⌘I)")
                        }
                        Button { model.showingTransaction = true } label: { utility("plus", "Add transaction") }
                            .keyboardShortcut("n", modifiers: .command).help("Add transaction (⌘N)")
                    }
                    Button { model.lockCurrent() } label: { utility("lock", "Lock book") }.help("Lock this book (⇧⌘L)")
                    Divider().frame(height: 19).overlay(TallyBookTheme.sidebarLine).padding(.horizontal, 7)
                }
                if model.activeEnvironment != nil { environmentMenu }
            }.buttonStyle(.plain)
        }
        .foregroundStyle(TallyBookTheme.sidebarInk)
        .padding(.horizontal, 28).frame(height: 64)
        .background(TallyBookTheme.sidebar.ignoresSafeArea(edges: .top))
    }

    private func tab(_ title: String, selected: Bool) -> some View {
        HStack(spacing: 7) {
            Text(title)
            if title == "More" { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
        }
        .font(.system(size: 14, weight: selected ? .semibold : .medium))
        .padding(.horizontal, 17).frame(height: 36)
        .contentShape(Rectangle())
        .background(selected ? TallyBookTheme.sidebarSelection : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func utility(_ icon: String, _ label: String) -> some View {
        Image(systemName: icon).font(.system(size: 14, weight: .medium))
            .frame(width: 30, height: 34).contentShape(Rectangle()).accessibilityLabel(label)
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(tools, id: \.self) { page in
                tool(page == "Overview" ? "Financial overview" : page, icon: icon(page)) {
                    model.selectedPage = page
                }
            }
            Divider().padding(.vertical, 4)
            if model.hasActiveAccounts {
                tool("Import statement…", icon: "arrow.down.doc") { model.showingImport = true }
                tool("Add transaction…", icon: "plus") { model.showingTransaction = true }
            }
            tool("Categorization rules", icon: "tag") { model.openSettings(.rules) }
            tool("Settings", icon: "gearshape") { model.selectedPage = "Settings" }
        }
        .padding(10).frame(width: 236)
        .background(TallyBookTheme.surface).foregroundStyle(TallyBookTheme.ink)
    }

    private func tool(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            moreOpen = false
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(TallyBookTheme.forest).frame(width: 20)
                Text(title)
                Spacer()
            }.padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var environmentMenu: some View {
        Button { environmentPopover.toggle() } label: {
            HStack(spacing: 7) {
                Text(model.activeEnvironment?.name ?? "Select a book")
                    .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 160, alignment: .trailing)
                if model.activeEnvironment?.isDemo == true {
                    Text("Demo").font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 3).background(TallyBookTheme.sidebarLine, in: Capsule())
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }.frame(height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel("Switch book. Current book: " + (model.activeEnvironment?.name ?? "None"))
        .popover(isPresented: $environmentPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "Your books").padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
                ForEach(model.environments.filter { !$0.archived }) { environment in
                    Button {
                        environmentPopover = false
                        model.selectEnvironment(id: environment.id)
                    } label: {
                        HStack(spacing: 10) {
                            Text(String(environment.name.prefix(1))).font(.system(size: 13, weight: .semibold)).frame(width: 31, height: 31).background(TallyBookTheme.mint, in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(environment.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                                Text(environment.isDemo ? "Fictional demo" : "Private local book").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                            }
                            Spacer()
                            if environment.id == model.activeEnvironment?.id { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(TallyBookTheme.forest) }
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            .background(environment.id == model.activeEnvironment?.id ? TallyBookTheme.raised : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                }
                Divider().padding(.vertical, 5)
                Button { environmentPopover = false; model.showingNewEnvironment = true } label: { Label("Create a book", systemImage: "plus").font(.system(size: 12, weight: .medium)).padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                Button { environmentPopover = false; model.openSettings(.environments) } label: { Label("Manage environments", systemImage: "person.2").font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
            }.padding(12).frame(width: 285).background(TallyBookTheme.canvas).foregroundStyle(TallyBookTheme.ink)
        }
    }
    @ViewBuilder private var pageContent: some View {
        if model.state?.accounts.isEmpty == true && ["Home", "Overview", "Accounts", "Weekly Review", "Transactions"].contains(model.selectedPage) {
            AccountStartView(page: model.selectedPage)
        } else {
        switch model.selectedPage {
        case "Home": SpendingHomeView(showAsk: $showAsk)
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
        if page == "Import statement" { importAfterCommand = true }
        else { model.selectedPage = page }
        commandPalette = false
    }
    private func icon(_ page: String) -> String {
        switch page { case "Import statement": "arrow.down.doc"; case "Home": "house"; case "Overview": "square.grid.2x2"; case "Weekly Review": "checklist"; case "Transactions": "arrow.left.arrow.right"; case "Budget": "chart.bar.xaxis"; case "Accounts": "wallet.bifold"; case "Portfolio": "chart.pie"; case "Goals": "flag"; case "Reports": "chart.xyaxis.line"; default: "gearshape" }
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
        EditorFrame(title: "New book", subtitle: "Choose how to start your private book.", saveTitle: "Create book", canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty, cancel: { dismiss() }, save: {
            model.createEnvironment(name: name.trimmingCharacters(in: .whitespaces), demo: demo)
            if model.error == nil { dismiss() }
        }) {
            VStack(alignment: .leading, spacing: 24) {
                Field(title: "Book name") { TextField("Personal or Household", text: $name) }
                Field(title: "Starting data") {
                    Picker("Starting data", selection: $demo) {
                        Text("Empty book").tag(false)
                        Text("Fictional demo").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Label("Your accounts, transactions, and goals stay separate from your other books.", systemImage: "lock.shield").font(.system(size: 12)).foregroundStyle(TallyBookTheme.secondary)
            }
        }
    }
}
