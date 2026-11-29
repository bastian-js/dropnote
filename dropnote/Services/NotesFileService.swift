import Foundation

final class NotesFileService {
    static let shared = NotesFileService()

    private let notesPath: URL
    /// "Recently Deleted" — same format (and the same encryption) as `notes.json`.
    private let trashPath: URL

    private init() {
        self.notesPath = DataFileGuard.folder.appendingPathComponent("notes.json")
        self.trashPath = DataFileGuard.folder.appendingPathComponent("trash.json")
    }

    // MARK: - Public Methods

    /// Locked notes come back sealed (see `Note.sealedContent`); they are only
    /// decrypted after the user unlocks them.
    ///
    /// Returns nil when there is nothing to load. A damaged file is never
    /// silently treated as empty: `DataFileGuard` moves it aside and restores
    /// the newest backup instead.
    func loadNotes() -> [Note]? {
        guard var decoded = decode(notesPath, label: "notes") else { return nil }

        let addedDates = ensureAllNotesHaveModifiedDate(&decoded)
        // Notes locked before encryption existed are still plaintext on disk.
        // Seal them right away instead of waiting for the next edit.
        let hasPlaintextLocked = decoded.contains { $0.isLocked && !$0.isSealed }
        if addedDates || hasPlaintextLocked {
            saveNotes(decoded)
        }
        return decoded
    }

    func loadTrash() -> [Note] {
        decode(trashPath, label: "recently deleted notes") ?? []
    }

    func saveNotes(_ notes: [Note]) {
        save(notes, to: notesPath)
    }

    func saveTrash(_ notes: [Note]) {
        save(notes, to: trashPath)
    }

    // MARK: - Private Methods

    private func decode(_ url: URL, label: String) -> [Note]? {
        switch DataFileGuard.load([Note].self, from: url) {
        case .missing, .unrecoverable:
            return nil
        case .loaded(let notes):
            return notes
        case .recovered(let notes, let backupDate):
            NotificationCoordinator.shared.notifyRecoveredFromBackup(what: label, backupDate: backupDate)
            return notes
        }
    }

    private func save(_ notes: [Note], to url: URL) {
        let onDisk: [Note]
        do {
            onDisk = try notes.map { note in
                note.isLocked || note.isSealed ? try NoteCrypto.shared.sealed(note) : note
            }
        } catch {
            // Never fall back to writing a locked note in plaintext. The previous
            // file stays as it is; the next save retries.
            print("DropNote: not saving \(url.lastPathComponent), encrypting a locked note failed: \(error)")
            return
        }

        guard let data = try? JSONEncoder().encode(onDisk) else { return }
        if write(data, to: url) {
            DataFileGuard.backupIfNeeded(url)
        }
    }

    /// Atomic, so a crash mid-write can't leave a truncated file, and readable by
    /// the owner only.
    @discardableResult
    private func write(_ data: Data, to url: URL) -> Bool {
        let fm = FileManager.default
        let folderURL = url.deletingLastPathComponent()
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        // The folder also covers the temporary file `.atomic` writes first.
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folderURL.path)

        do {
            try data.write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            print("DropNote: writing \(url.lastPathComponent) failed: \(error)")
            return false
        }
    }

    /// Returns whether any note was missing its date.
    private func ensureAllNotesHaveModifiedDate(_ notes: inout [Note]) -> Bool {
        var changed = false
        for i in 0..<notes.count {
            if notes[i].lastModified == nil {
                notes[i].lastModified = Date()
                changed = true
            }
        }
        return changed
    }
}
