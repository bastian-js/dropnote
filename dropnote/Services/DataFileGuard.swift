import Foundation

/// Keeps DropNote's JSON files (`notes.json`, `todos.json`, `trash.json`) from
/// ever being lost to a bad read.
///
/// Two jobs:
///
/// * **Daily backups.** After a successful write, the file is copied to
///   `Backups/<name>-<yyyy-MM-dd>.json` once per day; the newest `keepDays`
///   copies are kept. The copy is of the file as it is on disk, so locked notes
///   stay encrypted inside the backup too.
/// * **Corruption recovery.** If a file exists but can't be decoded, it used to
///   be treated like "no data" — and the next save then overwrote it with an
///   empty list. Now the unreadable file is moved aside as
///   `<name>.corrupt-<timestamp>.json` (never deleted), and the newest backup
///   that still decodes is restored in its place.
enum DataFileGuard {
    static let keepDays = 7

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DropNote", isDirectory: true)
    }

    static var backupsFolder: URL {
        folder.appendingPathComponent("Backups", isDirectory: true)
    }

    // MARK: - Loading

    enum LoadResult<T> {
        /// The file doesn't exist yet (first launch, or never written).
        case missing
        case loaded(T)
        /// The file was unreadable; this is the content of the backup from `date`.
        case recovered(T, backupDate: Date)
        /// The file was unreadable and no usable backup exists. The broken file
        /// has been moved aside, so writing fresh data is safe.
        case unrecoverable
    }

    /// Reads and decodes `url`, falling back to the newest readable backup when
    /// the file itself is damaged.
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> LoadResult<T> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .missing }

        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(T.self, from: data) {
            return .loaded(decoded)
        }

        quarantine(url)

        for backup in backups(for: url) {
            guard let data = try? Data(contentsOf: backup.url),
                  let decoded = try? JSONDecoder().decode(T.self, from: data) else { continue }
            // Put the good copy back, so the next launch reads it directly.
            try? data.write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            print("DropNote: \(url.lastPathComponent) was unreadable, restored backup from \(backup.date)")
            return .recovered(decoded, backupDate: backup.date)
        }

        print("DropNote: \(url.lastPathComponent) was unreadable and no backup could be read")
        return .unrecoverable
    }

    // MARK: - Backups

    /// Copies `url` into the backups folder unless today's copy already exists,
    /// then prunes old copies. Cheap enough to call after every write.
    static func backupIfNeeded(_ url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }

        let target = backupsFolder.appendingPathComponent(
            "\(baseName(of: url))-\(dayFormatter.string(from: Date())).json"
        )
        guard !fm.fileExists(atPath: target.path) else { return }

        do {
            try fm.createDirectory(at: backupsFolder, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backupsFolder.path)
            try fm.copyItem(at: url, to: target)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            print("DropNote: backing up \(url.lastPathComponent) failed: \(error)")
            return
        }

        for old in backups(for: url).dropFirst(keepDays) {
            try? fm.removeItem(at: old.url)
        }
    }

    // MARK: - Private

    /// Backups of `url`, newest first.
    private static func backups(for url: URL) -> [(url: URL, date: Date)] {
        let prefix = baseName(of: url) + "-"
        let files = (try? FileManager.default.contentsOfDirectory(
            at: backupsFolder,
            includingPropertiesForKeys: nil
        )) ?? []

        return files.compactMap { file -> (URL, Date)? in
            let name = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "json", name.hasPrefix(prefix),
                  let date = dayFormatter.date(from: String(name.dropFirst(prefix.count))) else { return nil }
            return (file, date)
        }
        .sorted { $0.1 > $1.1 }
    }

    /// Moves an unreadable file out of the way instead of letting it be overwritten.
    private static func quarantine(_ url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let target = url.deletingLastPathComponent()
            .appendingPathComponent("\(baseName(of: url)).corrupt-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: url, to: target)
        } catch {
            print("DropNote: could not move aside unreadable \(url.lastPathComponent): \(error)")
        }
    }

    private static func baseName(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
