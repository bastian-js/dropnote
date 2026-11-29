import AppKit

/// Formatting commands and the right-click menu of the note editor.
///
/// Every formatting change goes through `shouldChangeText` / `didChangeText`, so
/// it is undoable with ⌘Z and reaches the note store through the normal
/// `textDidChange` path — no separate save call needed. With nothing selected,
/// the commands switch the typing style instead, so the next words come out bold.
extension DropNoteTextView {

    // MARK: - Commands

    @objc func toggleBold(_ sender: Any?) {
        toggleFontTrait(.bold, actionName: "Bold")
    }

    @objc func toggleItalic(_ sender: Any?) {
        toggleFontTrait(.italic, actionName: "Italic")
    }

    @objc func toggleUnderline(_ sender: Any?) {
        toggleLineStyle(.underlineStyle, actionName: "Underline")
    }

    @objc func toggleStrikethrough(_ sender: Any?) {
        toggleLineStyle(.strikethroughStyle, actionName: "Strikethrough")
    }

    /// Back to the editor's plain style. Links are left alone.
    @objc func clearFormatting(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0 else {
            typingAttributes = RichTextEditor.defaultAttributes
            return
        }
        applyToSelection(actionName: "Clear Formatting") { storage in
            storage.removeAttribute(.underlineStyle, range: range)
            storage.removeAttribute(.strikethroughStyle, range: range)
            storage.removeAttribute(.backgroundColor, range: range)
            storage.addAttributes(RichTextEditor.defaultAttributes, range: range)
        }
    }

    // MARK: - Context menu

    /// A short menu instead of NSTextView's long system one: formatting as one row
    /// of icons, the clipboard, and the todo command.
    func makeContextMenu(for event: NSEvent) -> NSMenu {
        let menu = NSMenu()
        let hasSelection = selectedRange().length > 0

        if let url = link(at: event) {
            menu.addItem(menuItem("Open Link", #selector(openContextMenuLink(_:)), representing: url))
            menu.addItem(menuItem("Copy Link", #selector(copyContextMenuLink(_:)), representing: url))
            menu.addItem(.separator())
        }

        if hasSelection {
            menu.addItem(formattingPalette())
            if selectionHasAnyFormatting() {
                menu.addItem(menuItem("Clear Formatting", #selector(clearFormatting(_:))))
            }
            menu.addItem(.separator())
            menu.addItem(menuItem("Cut", #selector(cut(_:)), key: "x"))
            menu.addItem(menuItem("Copy", #selector(copy(_:)), key: "c"))
        }
        menu.addItem(menuItem("Paste", #selector(paste(_:)), key: "v"))
        if !hasSelection {
            menu.addItem(menuItem("Select All", #selector(selectAll(_:)), key: "a"))
        }

        let todoCount = todoTitlesForSelection().count
        if todoCount > 0 {
            menu.addItem(.separator())
            menu.addItem(menuItem(
                todoCount > 1 ? "Make \(todoCount) Todos from Lines" : "Make Todo from Line",
                #selector(makeTodoFromLine(_:)),
                key: "t",
                modifiers: [.command, .shift]
            ))
        }

        return menu
    }

    /// Bold / Italic / Underline / Strikethrough as one horizontal row of icons
    /// (a palette menu, like Finder's tag colors). Active formats show as selected.
    private func formattingPalette() -> NSMenuItem {
        let formats: [(symbol: String, title: String, shortcut: String, action: Selector, isOn: Bool)] = [
            ("bold", "Bold", "⌘B", #selector(toggleBold(_:)), selectionHasTrait(.bold)),
            ("italic", "Italic", "⌘I", #selector(toggleItalic(_:)), selectionHasTrait(.italic)),
            ("underline", "Underline", "⌘U", #selector(toggleUnderline(_:)), selectionHasLineStyle(.underlineStyle)),
            ("strikethrough", "Strikethrough", "⇧⌘X", #selector(toggleStrikethrough(_:)), selectionHasLineStyle(.strikethroughStyle)),
        ]

        let palette = NSMenu(title: "Format")
        palette.presentationStyle = .palette
        for format in formats {
            let item = NSMenuItem(title: format.title, action: format.action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: format.symbol, accessibilityDescription: format.title)
            item.toolTip = "\(format.title) (\(format.shortcut))"
            item.state = format.isOn ? .on : .off
            palette.addItem(item)
        }

        let container = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        container.submenu = palette
        return container
    }

    private func menuItem(
        _ title: String,
        _ action: Selector,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = .command,
        representing object: Any? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        item.representedObject = object
        return item
    }

    @objc private func openContextMenuLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func copyContextMenuLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        pasteboard.setString(url.absoluteString, forType: .string)
    }

    /// The link under the pointer, if the right-click landed on one.
    private func link(at event: NSEvent) -> URL? {
        guard let layoutManager, let textContainer,
              let storage = textStorage, storage.length > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: inContainer, in: textContainer)
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        // `glyphIndex(for:)` returns the *nearest* glyph; only count a real hit.
        guard glyphRect.contains(inContainer) else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }

        switch storage.attribute(.link, at: index, effectiveRange: nil) {
        case let url as URL: return url
        case let string as String: return URL(string: string)
        default: return nil
        }
    }

    // MARK: - Applying formats

    /// Partly formatted selections get the format everywhere; only a selection
    /// that is *fully* formatted has it removed (like Pages and Notes).
    private func toggleFontTrait(_ trait: NSFontDescriptor.SymbolicTraits, actionName: String) {
        let range = selectedRange()
        guard range.length > 0 else {
            let font = (typingAttributes[.font] as? NSFont) ?? RichTextEditor.defaultFont
            typingAttributes[.font] = font.with(trait, added: !font.fontDescriptor.symbolicTraits.contains(trait))
            return
        }
        let add = !selectionHasTrait(trait)
        applyToSelection(actionName: actionName) { storage in
            storage.enumerateAttribute(.font, in: range) { value, run, _ in
                let font = (value as? NSFont) ?? RichTextEditor.defaultFont
                storage.addAttribute(.font, value: font.with(trait, added: add), range: run)
            }
        }
    }

    private func toggleLineStyle(_ key: NSAttributedString.Key, actionName: String) {
        let range = selectedRange()
        guard range.length > 0 else {
            let isOn = ((typingAttributes[key] as? NSNumber)?.intValue ?? 0) != 0
            typingAttributes[key] = isOn ? nil : NSUnderlineStyle.single.rawValue
            return
        }
        let add = !selectionHasLineStyle(key)
        applyToSelection(actionName: actionName) { storage in
            if add {
                storage.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: range)
            } else {
                storage.removeAttribute(key, range: range)
            }
        }
    }

    /// Runs an attribute-only change on the selection as one undoable edit.
    private func applyToSelection(actionName: String, _ change: (NSTextStorage) -> Void) {
        let range = selectedRange()
        guard let storage = textStorage, range.length > 0, NSMaxRange(range) <= storage.length,
              shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        change(storage)
        storage.endEditing()
        didChangeText()
        undoManager?.setActionName(actionName)
        setSelectedRange(range)
    }

    // MARK: - Inspecting the selection

    private var validSelection: NSRange? {
        let range = selectedRange()
        guard let storage = textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return nil }
        return range
    }

    /// True when every character of the selection has the trait.
    private func selectionHasTrait(_ trait: NSFontDescriptor.SymbolicTraits) -> Bool {
        guard let range = validSelection, let storage = textStorage else { return false }
        var all = true
        storage.enumerateAttribute(.font, in: range) { value, _, stop in
            let font = (value as? NSFont) ?? RichTextEditor.defaultFont
            if !font.fontDescriptor.symbolicTraits.contains(trait) {
                all = false
                stop.pointee = true
            }
        }
        return all
    }

    /// True when every character of the selection is underlined / struck through.
    private func selectionHasLineStyle(_ key: NSAttributedString.Key) -> Bool {
        guard let range = validSelection, let storage = textStorage else { return false }
        var all = true
        storage.enumerateAttribute(key, in: range) { value, _, stop in
            if ((value as? NSNumber)?.intValue ?? 0) == 0 {
                all = false
                stop.pointee = true
            }
        }
        return all
    }

    /// Whether "Clear Formatting" would change anything.
    private func selectionHasAnyFormatting() -> Bool {
        guard let range = validSelection, let storage = textStorage else { return false }
        var found = false
        storage.enumerateAttributes(in: range) { attrs, _, stop in
            let font = attrs[.font] as? NSFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let styled = traits.contains(.bold) || traits.contains(.italic)
                || (font.map { $0.pointSize != RichTextEditor.defaultFont.pointSize } ?? false)
                || ((attrs[.underlineStyle] as? NSNumber)?.intValue ?? 0) != 0
                || ((attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0) != 0
                || attrs[.backgroundColor] != nil
            if styled {
                found = true
                stop.pointee = true
            }
        }
        return found
    }
}

private extension NSFont {
    /// This font with `trait` switched on or off, same size.
    func with(_ trait: NSFontDescriptor.SymbolicTraits, added: Bool) -> NSFont {
        var traits = fontDescriptor.symbolicTraits
        if added { traits.insert(trait) } else { traits.remove(trait) }
        return NSFont(descriptor: fontDescriptor.withSymbolicTraits(traits), size: pointSize) ?? self
    }
}
