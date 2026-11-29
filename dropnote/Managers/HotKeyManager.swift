import Carbon
import AppKit

/// The global shortcuts DropNote registers. The raw value is the Carbon hotkey id.
enum HotKeySlot: UInt32, CaseIterable {
    case search = 1
    case fullWindow = 2
    case popover = 3
    case capture = 4

    var settingsKeyPath: WritableKeyPath<AppSettings, HotKeySettings> {
        switch self {
        case .search:     return \.searchHotKey
        case .fullWindow: return \.fullWindowHotKey
        case .popover:    return \.popoverHotKey
        case .capture:    return \.captureHotKey
        }
    }

    var defaultValue: HotKeySettings {
        switch self {
        case .search:     return .default
        case .fullWindow: return .defaultFullWindow
        case .popover:    return .defaultPopover
        case .capture:    return .defaultCapture
        }
    }
}

final class HotKeyManager {
    static let shared = HotKeyManager()

    private var refs: [HotKeySlot: EventHotKeyRef] = [:]
    // Single shared event handler for all hotkeys
    private var eventHandler: EventHandlerRef?

    private init() {}

    // MARK: - Registration

    /// Registers every shortcut from the current settings.
    func registerAll(from settings: AppSettings) {
        for slot in HotKeySlot.allCases {
            let hotKey = settings[keyPath: slot.settingsKeyPath]
            register(slot, keyCode: hotKey.keyCode, modifiers: hotKey.modifiers)
        }
    }

    /// (Re)binds one slot. Returns false when the combination is taken — by
    /// another app, or by another DropNote shortcut. The slot is left unbound
    /// then, as before.
    @discardableResult
    func register(_ slot: HotKeySlot, keyCode: UInt32, modifiers: UInt32) -> Bool {
        unregister(slot)
        installEventHandlerIfNeeded()

        let hotKeyID = EventHotKeyID(signature: OSType(0x44524F50), id: slot.rawValue) // 'DROP'
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &newRef)
        guard status == noErr, let newRef else { return false }
        refs[slot] = newRef
        return true
    }

    func unregister(_ slot: HotKeySlot) {
        if let ref = refs.removeValue(forKey: slot) { UnregisterEventHotKey(ref) }
    }

    func unregisterAll() {
        for slot in HotKeySlot.allCases { unregister(slot) }
    }

    // MARK: - Private Helpers

    private func installEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        var handler: EventHandlerRef?
        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, theEvent, _) -> OSStatus in
                var hkID = EventHotKeyID()
                GetEventParameter(
                    theEvent,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                HotKeyManager.shared.handleHotKeyPress(id: hkID.id)
                return noErr
            },
            1, &eventType, nil, &handler
        )
        eventHandler = handler
    }

    func handleHotKeyPress(id: UInt32) {
        DispatchQueue.main.async {
            switch HotKeySlot(rawValue: id) {
            case .search:     SearchWindowController.shared.toggle()
            case .fullWindow: FullWindowController.shared.show()
            case .popover:    AppDelegate.shared?.togglePopoverFromHotKey()
            case .capture:    QuickCaptureController.shared.toggle()
            case nil:         break
            }
        }
    }
}
