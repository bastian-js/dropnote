import AppKit
import UniformTypeIdentifiers

/// Getting text into DropNote from outside it: the quick-capture field, the
/// macOS Services menu and drops on the menu bar icon all end up here.
enum CaptureService {
    static let inboxTitle = "Inbox"

    enum Outcome {
        case added
        /// The Inbox note is locked; its encrypted body can't be appended to.
        case inboxLocked
    }

    /// Appends `text` to the Inbox note, creating it on first use. `source`
    /// (e.g. the app the text came from) is added as a small trailer line.
    /// Waits for the notes to load, so it's safe right after launch.
    static func appendToInbox(_ text: String, source: String? = nil, completion: ((Outcome) -> Void)? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        DispatchQueue.main.async {
            NotesStore.shared.whenLoaded {
                var entry = trimmed
                if let source, !source.isEmpty {
                    entry += "\n— \(source), \(Date().formatted(date: .abbreviated, time: .shortened))"
                }
                let added = NotesStore.shared.append(entry, toNoteID: inboxNoteID())
                completion?(added ? .added : .inboxLocked)
            }
        }
    }

    /// Creates a new note and returns its id via `completion` (main thread).
    static func createNote(text: String, title: String? = nil, completion: ((UUID) -> Void)? = nil) {
        DispatchQueue.main.async {
            NotesStore.shared.whenLoaded {
                let note = NotesStore.shared.addNote(text: text, title: title)
                completion?(note.id)
            }
        }
    }

    /// The Inbox note's id. Reuses the remembered note, then any unlocked note
    /// titled "Inbox", and only then creates one. Call on the main thread after
    /// the store has loaded.
    static func inboxNoteID() -> UUID {
        let store = NotesStore.shared
        if let id = SettingsService.shared.settings.inboxNoteID, store.contains(id) {
            return id
        }
        let id = store.notes.first { $0.title == inboxTitle && !$0.isLocked }?.id
            ?? store.addNote(title: inboxTitle).id
        var settings = SettingsService.shared.settings
        settings.inboxNoteID = id
        SettingsService.shared.updateSetting(settings)
        return id
    }

    /// The app the user is working in, unless it's DropNote itself.
    static var frontmostAppName: String? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return app.localizedName
    }
}

// MARK: - Services menu

/// Backs the two entries DropNote adds to every app's Services menu (declared
/// under `NSServices` in Info.plist). Works in the sandbox and needs no
/// Accessibility permission — the system hands over the selected text.
final class ServicesProvider: NSObject {
    /// "Add to DropNote Inbox"
    @objc func addToInbox(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string) else { return }
        CaptureService.appendToInbox(text, source: CaptureService.frontmostAppName) { outcome in
            switch outcome {
            case .added:       QuickCaptureController.shared.flash("Added to Inbox")
            case .inboxLocked: QuickCaptureController.shared.flash("Your Inbox note is locked", isError: true)
            }
        }
    }

    /// "New DropNote from Selection"
    @objc func newNoteFromSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        CaptureService.createNote(text: text) { id in
            AppDelegate.shared?.showPopover(selecting: id)
        }
    }
}

// MARK: - Drops on the menu bar icon

/// Lets text, links and plain-text files be dropped onto the menu bar icon,
/// each drop becoming a new note. Installed as the delegate of the status
/// item's window, which forwards the dragging-destination calls to it.
final class StatusItemDropHandler: NSObject, NSWindowDelegate, NSDraggingDestination {
    private weak var button: NSStatusBarButton?

    static let acceptedTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]

    init(button: NSStatusBarButton) {
        self.button = button
        super.init()
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard Self.content(from: sender.draggingPasteboard) != nil else { return [] }
        button?.highlight(true)
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.content(from: sender.draggingPasteboard) != nil ? .copy : []
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        button?.highlight(false)
    }

    func draggingEnded(_ sender: NSDraggingInfo) {
        button?.highlight(false)
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        button?.highlight(false)
        guard let content = Self.content(from: sender.draggingPasteboard) else { return false }
        CaptureService.createNote(text: content.text, title: content.title) { id in
            AppDelegate.shared?.showPopover(selecting: id)
        }
        return true
    }

    // MARK: Reading the drop

    private struct DroppedContent {
        var text: String
        var title: String?
    }

    /// Text files are read (the drop grants the sandbox read access); anything
    /// else that isn't text is refused, so the icon doesn't light up for images.
    private static func content(from pasteboard: NSPasteboard) -> DroppedContent? {
        let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL],
           !files.isEmpty {
            let texts = files.compactMap { url -> (name: String, body: String)? in
                guard isTextFile(url),
                      let body = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return (url.deletingPathExtension().lastPathComponent, body)
            }
            guard !texts.isEmpty else { return nil }
            if texts.count == 1 { return DroppedContent(text: texts[0].body, title: texts[0].name) }
            return DroppedContent(text: texts.map { "\($0.name)\n\($0.body)" }.joined(separator: "\n\n"))
        }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return DroppedContent(text: text)
        }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           !urls.isEmpty {
            return DroppedContent(text: urls.map(\.absoluteString).joined(separator: "\n"))
        }

        return nil
    }

    private static func isTextFile(_ url: URL) -> Bool {
        guard let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: url.pathExtension) else { return false }
        // Plain text only (.txt, .md, source code…). RTF/HTML would come in as markup.
        return type.conforms(to: .plainText)
    }
}
