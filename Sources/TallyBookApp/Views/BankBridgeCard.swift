import SwiftUI
import FinanceCore
import BankBridge

/// The one opt-in that lets Tally Book talk to a server that is not this Mac.
///
/// The card is deliberately plain about that: what it is, where it goes, what
/// leaves, and how to undo it. Nothing turns on without pressing the button.
struct BankBridgeCard: View {
    @EnvironmentObject var model: AppModel
    @State private var linking = false
    @State private var setupToken = ""

    private var settings: BridgeSettings? { model.bridge }

    var body: some View {
        TallyBookCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeading(title: "SimpleFIN bridge", subtitle: "Optional · read-only bank connections")
                    Spacer()
                    Pill(text: settings?.enabled == true ? "On" : "Off",
                         color: settings?.enabled == true ? TallyBookTheme.forest : TallyBookTheme.secondary,
                         icon: settings?.enabled == true ? "antenna.radiowaves.left.and.right" : "arrow.down.circle.dotted")
                }
                Text("Everything else in Tally Book stays on this Mac. Turning this on is the one exception: Tally Book may send an authenticated read-only request to your SimpleFIN bridge, which is a paid service you subscribe to. It can read balances and transactions. It cannot move money, and the token can be revoked at the bridge.")
                    .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)

                if let settings, settings.enabled {
                    onState(settings)
                } else {
                    HStack(spacing: 12) {
                        Button("Paste a setup token…") { setupToken = ""; linking = true }
                            .buttonStyle(TallyBookButtonStyle(prominent: true))
                            .disabled(model.state == nil)
                        Button("Get a setup token") { NSWorkspace.shared.open(SimpleFINPolicy.claimURL) }
                            .buttonStyle(TallyBookButtonStyle()).disabled(model.state == nil)
                        Spacer()
                    }
                    Text("SimpleFIN costs about $1.50 a month. Their setup page asks you to pick your bank; the token it hands back is the only thing Tally Book needs.")
                        .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("The credential is stored in a protected local file, not in your vault, so a backup or export never carries it. Every request is listed in the egress ledger.")
                    .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $linking) {
            EditorFrame(title: "Link SimpleFIN",
                        subtitle: "Tally Book redeems this token once, then keeps only the access it returns.",
                        saveTitle: "Link bridge",
                        canSave: !setupToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        cancel: { linking = false },
                        save: {
                            let token = setupToken
                            linking = false
                            Task { await model.enableBridge(setupToken: token) }
                        }) {
                VStack(alignment: .leading, spacing: 18) {
                    Field(title: "Setup token") {
                        SecureField("Paste the whole token", text: $setupToken)
                    }
                    Text("The token is shown only on SimpleFIN's page. Tally Book sends it to bridge.simplefin.org and nowhere else.")
                        .font(.system(size: 11)).foregroundStyle(TallyBookTheme.secondary).lineSpacing(3)
                }
            }
        }
    }

    @ViewBuilder private func onState(_ settings: BridgeSettings) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield").foregroundStyle(TallyBookTheme.forest)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Talks only to \(settings.destination)")
                        .font(.system(size: 12, weight: .medium))
                    Text(settings.lastSyncAt.isEmpty
                         ? "Linked \(tallyShortDate(String(settings.linkedAt.prefix(10))))"
                         : "Last sync \(tallyShortDate(String(settings.lastSyncAt.prefix(10)))) · linked \(tallyShortDate(String(settings.linkedAt.prefix(10))))")
                        .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                }
                Spacer()
                if model.bridgeBusy { ProgressView().controlSize(.small) }
                Button("Sync now") { Task { await model.syncBridge() } }
                    .buttonStyle(TallyBookButtonStyle(prominent: true))
                    .disabled(model.bridgeBusy || model.state == nil || settings.linkedAccounts.isEmpty)
            }

            ForEach(settings.accounts) { account in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "building.columns").foregroundStyle(TallyBookTheme.secondary)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(account.name.isEmpty ? account.id : account.name)
                            .font(.system(size: 12, weight: .medium))
                        Text(description(account))
                            .font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
                    }
                    Spacer()
                    Picker("Tally Book account", selection: Binding(
                        get: { account.accountID },
                        set: { model.linkBridgeAccount(account.id, to: $0) }
                    )) {
                        Text("Skip this account").tag("")
                        ForEach(model.state?.accounts.filter { !$0.isArchived } ?? []) { candidate in
                            Text(candidate.name).tag(candidate.id)
                        }
                    }
                    .labelsHidden().frame(width: 200)
                }
            }

            if !settings.lastError.isEmpty {
                Text(settings.lastError).font(.system(size: 11)).foregroundStyle(TallyBookTheme.coral)
            }

            HStack(spacing: 12) {
                Button("Turn off and delete the token") { model.disableBridge() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(TallyBookTheme.coral)
                Spacer()
                Text("Imported transactions and their statements stay.").font(.system(size: 10)).foregroundStyle(TallyBookTheme.secondary)
            }
        }
    }

    private func description(_ account: BridgeAccountLink) -> String {
        var parts: [String] = []
        if !account.organization.isEmpty { parts.append(account.organization) }
        if !account.balance.isEmpty, let value = Decimal(string: account.balance, locale: Locale(identifier: "en_US_POSIX")) {
            parts.append(tallyMoney(value, currency: account.currency, decimals: 2))
        }
        parts.append(account.isLinked ? "imports into your chosen account" : "not imported yet")
        return parts.joined(separator: " · ")
    }
}
