import SwiftUI
import AppKit
import Combine

/// The single source of truth for notes.
///
/// Every surface that shows or edits a note — the popover, the full window, a
/// floating note, the expiry manager, the search index — reads and writes *this*
/// object, so they all stay in sync without reloading from disk.
///
/// **Everything is addressed by `Note.id`, never by array index.** A view that
/// holds an index goes stale the moment a note is added, deleted, pinned or
/// reordered; with SwiftUI that stale index ends up inside a `Binding` and traps
/// with "Index out of range" on the next read. ID lookups simply return `nil`
/// instead, so a stale reference is a no-op rather than a crash.
///
/// All mutations must happen on the main thread (disk I/O is moved off it
/// internally).
final class NotesStore: ObservableObject {
    static let shared = NotesStore()

    @Published private(set) var notes: [Note] = []
    /// False until the first disk load finished — drives the loading placeholder.
    @Published private(set) var isLoaded = false

    /// "Recently Deleted", newest first. Notes stay here for `trashRetention`.
    @Published private(set) var trash: [Note] = []
    static let trashRetention: TimeInterval = 7 * 24 * 60 * 60

    /// The most recent delete, for the "Note deleted · Undo" toast.
    struct Deletion: Equatable {
        let noteID: UUID
        let title: String
        /// Where the note was, so Undo puts it back in the same spot.
        let index: Int
        let token = UUID()
    }
    @Published private(set) var lastDeletion: Deletion?

    private let service = NotesFileService.shared
    private var saveWork: DispatchWorkItem?
    private var isLoading = false
    /// A save that was requested before the first load finished. Writing then would
    /// truncate `notes.json` to whatever little was in memory.
    private var needsSaveAfterLoad = false
    /// Work waiting for the first load (a Services request or a drop that
    /// arrived while the app was still starting up).
    private var loadWaiters: [() -> Void] = []

    private init() {}

    // MARK: - Loading

    /// Loads notes from disk once. Safe to call from every view's `onAppear`.
    func loadIfNeeded() {
        guard !isLoaded, !isLoading else { return }
        isLoading = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = self?.service.loadNotes() ?? []
            let loadedTrash = self?.service.loadTrash() ?? []
            let (repaired, didRepair) = Self.repairMissingPlainText(loaded)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                // Keep anything created while the load was in flight instead of
                // letting the disk copy overwrite it.
                let created = Set(self.notes.map(\.id))
                self.notes = repaired.filter { !created.contains($0.id) } + self.notes
                self.trash = loadedTrash
                self.isLoaded = true
                NoteSearchService.shared.indexNotes(with: self.notes)
                if self.needsSaveAfterLoad || didRepair {
                    self.needsSaveAfterLoad = false
                    self.saveNow()
                }
                self.purgeExpiredTrash()
                self.runLoadWaiters()
            }
        }
    }

    /// Runs `block` on the main thread once the notes are loaded — right away if
    /// they already are.
    func whenLoaded(_ block: @escaping () -> Void) {
        if isLoaded {
            block()
        } else {
            loadWaiters.append(block)
            loadIfNeeded()
        }
    }

    private func runLoadWaiters() {
        let waiters = loadWaiters
        loadWaiters.removeAll()
        waiters.forEach { $0() }
    }

    /// Fills in `text` for notes that only carry rich text.
    ///
    /// A note like that reads as empty everywhere plain text is used — the word
    /// counter, search, the sidebar preview, TXT/PDF export — even though the
    /// editor shows content. Repairing once on load keeps the two representations
    /// in step for good. Runs off the main thread; decoding RTF isn't free.
    private static func repairMissingPlainText(_ notes: [Note]) -> (notes: [Note], didRepair: Bool) {
        var result = notes
        var didRepair = false

        for i in result.indices {
            guard result[i].text.isEmpty,
                  let rtf = result[i].attributedTextRTF,
                  let plain = WordCount.plainText(fromRTF: rtf),
                  !plain.isEmpty else { continue }
            result[i].text = plain
            didRepair = true
        }

        return (result, didRepair)
    }

    /// Re-reads `notes.json`. Only needed when something outside this process
    /// could have changed the file; in-app edits never need it.
    func reloadFromDisk() {
        guard let loaded = service.loadNotes() else { return }
        notes = loaded
        isLoaded = true
        NoteSearchService.shared.indexNotes(with: loaded)
        runLoadWaiters()
    }

    // MARK: - Lookup

    func index(of id: UUID) -> Int? {
        notes.firstIndex { $0.id == id }
    }

    func note(_ id: UUID?) -> Note? {
        guard let id else { return nil }
        return notes.first { $0.id == id }
    }

    func contains(_ id: UUID?) -> Bool {
        note(id) != nil
    }

    /// The id that should be selected when `preferred` is gone (or was never set).
    func resolveSelection(preferred: UUID?) -> UUID? {
        if let preferred, contains(preferred) { return preferred }
        return notes.first?.id
    }

    // MARK: - Mutation

    /// Mutates one note in place. Does nothing if the note no longer exists.
    func update(id: UUID, save: Bool = true, _ mutate: (inout Note) -> Void) {
        guard let i = index(of: id) else { return }
        mutate(&notes[i])
        if save { scheduleSave() }
    }

    /// Writes edited editor content back to a note. Called on every keystroke, so
    /// it bails out when nothing actually changed.
    func updateContent(id: UUID, text: String, rtf: Data?) {
        guard let i = index(of: id) else { return }
        guard notes[i].text != text || notes[i].attributedTextRTF != rtf else { return }
        notes[i].text = text
        notes[i].attributedTextRTF = rtf
        notes[i].updateModifiedDate()
        notes[i].captureVersionIfNeeded()
        scheduleSave()
    }

    func setTitle(_ title: String, id: UUID) {
        update(id: id) { note in
            guard note.title != title else { return }
            note.title = title
            note.updateModifiedDate()
        }
    }

    func setExpiry(_ date: Date?, id: UUID) {
        update(id: id) { $0.expiryDate = date }
    }

    /// Removing the lock only works on a decrypted note — call `unseal(id:)` first.
    func setLocked(_ locked: Bool, id: UUID) {
        update(id: id) { note in
            guard locked || !note.isSealed else { return }
            note.isLocked = locked
        }
    }

    /// Decrypts a locked note's body into memory. Only call this after the user
    /// authenticated. Returns false if it can't be decrypted (e.g. the key is gone
    /// from the Keychain); the ciphertext is then kept untouched.
    func unseal(id: UUID) -> Bool {
        guard let i = index(of: id) else { return false }
        guard notes[i].isSealed else { return true }
        guard let opened = try? NoteCrypto.shared.opened(notes[i]) else { return false }
        notes[i] = opened
        return true
    }

    /// Appends a new note and returns it. The caller selects it by `id`.
    @discardableResult
    func addNote(text: String = "", title: String? = nil) -> Note {
        let resolvedTitle = title ?? defaultTitle()
        var note = Note(title: resolvedTitle, text: text)
        note.updateModifiedDate()
        notes.append(note)
        saveNow()
        return note
    }

    /// Moves the note to "Recently Deleted" and offers an Undo toast. Nothing is
    /// destroyed here — see `deletePermanently(trashedID:)`.
    func delete(id: UUID) {
        guard let i = index(of: id) else { return }
        let note = notes[i]
        moveToTrash(ids: [id])
        lastDeletion = Deletion(noteID: id, title: note.title, index: i)
    }

    /// Moves notes to "Recently Deleted" without a toast (expiry sweep). A pending
    /// self-destruct is cleared, or restoring the note would expire it again.
    func moveToTrash(ids: Set<UUID>) {
        let now = Date()
        var moved: [Note] = []
        notes.removeAll { note in
            guard ids.contains(note.id) else { return false }
            var trashed = note
            trashed.deletedAt = now
            trashed.expiryDate = nil
            moved.append(trashed)
            return true
        }
        guard !moved.isEmpty else { return }
        trash.insert(contentsOf: moved, at: 0)
        saveNow()
        saveTrash()
    }

    /// Wipes every note, including "Recently Deleted" (Settings → Danger Zone).
    func deleteAll() {
        notes.removeAll()
        trash.removeAll()
        lastDeletion = nil
        saveNow()
        saveTrash()
    }

    // MARK: - Recently Deleted

    /// Puts a deleted note back. `index` restores its old slot (Undo); without
    /// one it goes right after the pinned notes. Returns false if it's gone.
    @discardableResult
    func restore(id: UUID, at index: Int? = nil) -> Bool {
        guard let t = trash.firstIndex(where: { $0.id == id }) else { return false }
        var note = trash.remove(at: t)
        note.deletedAt = nil

        let pinnedCount = notes.prefix { $0.isPinned }.count
        let target = index ?? (note.isPinned ? 0 : pinnedCount)
        notes.insert(note, at: min(max(target, 0), notes.count))

        if lastDeletion?.noteID == id { lastDeletion = nil }
        saveNow()
        saveTrash()
        return true
    }

    /// Undo for the toast.
    func undoLastDeletion() {
        guard let deletion = lastDeletion else { return }
        restore(id: deletion.noteID, at: deletion.index)
        lastDeletion = nil
    }

    func dismissLastDeletion(token: UUID) {
        if lastDeletion?.token == token { lastDeletion = nil }
    }

    func deletePermanently(trashedID id: UUID) {
        trash.removeAll { $0.id == id }
        if lastDeletion?.noteID == id { lastDeletion = nil }
        saveTrash()
    }

    func emptyTrash() {
        guard !trash.isEmpty else { return }
        trash.removeAll()
        lastDeletion = nil
        saveTrash()
    }

    /// Drops notes that have been in "Recently Deleted" longer than the retention.
    func purgeExpiredTrash() {
        guard isLoaded else { return }
        let cutoff = Date().addingTimeInterval(-Self.trashRetention)
        let before = trash.count
        trash.removeAll { ($0.deletedAt ?? .distantPast) < cutoff }
        if trash.count != before { saveTrash() }
    }

    func trashedNote(_ id: UUID) -> Note? {
        trash.first { $0.id == id }
    }

    // MARK: - Appending

    /// Appends `addition` on a new line at the end of a note, keeping its rich
    /// text intact. Refuses locked notes — their body isn't ours to rewrite
    /// without the user unlocking it. Returns whether the text was added.
    @discardableResult
    func append(_ addition: String, toNoteID id: UUID) -> Bool {
        guard let i = index(of: id), !notes[i].isLocked, !notes[i].isSealed else { return false }
        let trimmed = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        var note = notes[i]
        let rich: NSMutableAttributedString? = note.attributedTextRTF.flatMap {
            try? NSMutableAttributedString(
                data: $0,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            )
        }

        let current = rich?.string ?? note.text
        let isEmpty = current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let separator = (isEmpty || current.hasSuffix("\n")) ? "" : "\n"
        let chunk = separator + trimmed

        if let rich, !isEmpty {
            rich.append(NSAttributedString(string: chunk, attributes: RichTextEditor.defaultAttributes))
            note.attributedTextRTF = try? rich.data(
                from: NSRange(location: 0, length: rich.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            note.text = rich.string
        } else if isEmpty {
            // Nothing worth keeping yet: start the note with the capture.
            let fresh = NSAttributedString(string: trimmed, attributes: RichTextEditor.defaultAttributes)
            note.attributedTextRTF = try? fresh.data(
                from: NSRange(location: 0, length: fresh.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            note.text = trimmed
        } else {
            note.text = current + chunk
        }

        note.updateModifiedDate()
        note.captureVersionIfNeeded()
        notes[i] = note
        scheduleSave()
        return true
    }

    /// Replaces the whole list (expiry sweep, restore-from-disk, …).
    func replaceAll(with newNotes: [Note]) {
        notes = newNotes
        isLoaded = true
        saveNow()
    }

    func togglePin(id: UUID) {
        guard let i = index(of: id) else { return }
        let wasPinned = notes[i].isPinned
        notes[i].isPinned.toggle()
        if !wasPinned {
            let note = notes.remove(at: i)
            notes.insert(note, at: 0)
        }
        saveNow()
    }

    /// Reorders by identity: moves `id` into the slot currently held by `targetID`.
    func move(id: UUID, toPositionOf targetID: UUID) {
        guard id != targetID,
              let from = index(of: id),
              let to = index(of: targetID) else { return }
        let note = notes.remove(at: from)
        notes.insert(note, at: min(to, notes.count))
        scheduleSave()
    }

    // MARK: - Bindings

    /// A crash-proof binding to a single note. If the note is deleted while a view
    /// still holds this binding, reads return a blank placeholder and writes are
    /// dropped — instead of trapping on an out-of-range array index.
    func binding(for id: UUID) -> Binding<Note> {
        Binding(
            get: { [weak self] in self?.note(id) ?? Note.placeholder },
            set: { [weak self] newValue in
                guard let self, let i = self.index(of: id) else { return }
                self.notes[i] = newValue
            }
        )
    }

    func titleBinding(for id: UUID) -> Binding<String> {
        Binding(
            get: { [weak self] in self?.note(id)?.title ?? "" },
            set: { [weak self] in self?.setTitle($0, id: id) }
        )
    }

    // MARK: - Persistence

    /// Debounced write. Coalesces bursts of keystrokes into a single disk write.
    func scheduleSave(debounce: TimeInterval = 0.5) {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
    }

    /// Writes immediately and cancels any pending debounced write, so a delete can
    /// never be undone by a stale in-flight snapshot.
    func saveNow() {
        saveWork?.cancel()
        saveWork = nil

        // Never write before the stored notes have been read back in.
        guard isLoaded else {
            needsSaveAfterLoad = true
            return
        }

        let snapshot = notes
        DispatchQueue.global(qos: .utility).async { [service] in
            service.saveNotes(snapshot)
        }
        NoteSearchService.shared.indexNotes(with: snapshot)
    }

    private func saveTrash() {
        guard isLoaded else { return }
        let snapshot = trash
        DispatchQueue.global(qos: .utility).async { [service] in
            service.saveTrash(snapshot)
        }
    }

    // MARK: - Helpers

    private func defaultTitle() -> String {
        let existing = Set(notes.map(\.title))
        var n = 1
        while existing.contains("Note \(n)") { n += 1 }
        return "Note \(n)"
    }
}

extension Note {
    /// Stand-in returned by `NotesStore.binding(for:)` when the note is gone.
    /// Never persisted — it only keeps a dangling view readable for one frame.
    static let placeholder = Note(title: "", text: "")
}
