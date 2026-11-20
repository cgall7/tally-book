import SwiftUI
import FinanceCore

struct BackupStatusView: View {
    @EnvironmentObject private var model: AppModel
    let showCurrentStatus: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 3600)) { context in
            if let store = model.currentStore {
                let status = store.document.localBackupStatus ?? VaultBackupStatus()
                let now = context.date
                let due = status.isDue(at: now)
                let remind = status.shouldRemind(at: now)
                if showCurrentStatus || remind {
                    VStack(alignment: .leading, spacing: 8) {
                        if let last = status.lastSuccessfulBackup {
                            Text(due ? "Backup overdue · Last saved \(last.formatted(date: .abbreviated, time: .omitted))"
                                     : "Last encrypted backup · \(last.formatted(date: .abbreviated, time: .omitted))")
                        } else {
                            Text("No encrypted backup recorded for this environment.")
                        }
                        if due && !remind, let date = status.remindAfter {
                            Text("Reminder resumes \(date.formatted(date: .abbreviated, time: .omitted))")
                                .foregroundStyle(TallyBookTheme.secondary)
                        }
                        HStack {
                            Button("Back up now…") { model.backup() }
                                .buttonStyle(TallyBookButtonStyle(prominent: true))
                            if remind {
                                Button("Remind me in a week") { model.remindAboutBackupLater() }
                                    .buttonStyle(TallyBookButtonStyle())
                            }
                        }
                    }.font(.callout)
                }
            }
        }
    }
}
