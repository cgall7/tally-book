import SwiftUI
import AppKit
import FinanceCore

/// Which account each statement comes from, and whether it has arrived.
///
/// Hearth does not talk to institutions. A connection is a bookmark plus a due
/// date, so the app can tell you what is missing instead of silently having a gap.
struct StatementsCard: View {
    @EnvironmentObject var model: AppModel
    @State private var adding = false
    @State private var editing: AccountConnection?

    var body: some View {
        HearthCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeading(title: "Statements", subtitle: "Where each account's statement comes from")
                    Spacer()
                    Button("Add connection") { adding = true }
                        .buttonStyle(HearthButtonStyle())
                        .disabled(model.state == nil || (model.state?.accounts.contains { !$0.isArchived } ?? false) == false)
                }
                if let state = model.state {
                    if state.connections.isEmpty {
                        Text(state.accounts.isEmpty
                             ? "Add an account first, then point Hearth at the page you download its statement from."
                             : "No connections yet. Add one for each account you download a statement for, and Hearth will tell you when one is due.")
                            .font(.system(size: 12)).foregroundStyle(HearthTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(state.connections) { connection in
                            row(connection, state: state)
                        }
                    }
                }
                Text("Hearth never contacts a bank. A connection remembers the page your statement lives on, so the app can say which statement is missing and open that page in your browser when you ask. The status comes from imports already in this environment.")
                    .font(.system(size: 11)).foregroundStyle(HearthTheme.secondary)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $adding) { ConnectionEditor(connection: nil) }
        .sheet(item: $editing) { ConnectionEditor(connection: $0) }
    }

    private func row(_ connection: AccountConnection, state: FinanceState) -> some View {
        let status = Connections.status(connection, state: state, today: hearthToday())
        let account = state.accounts.first { $0.id == connection.accountID }
        return HStack(spacing: 13) {
            Image(systemName: "building.columns")
                .font(.system(size: 16, weight: .light)).foregroundStyle(HearthTheme.forest)
                .frame(width: 38, height: 38).background(HearthTheme.raised, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 4) {
                Text(connection.name).font(.system(size: 13, weight: .medium))
                Text(detail(connection, status: status, account: account))
                    .font(.system(size: 10)).foregroundStyle(HearthTheme.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Pill(text: status.label, color: pillColor(status.state), icon: pillIcon(status.state))
            if let url = statementURL(connection) {
                Button("Open page") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(HearthTheme.forest)
                    .help("Opens \(url.absoluteString) in your browser")
            }
            Menu {
                Button("Edit connection") { editing = connection }
                Button("Open statements page") { if let url = statementURL(connection) { NSWorkspace.shared.open(url) } }
                    .disabled(statementURL(connection) == nil)
                Divider()
                Button("Remove connection") { remove(connection) }
            } label: { Image(systemName: "ellipsis").frame(width: 22, height: 26) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26)
        }
        .padding(13)
        .background(HearthTheme.raised.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private func detail(_ connection: AccountConnection, status: ConnectionStatus, account: Account?) -> String {
        var parts: [String] = []
        if let account { parts.append(account.name) }
        if let received = status.lastReceived {
            parts.append("last statement \(received)")
        } else {
            parts.append("day \(connection.expectedDay) of the month")
        }
        if let next = status.nextExpected { parts.append("next \(next)") }
        if !connection.note.isEmpty { parts.append(connection.note) }
        return parts.joined(separator: " · ")
    }

    private func pillColor(_ state: ConnectionStatus.State) -> Color {
        switch state {
        case .current: return HearthTheme.forest
        case .overdue: return HearthTheme.coral
        case .noStatement: return HearthTheme.secondary
        }
    }

    private func pillIcon(_ state: ConnectionStatus.State) -> String {
        switch state {
        case .current: return "checkmark.circle"
        case .overdue: return "clock"
        case .noStatement: return "tray"
        }
    }

    /// Only web links are opened, and only after the person presses a button.
    private func statementURL(_ connection: AccountConnection) -> URL? {
        guard let url = URL(string: connection.statementsURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else { return nil }
        return url
    }

    private func remove(_ connection: AccountConnection) {
        model.mutate(label: "Removed statement connection") { state in
            state.connections.removeAll { $0.id == connection.id }
        }
    }
}

/// Add or edit one connection. Nothing here reaches the network.
struct ConnectionEditor: View {
    let connection: AccountConnection?
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var accountID = ""
    @State private var statementsURL = ""
    @State private var expectedDay = 1
    @State private var note = ""
    @State private var environmentID = ""

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !accountID.isEmpty
    }

    var body: some View {
        EditorFrame(
            title: connection == nil ? "New connection" : "Edit connection",
            subtitle: model.activeEnvironment?.name ?? "",
            saveTitle: connection == nil ? "Add connection" : "Save connection",
            canSave: canSave,
            cancel: { dismiss() },
            save: save
        ) {
            VStack(alignment: .leading, spacing: 20) {
                Field(title: "Name") { TextField("Chase statements", text: $name) }
                Field(title: "Account these statements belong to") {
                    Picker("Account", selection: $accountID) {
                        Text("Choose an account").tag("")
                        ForEach(model.state?.accounts.filter { !$0.isArchived } ?? []) { account in
                            Text(account.name).tag(account.id)
                        }
                    }.labelsHidden()
                }
                Field(title: "Statements page · optional") {
                    TextField("https://secure.chase.com/…", text: $statementsURL)
                }
                Field(title: "Day of the month the statement usually arrives") {
                    Picker("Day", selection: $expectedDay) {
                        ForEach(Array(Connections.expectedDayRange), id: \.self) { day in Text("\(day)").tag(day) }
                    }.labelsHidden().frame(width: 90)
                }
                Field(title: "Note · optional") { TextField("Joint account, statement email", text: $note) }
                Text("Hearth stores the address but never opens it. Pressing Open page in the list hands the link to your browser, where you are already signed in.")
                    .font(.system(size: 11)).foregroundStyle(HearthTheme.secondary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            environmentID = model.activeEnvironment?.id ?? ""
            if let connection {
                name = connection.name
                accountID = connection.accountID
                statementsURL = connection.statementsURL
                expectedDay = connection.expectedDay
                note = connection.note
            }
        }
    }

    private func save() {
        guard environmentID == model.activeEnvironment?.id else {
            model.error = "Reopen this connection in its original environment."
            return
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = statementsURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        model.mutate(label: connection == nil ? "Added statement connection" : "Edited statement connection") { state in
            if let original = connection {
                guard let current = state.connections.first(where: { $0.id == original.id }),
                      current.revision == original.revision else {
                    throw FinanceError.invalid("This connection changed while you were editing. Reopen it to review the latest version.")
                }
            }
            var next = connection ?? AccountConnection(name: trimmedName, accountID: accountID)
            next.name = trimmedName
            next.accountID = accountID
            next.statementsURL = trimmedURL
            next.expectedDay = min(max(expectedDay, Connections.expectedDayRange.lowerBound), Connections.expectedDayRange.upperBound)
            next.note = trimmedNote
            if connection != nil { next.revision += 1 }
            if let index = state.connections.firstIndex(where: { $0.id == next.id }) {
                state.connections[index] = next
            } else {
                state.connections.append(next)
            }
        }
        if model.error == nil { dismiss() }
    }
}
