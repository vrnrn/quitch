import AppKit
import Carbon.HIToolbox

/// A one-line search field. NSTextField would do, but it loads a full text editor: over 11 MB of
/// memory to type a few letters. This one handles plain keys itself and only calls on macOS's input
/// system for dead keys (´ then e) and input methods such as Japanese or Chinese.
@MainActor final class QueryField: NSView, @preconcurrency NSTextInputClient {
    enum Command { case up, down, run, cancel }

    var onChange: (() -> Void)?
    var onCommand: ((Command) -> Void)?
    private(set) var text = ""
    private var caret = 0  // in characters
    private var marked = ""  // being composed by an input method
    private var allSelected = false
    private static let font = NSFont.systemFont(ofSize: 22)
    private static let maxLength = 100

    override var acceptsFirstResponder: Bool { true }

    func clear() {
        text = ""
        caret = 0
        marked = ""
        allSelected = false
        needsDisplay = true
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        if marked.isEmpty && !usesInputMethod {
            if handle(event) { return }
            if let typed = event.characters, !typed.isEmpty, isPrintable(typed),
               event.modifierFlags.isDisjoint(with: [.command, .control]) {
                insert(typed)
                return
            }
        }
        inputContext?.handleEvent(event)
    }

    private var usesInputMethod: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let type = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        return Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue() != kTISTypeKeyboardLayout
    }

    private func isPrintable(_ s: String) -> Bool {
        // Function keys arrive as private-use characters.
        s.unicodeScalars.allSatisfy { !$0.properties.isWhitespace || $0 == " " }
            && !s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F || (0xF700...0xF8FF).contains($0.value) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        let toEnd = flags.contains(.command), byWord = flags.contains(.option)
        switch Int(event.keyCode) {
        case kVK_UpArrow: onCommand?(.up)
        case kVK_DownArrow: onCommand?(.down)
        case kVK_Tab: onCommand?(flags.contains(.shift) ? .up : .down)
        case kVK_Return, kVK_ANSI_KeypadEnter: onCommand?(.run)
        case kVK_Escape: onCommand?(.cancel)
        case kVK_LeftArrow: move(to: allSelected || toEnd ? 0 : byWord ? wordStart : caret - 1)
        case kVK_RightArrow: move(to: allSelected || toEnd ? text.count : byWord ? wordEnd : caret + 1)
        case kVK_Home: move(to: 0)
        case kVK_End: move(to: text.count)
        case kVK_Delete: delete(from: toEnd ? 0 : byWord ? wordStart : caret - 1, to: caret)
        case kVK_ForwardDelete: delete(from: caret, to: caret + 1)
        case kVK_ANSI_N where flags.contains(.control): onCommand?(.down)
        case kVK_ANSI_P where flags.contains(.control): onCommand?(.up)
        default: return false
        }
        return true
    }

    func selectEverything() {
        allSelected = !text.isEmpty
        needsDisplay = true
    }

    // MARK: Editing

    private func insert(_ typed: String) {
        if allSelected { text = ""; caret = 0; allSelected = false }
        let clean = String(typed.filter { isPrintable(String($0)) }.prefix(Self.maxLength - min(text.count, Self.maxLength)))
        let before = text.count
        text.insert(contentsOf: clean, at: index(caret))
        caret = min(caret + text.count - before, text.count)
        changed()
    }

    private func delete(from: Int, to: Int) {
        let whole = allSelected
        let start = whole ? 0 : max(from, 0), end = whole ? text.count : min(to, text.count)
        allSelected = false
        guard start < end else { needsDisplay = true; return }
        text.removeSubrange(index(start)..<index(end))
        caret = start
        changed()
    }

    private func move(to position: Int) {
        allSelected = false
        caret = min(max(position, 0), text.count)
        needsDisplay = true
    }

    private func changed() {
        needsDisplay = true
        onChange?()
    }

    private func index(_ i: Int) -> String.Index { text.index(text.startIndex, offsetBy: min(max(i, 0), text.count)) }

    private var wordStart: Int {
        let left = Array(text.prefix(caret))
        var i = left.count
        while i > 0, left[i - 1] == " " { i -= 1 }
        while i > 0, left[i - 1] != " " { i -= 1 }
        return i
    }

    private var wordEnd: Int {
        let all = Array(text)
        var i = caret
        while i < all.count, all[i] == " " { i += 1 }
        while i < all.count, all[i] != " " { i += 1 }
        return i
    }

    // MARK: Drawing

    private func styled(_ s: String, _ color: NSColor, underline: Bool = false) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: Self.font, .foregroundColor: color,
                                                   .underlineStyle: underline ? NSUnderlineStyle.single.rawValue : 0])
    }

    private var caretX: CGFloat { ceil(styled(String(text.prefix(caret)) + marked, .labelColor).size().width) }

    override func draw(_ dirty: NSRect) {
        let line = NSMutableAttributedString()
        line.append(styled(String(text.prefix(caret)), .labelColor))
        line.append(styled(marked, .labelColor, underline: true))
        line.append(styled(String(text.dropFirst(caret)), .labelColor))
        let isEmpty = line.length == 0
        let x = caretX, shift = max(0, x - bounds.width + 4)  // keep the caret in view
        let height = ceil(Self.font.ascender - Self.font.descender), y = ((bounds.height - height) / 2).rounded()
        NSBezierPath(rect: bounds).addClip()
        if allSelected {
            NSColor.selectedTextBackgroundColor.setFill()
            NSRect(x: 0, y: y, width: line.size().width, height: height).fill()
        }
        (isEmpty ? styled("Search apps", .tertiaryLabelColor) : line).draw(at: NSPoint(x: (isEmpty ? 3 : 0) - shift, y: y))
        if !allSelected {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: x - shift, y: y, width: 2, height: height), xRadius: 1, yRadius: 1).fill()
        }
    }

    // MARK: Input methods

    func insertText(_ string: Any, replacementRange: NSRange) {
        marked = ""
        insert((string as? NSAttributedString)?.string ?? string as? String ?? "")
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if allSelected { delete(from: 0, to: text.count) }
        marked = String(((string as? NSAttributedString)?.string ?? string as? String ?? "").prefix(Self.maxLength))
        needsDisplay = true
    }

    func unmarkText() {
        let done = marked
        marked = ""
        if !done.isEmpty { insert(done) }
    }

    /// Keys the input method did not want.
    override func doCommand(by selector: Selector) {
        if let event = NSApp.currentEvent, event.type == .keyDown { _ = handle(event) }
    }

    func hasMarkedText() -> Bool { !marked.isEmpty }
    func markedRange() -> NSRange {
        marked.isEmpty ? NSRange(location: NSNotFound, length: 0)
            : NSRange(location: text.prefix(caret).utf16.count, length: marked.utf16.count)
    }
    func selectedRange() -> NSRange {
        allSelected ? NSRange(location: 0, length: text.utf16.count)
            : NSRange(location: text.prefix(caret).utf16.count + marked.utf16.count, length: 0)
    }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let local = NSRect(x: min(caretX, bounds.width), y: 0, width: 1, height: bounds.height)
        return window?.convertToScreen(convert(local, to: nil)) ?? .zero
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? { "Search apps" }
    override func accessibilityValue() -> Any? { text }
}
