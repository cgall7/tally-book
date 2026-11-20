import Foundation

public struct VaultBackupStatus: Codable, Equatable, Sendable {
    public internal(set) var lastSuccessfulBackup: Date?
    public internal(set) var remindAfter: Date?

    public init() {}

    public func isDue(at date: Date) -> Bool {
        guard let lastSuccessfulBackup else { return true }
        return date.timeIntervalSince(lastSuccessfulBackup) >= 30 * 86_400
    }

    public func shouldRemind(at date: Date) -> Bool {
        isDue(at: date) && (remindAfter.map { date >= $0 } ?? true)
    }
}

extension VaultStore {
    public func writePortableBackup(to destination: URL, password: String) throws {
        guard destination.resolvingSymlinksInPath().standardizedFileURL != url.resolvingSymlinksInPath().standardizedFileURL else {
            throw VaultError.message("Choose a separate destination for the backup.")
        }
        let data = try PortableBackup.encrypt(document, password: password)
        try data.write(to: destination, options: .atomic)
        do {
            try replaceMetadata {
                var status = VaultBackupStatus()
                status.lastSuccessfulBackup = Date()
                $0.localBackupStatus = status
            }
        } catch {
            throw VaultError.message("The encrypted backup was saved, but Tally Book could not record its date in this environment.")
        }
    }

    public func deferBackupReminder(at date: Date = Date()) throws {
        try replaceMetadata {
            var status = $0.localBackupStatus ?? VaultBackupStatus()
            status.remindAfter = date.addingTimeInterval(7 * 86_400)
            $0.localBackupStatus = status
        }
    }
}
