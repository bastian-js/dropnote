import AppKit
import SwiftUI

/// A Spotlight-style field for dropping a thought into the Inbox note without
/// leaving the app you're in.
///
/// The panel is *non-activating*: it takes keyboard input but DropNote never
/// becomes the active app, so when it closes, focus is simply still where it
/// was — no window shuffling, no popover.
final class QuickCaptureController: NSObject, NSWindowDelegate {
    static let shared = QuickCaptureController()

    private var panel: CapturePanel?
    private let model = QuickCaptureModel()
    private var closeWork: DispatchWorkItem?

    private override init() {
        super.init()
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible && model.state == .editing { close() } else { show() }
    }

    func show() {
        closeWork?.cancel()
        let panel = self.panel ?? makePanel()
        self.panel = panel

        model.text = ""
        model.state = .editing
        applyTheme(to: panel)
        position(panel)
        panel.makeKeyAndOrderFront(nil)
        model.focusRequest = UUID()
    }

    func close() {
        closeWork?.cancel()
        panel?.orderOut(nil)
        model.text = ""
        model.state = .editing
    }

    /// A short confirmation that doesn't take focus — used by the Services menu,
    /// where the user is in the middle of something in another app.
    func flash(_ message: String, isError: Bool = false) {
        closeWork?.cancel()
        let panel = self.panel ?? makePanel()
        self.panel = panel

        model.state = isError ? .error(message) : .flash(message)
        applyTheme(to: panel)
        position(panel)
        panel.orderFrontRegardless()
        scheduleClose(after: isError ? 2.2 : 1.2)
    }

    // MARK: - Submitting

    private func submit() {
        let text = model.text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            close()
            return
        }

        CaptureService.appendToInbox(text) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .added:
                self.model.state = .flash("Added to Inbox")
                self.scheduleClose(after: 0.6)
            case .inboxLocked:
                // Keep the text so nothing is lost; the user can copy it out.
                self.model.state = .error("Your Inbox note is locked")
            }
        }
    }

    private func scheduleClose(after delay: TimeInterval) {
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.close() }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - NSWindowDelegate

    /// Clicking anywhere else dismisses it, like Spotlight.
    func windowDidResignKey(_ notification: Notification) {
        if case .flash = model.state { return }
        close()
    }

    // MARK: - Setup

    private func makePanel() -> CapturePanel {
        let panel = CapturePanel()
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }

        let root = QuickCaptureView(
            model: model,
            onSubmit: { [weak self] in self?.submit() },
            onCancel: { [weak self] in self?.close() }
        )
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: CapturePanel.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        return panel
    }

    /// Centered horizontally, in the upper third of the screen the mouse is on.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { panel.center(); return }
        let size = CapturePanel.size
        panel.setFrameOrigin(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.maxY - visible.height * 0.28 - size.height / 2
        ))
    }

    private func applyTheme(to panel: NSPanel) {
        switch SettingsService.shared.settings.themeMode {
        case "light": panel.appearance = NSAppearance(named: .aqua)
        case "dark":  panel.appearance = NSAppearance(named: .darkAqua)
        default:      panel.appearance = nil
        }
    }
}

// MARK: - Model

final class QuickCaptureModel: ObservableObject {
    enum State: Equatable {
        case editing
        case flash(String)
        case error(String)
    }

    @Published var text = ""
    @Published var state: State = .editing
    /// Changed every time the panel opens, to put the caret in the field.
    @Published var focusRequest = UUID()
}

// MARK: - Panel

final class CapturePanel: NSPanel {
    static let size = NSSize(width: 540, height: 60)

    var onCancel: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    /// DropNote isn't the active app while this is up, so the main menu's edit
    /// shortcuts may not reach the field. Route them to it directly.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command || flags == [.command, .shift],
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }

        let action: Selector?
        switch key {
        case "v": action = #selector(NSText.paste(_:))
        case "c": action = #selector(NSText.copy(_:))
        case "x": action = #selector(NSText.cut(_:))
        case "a": action = #selector(NSText.selectAll(_:))
        case "z": action = flags.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
        case "w": onCancel?(); return true
        default:  action = nil
        }

        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - View

private struct QuickCaptureView: View {
    @ObservedObject var model: QuickCaptureModel
    let onSubmit: () -> Void
    let onCancel: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(isError ? .orange : .accentColor)
                .frame(width: 22)

            switch model.state {
            case .flash(let message):
                Text(message)
                    .font(.system(size: 17, weight: .medium))
                Spacer()

            case .editing, .error:
                TextField("Capture to Inbox…", text: $model.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .focused($isFocused)
                    .onSubmit(onSubmit)
                    .onChange(of: model.text) { _, _ in
                        if isError { model.state = .editing }
                    }

                if case .error(let message) = model.state {
                    Text(message)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                        .fixedSize()
                } else {
                    Text("↩ add   esc close")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary.opacity(0.7))
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(width: CapturePanel.size.width, height: CapturePanel.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .appAccent()
        .onAppear { isFocused = true }
        .onChange(of: model.focusRequest) { _, _ in
            DispatchQueue.main.async { isFocused = true }
        }
        .onExitCommand(perform: onCancel)
    }

    private var isError: Bool {
        if case .error = model.state { return true }
        return false
    }

    private var iconName: String {
        switch model.state {
        case .editing: return "tray.and.arrow.down"
        case .flash:   return "checkmark.circle.fill"
        case .error:   return "lock.fill"
        }
    }
}
