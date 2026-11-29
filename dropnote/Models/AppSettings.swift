import Foundation
import Carbon

struct HotKeySettings: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var keyLabel: String

    static let `default` = HotKeySettings(
        keyCode: 3,
        modifiers: UInt32(cmdKey | optionKey),
        keyLabel: "F"
    )

    static let defaultFullWindow = HotKeySettings(
        keyCode: 45, // N key
        modifiers: UInt32(cmdKey | optionKey),
        keyLabel: "N"
    )

    /// ⌃⌥D — opens the menu bar popover. Control+Option is rarely taken by
    /// other apps, unlike most Command combinations.
    static let defaultPopover = HotKeySettings(
        keyCode: 2, // D key
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "D"
    )

    /// ⌃⌥C — the quick-capture field.
    static let defaultCapture = HotKeySettings(
        keyCode: 8, // C key
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "C"
    )
}

struct AppSettings: Codable {
    var showInDock: Bool = true
    var startOnBoot: Bool = false
    var showWordCounter: Bool = true
    var searchHotKey: HotKeySettings = .default
    var fullWindowHotKey: HotKeySettings = .defaultFullWindow
    var hasCompletedOnboarding: Bool = false
    var themeMode: String = "system"
    var showSearchRecentNotes: Bool = true
    var showTodoTab: Bool = true
    var showTranscriptionTab: Bool = true
    var sidebarExpanded: Bool = true
    var userTags: [String] = ["Work", "Personal", "Urgent"]
    var popoverWidth: Double = 320
    var popoverHeight: Double = 480
    var popoverSizeLocked: Bool = false
    var showEditorToolbar: Bool = true
    /// Hex string (e.g. "#0A84FF") for the user's custom accent color. Empty = system default.
    var accentColorHex: String = ""
    /// Show a red badge on the menu bar icon when todos are open.
    var showTodoBadge: Bool = true
    /// Preferred speech-to-text language (locale identifier, e.g. "de-DE").
    var transcriptionLocale: String = "de-DE"
    /// Show the "Todos" text label on the popover tab (vs. icon only).
    var showTodoTabTitle: Bool = true
    /// Show the "Transcribe" text label on the popover tab (vs. icon only).
    var showTranscriptionTabTitle: Bool = false
    /// When an unlocked note re-locks: "onSwitch" (default), "timer",
    /// "onPopoverClose", or "onAppRestart".
    var noteRelockMode: String = "onSwitch"
    /// Minutes before re-locking when `noteRelockMode == "timer"`.
    var noteRelockMinutes: Int = 5
    /// Global shortcut that toggles the menu bar popover.
    var popoverHotKey: HotKeySettings = .defaultPopover
    /// Global shortcut for the quick-capture field.
    var captureHotKey: HotKeySettings = .defaultCapture
    /// The note quick capture and the "Add to DropNote" service append to.
    /// Created on first use; nil until then (or after it was deleted).
    var inboxNoteID: UUID? = nil
    /// Notify on the due day of an open todo.
    var todoRemindersEnabled: Bool = true
    /// Hour of the day (0–23) the due-day reminder fires.
    var todoReminderHour: Int = 9

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showInDock             = try c.decodeIfPresent(Bool.self,           forKey: .showInDock)             ?? true
        startOnBoot            = try c.decodeIfPresent(Bool.self,           forKey: .startOnBoot)            ?? false
        showWordCounter        = try c.decodeIfPresent(Bool.self,           forKey: .showWordCounter)        ?? true
        searchHotKey           = try c.decodeIfPresent(HotKeySettings.self, forKey: .searchHotKey)           ?? .default
        fullWindowHotKey       = try c.decodeIfPresent(HotKeySettings.self, forKey: .fullWindowHotKey)       ?? .defaultFullWindow
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self,           forKey: .hasCompletedOnboarding) ?? false
        themeMode              = try c.decodeIfPresent(String.self,         forKey: .themeMode)              ?? "system"
        showSearchRecentNotes  = try c.decodeIfPresent(Bool.self,           forKey: .showSearchRecentNotes)  ?? true
        showTodoTab            = try c.decodeIfPresent(Bool.self,           forKey: .showTodoTab)            ?? true
        showTranscriptionTab   = try c.decodeIfPresent(Bool.self,           forKey: .showTranscriptionTab)   ?? true
        sidebarExpanded        = try c.decodeIfPresent(Bool.self,           forKey: .sidebarExpanded)        ?? true
        userTags               = try c.decodeIfPresent([String].self,       forKey: .userTags)               ?? ["Work", "Personal", "Urgent"]
        popoverWidth           = try c.decodeIfPresent(Double.self,         forKey: .popoverWidth)           ?? 320
        popoverHeight          = try c.decodeIfPresent(Double.self,         forKey: .popoverHeight)          ?? 480
        popoverSizeLocked      = try c.decodeIfPresent(Bool.self,           forKey: .popoverSizeLocked)      ?? false
        showEditorToolbar      = try c.decodeIfPresent(Bool.self,           forKey: .showEditorToolbar)      ?? true
        accentColorHex         = try c.decodeIfPresent(String.self,         forKey: .accentColorHex)         ?? ""
        showTodoBadge          = try c.decodeIfPresent(Bool.self,           forKey: .showTodoBadge)          ?? true
        transcriptionLocale    = try c.decodeIfPresent(String.self,         forKey: .transcriptionLocale)    ?? "de-DE"
        showTodoTabTitle       = try c.decodeIfPresent(Bool.self,           forKey: .showTodoTabTitle)       ?? true
        showTranscriptionTabTitle = try c.decodeIfPresent(Bool.self,        forKey: .showTranscriptionTabTitle) ?? false
        noteRelockMode         = try c.decodeIfPresent(String.self,         forKey: .noteRelockMode)         ?? "onSwitch"
        noteRelockMinutes      = try c.decodeIfPresent(Int.self,            forKey: .noteRelockMinutes)      ?? 5
        popoverHotKey          = try c.decodeIfPresent(HotKeySettings.self, forKey: .popoverHotKey)          ?? .defaultPopover
        captureHotKey          = try c.decodeIfPresent(HotKeySettings.self, forKey: .captureHotKey)          ?? .defaultCapture
        inboxNoteID            = try c.decodeIfPresent(UUID.self,           forKey: .inboxNoteID)
        todoRemindersEnabled   = try c.decodeIfPresent(Bool.self,           forKey: .todoRemindersEnabled)   ?? true
        todoReminderHour       = try c.decodeIfPresent(Int.self,            forKey: .todoReminderHour)       ?? 9
    }

    init(
        showInDock: Bool = true,
        startOnBoot: Bool = false,
        showWordCounter: Bool = true,
        searchHotKey: HotKeySettings = .default,
        fullWindowHotKey: HotKeySettings = .defaultFullWindow,
        hasCompletedOnboarding: Bool = false,
        themeMode: String = "system",
        showSearchRecentNotes: Bool = true,
        showTodoTab: Bool = true,
        showTranscriptionTab: Bool = true,
        sidebarExpanded: Bool = true,
        userTags: [String] = ["Work", "Personal", "Urgent"],
        popoverWidth: Double = 320,
        popoverHeight: Double = 480,
        popoverSizeLocked: Bool = false,
        showEditorToolbar: Bool = true,
        accentColorHex: String = "",
        showTodoBadge: Bool = true,
        transcriptionLocale: String = "de-DE",
        showTodoTabTitle: Bool = true,
        showTranscriptionTabTitle: Bool = false,
        noteRelockMode: String = "onSwitch",
        noteRelockMinutes: Int = 5,
        popoverHotKey: HotKeySettings = .defaultPopover,
        captureHotKey: HotKeySettings = .defaultCapture,
        inboxNoteID: UUID? = nil,
        todoRemindersEnabled: Bool = true,
        todoReminderHour: Int = 9
    ) {
        self.showInDock = showInDock
        self.startOnBoot = startOnBoot
        self.showWordCounter = showWordCounter
        self.searchHotKey = searchHotKey
        self.fullWindowHotKey = fullWindowHotKey
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.themeMode = themeMode
        self.showSearchRecentNotes = showSearchRecentNotes
        self.showTodoTab = showTodoTab
        self.showTranscriptionTab = showTranscriptionTab
        self.sidebarExpanded = sidebarExpanded
        self.userTags = userTags
        self.popoverWidth = popoverWidth
        self.popoverHeight = popoverHeight
        self.popoverSizeLocked = popoverSizeLocked
        self.showEditorToolbar = showEditorToolbar
        self.accentColorHex = accentColorHex
        self.showTodoBadge = showTodoBadge
        self.transcriptionLocale = transcriptionLocale
        self.showTodoTabTitle = showTodoTabTitle
        self.showTranscriptionTabTitle = showTranscriptionTabTitle
        self.noteRelockMode = noteRelockMode
        self.noteRelockMinutes = noteRelockMinutes
        self.popoverHotKey = popoverHotKey
        self.captureHotKey = captureHotKey
        self.inboxNoteID = inboxNoteID
        self.todoRemindersEnabled = todoRemindersEnabled
        self.todoReminderHour = todoReminderHour
    }
}
