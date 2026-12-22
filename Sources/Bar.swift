import AppKit
import ServiceManagement

enum BarMode: String { case notch, spotlight }

struct Row {
    let title: String
    let hint: String
    let iconPath: String
    let run: @MainActor () -> Void
}

private final class BarPanel: NSPanel {
    var onShortcut: ((String) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }  // may cover the menu bar

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let key = event.charactersIgnoringModifiers, onShortcut?(key) == true else {
            return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

/// Black shape that grows out of the notch. The shape masks the whole view, content included,
/// so a single animation moves the edges and reveals the text together.
private final class NotchShape: NSView {
    private let shape = CAShapeLayer()
    private var current = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        layer?.mask = shape
    }
    required init?(coder: NSCoder) { fatalError() }

    func reset(to size: CGSize) {
        current = size
        shape.removeAllAnimations()
        shape.path = path(size)
    }

    enum Motion { case open, resize, close }

    func morph(to size: CGSize, _ motion: Motion) {
        guard size != current else { return }
        // Start from what is on screen now, so interrupting a motion never jumps.
        let from = shape.presentation()?.path ?? path(current)
        current = size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path(size)
        CATransaction.commit()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return shape.removeAllAnimations() }
        let animation: CABasicAnimation
        if motion == .close {
            animation = CABasicAnimation(keyPath: "path")
            animation.duration = Self.closeDuration
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
        } else {
            let spring = CASpringAnimation(perceptualDuration: motion == .open ? 0.2 : 0.14, bounce: motion == .open ? 0.12 : 0)
            spring.keyPath = "path"
            spring.duration = spring.settlingDuration  // never cut short, or it ends with a snap
            animation = spring
        }
        animation.fromValue = from
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        shape.add(animation, forKey: "path")
    }

    static let closeDuration = 0.12

    private func path(_ size: CGSize) -> CGPath {
        let top = bounds.maxY, left = bounds.midX - size.width / 2, right = bounds.midX + size.width / 2
        let bottom = top - size.height, ear: CGFloat = 8, r = min(24, size.height / 2 - 1)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: left - ear, y: top))
        p.addQuadCurve(to: CGPoint(x: left, y: top - ear), control: CGPoint(x: left, y: top))
        p.addLine(to: CGPoint(x: left, y: bottom + r))
        p.addQuadCurve(to: CGPoint(x: left + r, y: bottom), control: CGPoint(x: left, y: bottom))
        p.addLine(to: CGPoint(x: right - r, y: bottom))
        p.addQuadCurve(to: CGPoint(x: right, y: bottom + r), control: CGPoint(x: right, y: bottom))
        p.addLine(to: CGPoint(x: right, y: top - ear))
        p.addQuadCurve(to: CGPoint(x: right + ear, y: top), control: CGPoint(x: right, y: top))
        p.closeSubpath()
        return p
    }
}

/// All rows in one drawn view: no table, no cells.
private final class ResultsView: NSView {
    static let rowHeight: CGFloat = 44
    var rows: [Row] = [] { didSet { needsDisplay = true } }
    var selected = 0 { didSet { needsDisplay = true } }
    var icons: Icons?
    var onClick: ((Int) -> Void)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let i = Int(convert(event.locationInWindow, from: nil).y / Self.rowHeight)
        if rows.indices.contains(i) { onClick?(i) }
    }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, row) in rows.enumerated() {
            let rect = NSRect(x: 8, y: CGFloat(i) * Self.rowHeight, width: bounds.width - 16, height: Self.rowHeight)
            let isSelected = i == selected
            if isSelected {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1), xRadius: 12, yRadius: 12).fill()
            }
            if let icon = icons?.get(row.iconPath, points: 30) {
                ctx.saveGState()
                ctx.translateBy(x: rect.minX + 10, y: rect.midY + 15)
                ctx.scaleBy(x: 1, y: -1)
                ctx.interpolationQuality = .high
                ctx.draw(icon, in: CGRect(x: 0, y: 0, width: 30, height: 30))
                ctx.restoreGState()
            }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let hint = NSAttributedString(string: row.hint, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: isSelected ? NSColor.white : NSColor.secondaryLabelColor])
            let hintWidth = ceil(hint.size().width)
            hint.draw(at: NSPoint(x: rect.maxX - 12 - hintWidth, y: rect.midY - 8))
            let title = NSAttributedString(string: row.title, attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .medium), .paragraphStyle: style,
                .foregroundColor: isSelected ? NSColor.white : NSColor.labelColor])
            title.draw(in: NSRect(x: rect.minX + 50, y: rect.midY - 10, width: rect.width - 74 - hintWidth, height: 20))
        }
    }
}

@MainActor final class Bar: NSObject, NSWindowDelegate {
    private static let maxRows = 7
    private let index: AppIndex
    private let icons = Icons()
    private var panel: BarPanel?
    private var notch: NotchShape?
    private var glass: NSGlassEffectView?
    private let field = QueryField()
    private let results = ResultsView()
    private let content = NSView()
    private var topInset: CGFloat = 0
    private var notchSize = CGSize.zero

    private(set) var mode = BarMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .notch

    init(index: AppIndex) {
        self.index = index
        super.init()
        field.onChange = { [weak self] in self?.update() }
        field.onCommand = { [weak self] in self?.perform($0) }
        results.icons = icons
        results.onClick = { [weak self] in self?.results.selected = $0; self?.runSelected() }
        content.wantsLayer = true
        content.addSubview(field)
        content.addSubview(results)
    }

    var onIdle: (() -> Void)?
    private(set) var isOpen = false
    private var builtFor = ""
    private var closeCount = 0
    func toggle() { isOpen ? close() : open() }

    /// Builds the hidden panel ahead of time so ⌘Space only has to show it.
    func prepare() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let key = "\(mode) \(screen.frame) \(screen.safeAreaInsets.top)"
        if key != builtFor || panel == nil {
            builtFor = key
            build(on: screen)
        }
    }

    func open() {
        prepare()
        guard let panel else { return }
        isOpen = true
        closeCount += 1
        // Reopened while still closing: carry on from there instead of starting over.
        if let notch, !panel.isVisible { notch.reset(to: notchSize) }
        field.clear()
        index.noteRunning()
        update(.open)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        index.refreshIfNeeded { [weak self] in if self?.isOpen == true { self?.update() } }
    }

    private func build(on screen: NSScreen) {
        panel?.delegate = nil
        panel?.close()
        content.removeFromSuperview()
        glass?.contentView = nil
        glass = nil
        notch = nil
        let useNotch = mode == .notch && screen.safeAreaInsets.top > 0
        let width: CGFloat = useNotch ? 520 : 640
        let fieldHeight: CGFloat = 56
        topInset = useNotch ? screen.safeAreaInsets.top : 0
        let height = topInset + fieldHeight + CGFloat(Self.maxRows) * ResultsView.rowHeight + 10

        // Fixed-size clear window; only the visible shape inside it changes size.
        let windowWidth = width + 40
        let top = useNotch ? screen.frame.maxY : screen.frame.maxY - screen.frame.height * 0.2
        let panel = BarPanel(contentRect: NSRect(x: screen.frame.midX - windowWidth / 2, y: top - height,
                                                 width: windowWidth, height: height),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = !useNotch
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.title = "Quitch"
        panel.delegate = self
        panel.onShortcut = { [weak self] in
            switch $0 {
            case ",": self?.switchMode()
            case "a": self?.field.selectEverything()
            default: return false
            }
            return true
        }
        self.panel = panel
        let root = panel.contentView!
        content.frame = NSRect(x: 20, y: 0, width: width, height: height)
        field.frame = NSRect(x: 22, y: height - topInset - fieldHeight + 13, width: width - 44, height: 30)
        if useNotch {
            let shape = NotchShape(frame: root.bounds)
            let gapLeft = screen.auxiliaryTopLeftArea?.width ?? 0, gapRight = screen.auxiliaryTopRightArea?.width ?? 0
            notchSize = CGSize(width: screen.frame.width - gapLeft - gapRight, height: topInset)
            panel.appearance = NSAppearance(named: .darkAqua)
            root.addSubview(shape)
            shape.addSubview(content)
            notch = shape
        } else {
            let glass = NSGlassEffectView(frame: content.frame)
            glass.cornerRadius = 26
            glass.contentView = content
            root.addSubview(glass)
            self.glass = glass
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        closeCount += 1
        guard let notch, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return hide() }
        notch.morph(to: notchSize, .close)
        let count = closeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchShape.closeDuration) { [weak self] in
            if self?.closeCount == count { self?.hide() }
        }
    }

    private func hide() {
        panel?.orderOut(nil)
        results.rows = []
        icons.clear()
        onIdle?()
    }

    /// Drops the hidden panel and its graphics buffers for good.
    func discard() {
        panel?.delegate = nil
        panel?.close()
        panel = nil
        glass?.contentView = nil
        content.removeFromSuperview()
    }

    func switchMode() {
        mode = mode == .notch ? .spotlight : .notch
        UserDefaults.standard.set(mode.rawValue, forKey: "mode")
        close()
        hide()
        open()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private func perform(_ command: QueryField.Command) {
        let count = results.rows.count
        switch command {
        case .run: runSelected()
        case .cancel: close()
        case .down where count > 0: results.selected = (results.selected + 1) % count
        case .up where count > 0: results.selected = (results.selected + count - 1) % count
        default: break
        }
        if command == .up || command == .down { announceSelection() }
    }

    /// The rows are drawn, not real controls, so tell VoiceOver what is selected.
    private func announceSelection() {
        guard NSWorkspace.shared.isVoiceOverEnabled, results.rows.indices.contains(results.selected) else { return }
        let row = results.rows[results.selected]
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(row.title), \(row.hint)",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func runSelected() {
        guard results.rows.indices.contains(results.selected) else { return }
        let row = results.rows[results.selected]
        close()
        row.run()
    }

    private func update(_ motion: NotchShape.Motion = .resize) {
        let query = field.text
        let found = index.search(query, limit: Self.maxRows)
        let apps = found.map { app in
            var hint = index.runningPaths.contains(app.path) ? "Switch" : "Open"
            // Two copies of one app: say where each lives.
            if found.contains(where: { $0.name == app.name && $0.path != app.path }) {
                hint = (app.path as NSString).abbreviatingWithTildeInPath
            }
            return Row(title: app.name, hint: hint, iconPath: app.path) { [index] in
                index.used(app.path, query: query)
                openApp(app.path)
            }
        }
        results.rows = Array((commands(query) + apps).prefix(Self.maxRows))
        results.selected = 0
        announceSelection()

        let listHeight = CGFloat(results.rows.count) * ResultsView.rowHeight
        let shown = topInset + 56 + (results.rows.isEmpty ? 0 : listHeight + 8)
        let full = content.superview?.window?.contentView?.bounds.height ?? shown
        if let glass {
            glass.frame = NSRect(x: 20, y: full - shown, width: glass.frame.width, height: shown)
            content.frame = glass.bounds
            field.frame.origin.y = shown - 56 + 13
            results.frame = NSRect(x: 0, y: 8, width: content.bounds.width, height: listHeight)
            panel?.invalidateShadow()
        } else {
            results.frame = NSRect(x: 0, y: full - shown + 8, width: content.bounds.width, height: listHeight)
            notch?.morph(to: CGSize(width: content.bounds.width, height: shown), motion)
        }
    }

    /// Quitch's own settings live in the bar: type "quitch".
    private func commands(_ query: String) -> [Row] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard q.count >= 3, "quitch".hasPrefix(q) else { return [] }
        let icon = Bundle.main.bundlePath
        let login = SMAppService.mainApp.status == .enabled
        var rows = [
            Row(title: mode == .notch ? "Use Spotlight style" : "Use notch style", hint: "⌘,", iconPath: icon) { [weak self] in self?.switchMode() },
            Row(title: login ? "Stop opening at login" : "Open at login", hint: "Quitch", iconPath: icon) {
                do { try login ? SMAppService.mainApp.unregister() : SMAppService.mainApp.register() }
                catch { NSLog("Quitch: login item: %@", error.localizedDescription) }
            },
        ]
        if !AXIsProcessTrusted() {
            rows.append(Row(title: "Let ⌘Tab pick single windows", hint: "Asks for Accessibility", iconPath: icon) {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            })
        }
        rows.append(Row(title: "Quit Quitch", hint: "Quitch", iconPath: icon) { NSApp.terminate(nil) })
        return rows
    }
}
