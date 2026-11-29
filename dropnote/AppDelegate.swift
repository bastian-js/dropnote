import Cocoa
import SwiftUI
import ServiceManagement
import ObjectiveC
import Combine

/// Which part of the popover to show when opening it programmatically.
enum PopoverTab {
    case notes
    case todos
}

extension Notification.Name {
    /// Popover → show the todo tab.
    static let popoverShowTodosRequested = Notification.Name("PopoverShowTodosRequested")
    /// Popover ⌘1–⌘9. `object` is the zero-based index; ⌘9 sends `Int.max` (last note).
    static let popoverSelectNoteIndexRequested = Notification.Name("PopoverSelectNoteIndexRequested")
    /// Popover ⌘N.
    static let popoverNewNoteRequested = Notification.Name("PopoverNewNoteRequested")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!

    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var onboardingWindow: NSWindow?

    private var popoverKeyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private weak var todoBadgeView: NSView?
    private(set) var isHoldingPopoverForAuth = false
    private let servicesProvider = ServicesProvider()
    /// Retained here: the status item's window only holds its delegate weakly.
    private var statusItemDropHandler: StatusItemDropHandler?
    /// Bumped by every `beginAuthenticationHold()`, so a late focus retry from an
    /// earlier prompt can't release the hold of a newer one.
    private var authHoldGeneration = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self

        setupStatusBar()
        configureMainMenu()
        setupPopover()
        setupNotifications()
        setupPopoverKeyMonitor()
        setupTodoBadgeObservers()
        applyStartupSetting()
        checkAndShowOnboarding()
        ExpiryManager.shared.start()

        // "Add to DropNote Inbox" / "New DropNote from Selection" in every
        // app's Services menu (declared in Info.plist under NSServices).
        NSApp.servicesProvider = servicesProvider
        NSUpdateDynamicServices()
    }

    @objc func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover(activate: false)
        }
    }

    /// The global "Open DropNote" shortcut. DropNote is usually not the active
    /// app at that moment, so it has to activate to take the keyboard.
    func togglePopoverFromHotKey() {
        if popover.isShown && NSApp.isActive {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    /// Opens the popover, optionally on a specific note or on the todo tab, with
    /// the editor ready for typing (the caret goes back to where it was in that
    /// note).
    func showPopover(selecting noteID: UUID? = nil, tab: PopoverTab = .notes, activate: Bool = true) {
        guard let button = statusItem.button else { return }
        if let noteID { SearchManager.shared.openNote(noteID) }

        if !popover.isShown {
            if activate { NSApp.activate(ignoringOtherApps: true) }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }

        // Make the window key AND make the NSTextView first responder so that
        // keyboard shortcuts (Cmd+V etc.) reach it without requiring a click first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if tab == .todos {
                NotificationCenter.default.post(name: .popoverShowTodosRequested, object: nil)
            }
            guard let window = self.popover.contentViewController?.view.window else { return }
            window.makeKey()
            if tab == .notes, let tv = NSTextView.findInWindow(window) {
                window.makeFirstResponder(tv)
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        HotKeyManager.shared.unregisterAll()
        if let m = popoverKeyMonitor { NSEvent.removeMonitor(m) }
    }

    // MARK: - Private Methods

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(named: "MenubarIcon")
            button.image?.size = NSSize(width: 14, height: 14)
            button.image?.isTemplate = true
            button.action = #selector(togglePopover(_:))
            setupTodoBadge(on: button)
            setupDropTarget(on: button)
        }
    }

    /// Text, links and text files dropped on the icon become new notes.
    private func setupDropTarget(on button: NSStatusBarButton) {
        guard let window = button.window else {
            // The status item's window can appear a run-loop turn later.
            DispatchQueue.main.async { [weak self, weak button] in
                guard let self, let button, button.window != nil else { return }
                self.setupDropTarget(on: button)
            }
            return
        }
        let handler = StatusItemDropHandler(button: button)
        statusItemDropHandler = handler
        window.registerForDraggedTypes(StatusItemDropHandler.acceptedTypes)
        window.delegate = handler
    }

    // MARK: - Menu Bar Todo Badge

    private func setupTodoBadge(on button: NSStatusBarButton) {
        let size: CGFloat = 6
        let dot = NSView(frame: NSRect(
            x: button.bounds.width - size - 1,
            y: button.bounds.height - size - 3,
            width: size, height: size
        ))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = AppTheme.shared.accentNSColor.cgColor
        dot.layer?.cornerRadius = size / 2
        dot.autoresizingMask = [.minXMargin, .minYMargin]
        dot.isHidden = true
        button.addSubview(dot)
        todoBadgeView = dot
    }

    private func setupTodoBadgeObservers() {
        TodoFileService.shared.$todos
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTodoBadge() }
            .store(in: &cancellables)

        SettingsService.shared.$settings
            .map { ($0.showTodoBadge, $0.accentColorHex) }
            .removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTodoBadge() }
            .store(in: &cancellables)

        updateTodoBadge()
    }

    private func updateTodoBadge() {
        let enabled = SettingsService.shared.settings.showTodoBadge
        let hasOpenTodos = TodoFileService.shared.todos.contains { !$0.isCompleted }
        todoBadgeView?.layer?.backgroundColor = AppTheme.shared.accentNSColor.cgColor
        todoBadgeView?.isHidden = !(enabled && hasOpenTodos)
    }

    private func setupPopover() {
        let s = SettingsService.shared.settings
        popover = NSPopover()
        popover.contentSize = NSSize(width: s.popoverWidth, height: s.popoverHeight)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: ContentView())
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()

        // ── App menu ──────────────────────────────────────────────────
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "DropNote"

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        appMenu.addItem(NSMenuItem(title: "About \(appName)", action: #selector(showAbout(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Notes Window", action: #selector(openFullWindow(_:)), keyEquivalent: "1"))
        appMenu.addItem(NSMenuItem(title: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide \(appName)", action: #selector(hideApp(_:)), keyEquivalent: "h"))
        appMenu.addItem(NSMenuItem(title: "Quit \(appName)", action: #selector(quitApp(_:)), keyEquivalent: "q"))
        #if DEBUG
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "⚙︎ Reset Onboarding", action: #selector(devResetOnboarding(_:)), keyEquivalent: ""))
        #endif
        appMenu.items.forEach { $0.target = self }

        // ── Edit menu ─────────────────────────────────────────────────
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenu.addItem(.separator())
        editMenu.addItem(findItem("Find…", .showFindInterface, key: "f"))
        editMenu.addItem(findItem("Find Next", .nextMatch, key: "g"))
        editMenu.addItem(findItem("Find Previous", .previousMatch, key: "g", shift: true))
        editMenu.addItem(findItem("Use Selection for Find", .setSearchString, key: "e"))

        // ── Format menu ───────────────────────────────────────────────
        let formatMenuItem = NSMenuItem()
        let formatMenu = NSMenu(title: "Format")
        formatMenuItem.submenu = formatMenu
        mainMenu.addItem(formatMenuItem)

        let boldItem = NSMenuItem(title: "Bold", action: #selector(DropNoteTextView.toggleBold(_:)), keyEquivalent: "b")
        boldItem.keyEquivalentModifierMask = .command

        let italicItem = NSMenuItem(title: "Italic", action: #selector(DropNoteTextView.toggleItalic(_:)), keyEquivalent: "i")
        italicItem.keyEquivalentModifierMask = .command

        let underlineItem = NSMenuItem(title: "Underline", action: #selector(DropNoteTextView.toggleUnderline(_:)), keyEquivalent: "u")
        underlineItem.keyEquivalentModifierMask = .command

        let strikeItem = NSMenuItem(title: "Strikethrough", action: #selector(DropNoteTextView.toggleStrikethrough(_:)), keyEquivalent: "x")
        strikeItem.keyEquivalentModifierMask = [.command, .shift]

        let clearItem = NSMenuItem(title: "Clear Formatting", action: #selector(DropNoteTextView.clearFormatting(_:)), keyEquivalent: "")

        formatMenu.addItem(boldItem)
        formatMenu.addItem(italicItem)
        formatMenu.addItem(underlineItem)
        formatMenu.addItem(strikeItem)
        formatMenu.addItem(clearItem)
        formatMenu.addItem(.separator())

        let newNoteItem = NSMenuItem(title: "New Note", action: #selector(newNoteFromMenu(_:)), keyEquivalent: "n")
        newNoteItem.keyEquivalentModifierMask = .command
        newNoteItem.target = self
        formatMenu.addItem(newNoteItem)

        let todoItem = NSMenuItem(
            title: "Make Todo from Line",
            action: #selector(DropNoteTextView.makeTodoFromLine(_:)),
            keyEquivalent: "t"
        )
        todoItem.keyEquivalentModifierMask = [.command, .shift]
        formatMenu.addItem(todoItem)

        NSApplication.shared.mainMenu = mainMenu
    }

    /// An Edit-menu item driving the text view's find bar. The action goes to the
    /// first responder; the tag tells it which find action to run.
    private func findItem(_ title: String, _ action: NSTextFinder.Action, key: String, shift: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = shift ? [.command, .shift] : .command
        item.tag = action.rawValue
        return item
    }

    private func setupPopoverKeyMonitor() {
        // Fallback for when makeKey() loses the race or canBecomeKey returns false.
        // IMPORTANT: only intercept when the popover window is the key window (or
        // no window is key). If any other window (e.g. the full notes window) is key
        // we must let events flow normally so that window's text view can handle them.
        popoverKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard let self,
                  self.popover.isShown,
                  flags == .command || flags == [.command, .shift],
                  let ch = event.charactersIgnoringModifiers?.lowercased(),
                  let popoverWindow = self.popover.contentViewController?.view.window else { return event }

            let keyWindow = NSApp.keyWindow
            guard keyWindow == nil || keyWindow == popoverWindow else { return event }

            if flags == [.command, .shift] {
                // ⇧⌘T: the current line becomes a todo.
                guard ch == "t", let tv = NSTextView.findInWindow(popoverWindow) as? DropNoteTextView else { return event }
                tv.makeTodoFromLine(nil)
                return nil
            }

            // Popover navigation — doesn't need an editor on screen.
            switch ch {
            case "1", "2", "3", "4", "5", "6", "7", "8", "9":
                // Like browser tabs: ⌘9 is always the last note.
                let index = ch == "9" ? Int.max : (Int(ch) ?? 1) - 1
                NotificationCenter.default.post(name: .popoverSelectNoteIndexRequested, object: index)
                return nil
            case "w":
                self.popover.performClose(nil)
                return nil
            case "n":
                NotificationCenter.default.post(name: .popoverNewNoteRequested, object: nil)
                return nil
            default:
                break
            }

            guard let tv = NSTextView.findInWindow(popoverWindow) else { return event }

            switch ch {
            case "v": tv.paste(nil)
            case "c": tv.copy(nil)
            case "x": tv.cut(nil)
            case "a": tv.selectAll(nil)
            case "z":
                if event.modifierFlags.contains(.shift) { tv.undoManager?.redo() }
                else { tv.undoManager?.undo() }
            case "f": Self.performFind(.showFindInterface, in: tv)
            case "g": Self.performFind(.nextMatch, in: tv)
            case "e": Self.performFind(.setSearchString, in: tv)
            default: return event
            }
            return nil
        }
    }

    private static func performFind(_ action: NSTextFinder.Action, in textView: NSTextView) {
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        textView.window?.makeFirstResponder(textView)
        textView.performTextFinderAction(sender)
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowOnboarding),
            name: Notification.Name("ShowOnboardingRequested"),
            object: nil
        )

        HotKeyManager.shared.registerAll(from: SettingsService.shared.settings)

        DispatchQueue.global(qos: .userInitiated).async {
            NoteSearchService.shared.indexNotes()
        }
    }

    @objc private func handleShowOnboarding() {
        SettingsWindowController.shared.window?.close()
        showOnboardingWindow()
    }

    // MARK: - Auth hold (keep the popover open across Touch ID / password prompts)

    /// Prevents the transient popover from auto-closing while a system auth prompt
    /// steals activation. Pair every call with `endAuthenticationHold()`.
    func beginAuthenticationHold() {
        authHoldGeneration += 1
        isHoldingPopoverForAuth = true
        popover?.behavior = .applicationDefined
    }

    /// The system prompt can keep key focus for a moment after authentication
    /// returns — always after "Use Password". Grabbing focus right then fails
    /// ("KEYFOCUS: FAULT … coreautha has focus"), activation lands elsewhere, and
    /// releasing the hold at that point closed the popover. So the hold stays on
    /// until the popover is key again, or a short timeout passes.
    func endAuthenticationHold() {
        let generation = authHoldGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.reclaimFocusAfterAuth(generation: generation, attemptsLeft: 10)
        }
    }

    private func reclaimFocusAfterAuth(generation: Int, attemptsLeft: Int) {
        // A new prompt started in the meantime; it owns the hold now.
        guard generation == authHoldGeneration else { return }

        guard popover?.isShown == true,
              let window = popover?.contentViewController?.view.window else {
            releaseAuthenticationHold()
            return
        }

        if NSApp.isActive && window.isKeyWindow {
            // Refocus the editor so the note is usable at once.
            if let tv = NSTextView.findInWindow(window) {
                window.makeFirstResponder(tv)
            }
            releaseAuthenticationHold()
            return
        }

        // Give up after ~1.5 s; the popover then stays open until the next click outside.
        guard attemptsLeft > 0 else {
            releaseAuthenticationHold()
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKey()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.reclaimFocusAfterAuth(generation: generation, attemptsLeft: attemptsLeft - 1)
        }
    }

    private func releaseAuthenticationHold() {
        isHoldingPopoverForAuth = false
        popover?.behavior = .transient
    }

    @objc private func handleAppDidResignActive() {
        // Don't close the popover while we're mid-authentication.
        if isHoldingPopoverForAuth { return }
        popover.performClose(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            SettingsService.shared.reapplyActivationPolicy()
        }
    }

    @objc private func showAbout(_ sender: Any?) {
        AboutWindowController.shared.show()
    }

    @objc private func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.show()
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    @objc private func openFullWindow(_ sender: Any?) {
        FullWindowController.shared.show()
    }

    @objc private func newNoteFromMenu(_ sender: Any?) {
        // If full window is visible, tell it to create a new note
        NotificationCenter.default.post(name: Notification.Name("NewNoteRequested"), object: nil)
    }

    #if DEBUG
    @objc private func devResetOnboarding(_ sender: Any?) {
        var s = SettingsService.shared.settings
        s.hasCompletedOnboarding = false
        SettingsService.shared.updateSetting(s)
        showOnboardingWindow()
    }
    #endif

    @objc private func hideApp(_ sender: Any?) {
        NSApplication.shared.hide(sender)
    }

    @objc private func quitApp(_ sender: Any?) {
        NSApplication.shared.terminate(sender)
    }

    private func applyStartupSetting() {
        setLaunchAtLogin(enabled: SettingsService.shared.settings.startOnBoot)
    }

    private func checkAndShowOnboarding() {
        if !SettingsService.shared.settings.hasCompletedOnboarding {
            showOnboardingWindow()
        }
    }

    private func showOnboardingWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "DropNote Onboarding"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces]
        window.isMovableByWindowBackground = true
        window.hasShadow = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = NSColor.clear
        if #available(macOS 12.0, *) { window.toolbarStyle = .unified }
        window.center()

        let hostingController = NSHostingController(rootView: OnboardingView())
        hostingController.view.wantsLayer = true
        window.contentViewController = hostingController

        let delegate = OnboardingWindowDelegate()
        window.delegate = delegate
        objc_setAssociatedObject(window, "onboardingDelegate", delegate, .OBJC_ASSOCIATION_RETAIN)

        self.onboardingWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func setLaunchAtLogin(enabled: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else        { try SMAppService.mainApp.unregister() }
        } catch {}
    }
}

// MARK: - Onboarding Window Delegate

class OnboardingWindowDelegate: NSObject, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {}
}
