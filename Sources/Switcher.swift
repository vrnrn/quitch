import AppKit
import Carbon.HIToolbox

/// ⌘Tab. A quick tap flips to the last app. Holding ⌘ opens Mission Control and draws the
/// selection on top of its live previews, using only the positions the window list reports.
@MainActor final class Switcher {
    private struct Entry {
        let app: NSRunningApplication
        let window: CGWindowID?  // nil: nothing visible to preview
        let name: String
        let badge = CALayer()
    }

    private struct Overlay {
        let screen: NSScreen
        let panel: NSPanel
        let root: CALayer
    }

    private let index: AppIndex
    private let icons = Icons()
    private var entries: [Entry] = []
    private var selected = 0
    private var overlays: [Overlay] = []
    private let ring = CALayer()
    private let label = CALayer()
    private let labelText = CATextLayer()
    private let shelf = CALayer()
    private var timer: Timer?
    private var sessionKeys: [UInt32] = []
    private var previewAt = 0.0
    private var closingUntil = 0.0
    private var requestedPreviews = false
    private var sawPreviews = false
    private var ticks = 0
    private var windows: [Window] = []  // refreshed by tick, shared by everything it calls
    private var needsLayout = false
    private var previewsUnavailable = false
    var onIdle: (() -> Void)?
    private var targets: [CGRect] = []  // where each entry is on screen, global bottom-left
    private var clicksSeen: UInt32 = 0
    private var mouseAt = CGPoint.zero
    private var mouseDown: (at: CGPoint, entry: Entry?, positions: [CGWindowID: CGRect])?
    private var revealed = false
    private var requestedAt = 0.0
    private var startPositions: [CGWindowID: CGRect] = [:]
    private var lastPositions: [CGWindowID: CGRect] = [:]
    private var sessionCount = 0

    private static let holdDelay = 0.14
    private static let badgeSize: CGFloat = 44
    private static let labelFont = NSFont.systemFont(ofSize: 15, weight: .semibold)

    init(index: AppIndex) { self.index = index }

    var isActive: Bool { timer != nil }

    func press(_ step: Int) {
        if !isActive { begin() }
        guard !entries.isEmpty else { return }
        selected = (selected + step + entries.count) % entries.count
        if !overlays.isEmpty { layout(animated: true); needsLayout = false }
    }

    private func begin() {
        entries = makeEntries()
        guard !entries.isEmpty else { return }
        // If the front app has no window, the first entry is already the "previous" one.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        selected = entries[0].app.processIdentifier == front ? 0 : -1
        sessionCount += 1
        requestedPreviews = false
        sawPreviews = false
        previewsUnavailable = false
        startPositions = [:]
        ticks = 0
        revealed = false
        targets = []
        clicksSeen = Mouse.clicks
        mouseAt = Mouse.location
        mouseDown = nil
        previewAt = CACurrentMediaTime() + Self.holdDelay
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        sessionKeys = [
            Hotkeys.add(kVK_Escape, cmdKey) { [weak self] in self?.end(commit: false) },
            Hotkeys.add(kVK_RightArrow, cmdKey) { [weak self] in self?.press(1) },
            Hotkeys.add(kVK_LeftArrow, cmdKey) { [weak self] in self?.press(-1) },
        ].compactMap { $0 }
    }

    /// Windows on this Space front to back, then running apps that have none here.
    private func makeEntries() -> [Entry] {
        let running = index.running()
        let byPID = Dictionary(running.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        // Raising one exact window needs Accessibility. Without it, list each app once.
        let perWindow = AXIsProcessTrusted()
        var seen = Set<pid_t>(), result: [Entry] = []
        for window in Window.onScreen()
        where window.layer == 0 && window.alpha > 0 && window.bounds.width > 80 && window.bounds.height > 80 {
            guard let app = byPID[window.pid], perWindow || !seen.contains(window.pid) else { continue }
            seen.insert(window.pid)
            result.append(Entry(app: app, window: window.id, name: app.localizedName ?? ""))
        }
        for app in running where !seen.contains(app.processIdentifier) {
            result.append(Entry(app: app, window: nil, name: app.localizedName ?? ""))
        }
        return result
    }

    private func tick() {
        ticks += 1
        if handleMouse() { return }
        guard CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) else { return end(commit: true) }
        let now = CACurrentMediaTime()
        if !requestedPreviews {
            guard now >= previewAt else { return }
            windows = Window.onScreen()
            let visible = MissionControl.isVisible(in: windows)
            if visible && now < closingUntil { return }  // let our previous one finish closing
            requestedPreviews = true
            requestedAt = now
            startPositions = previewPositions()
            lastPositions = startPositions
            if !visible { MissionControl.toggle() }
            showOverlays()
        }
        // Follow every frame while the previews move, then only look in now and then.
        // The ⌘ key and the mouse are still read every tick, which costs next to nothing.
        if now - requestedAt < 1 || ticks % 12 == 0 {
            let before = windows
            windows = Window.onScreen()
            let visible = previewsOpen(in: windows)
            if visible { sawPreviews = true }
            // Mission Control was closed some other way.
            if sawPreviews && !visible { return end(commit: false) }
            if before != windows { needsLayout = true }
        }
        if !sawPreviews && now - requestedAt > 0.6 && !previewsUnavailable {
            previewsUnavailable = true  // the switcher still works, as a row of icons
            needsLayout = true
        }
        if needsLayout {
            layout(animated: false)
            needsLayout = false
        }
        if !revealed && ticks % 3 == 0 { revealWhenSettled(now) }
    }

    /// Mission Control gets every click. Returns true while the mouse is in charge, so that
    /// letting go of ⌘ around a click cannot switch to the outlined app instead.
    private func handleMouse() -> Bool {
        let location = Mouse.location
        if mouseDown == nil && Mouse.clicks != clicksSeen {
            clicksSeen = Mouse.clicks
            guard requestedPreviews else { end(commit: false); return true }
            mouseDown = (location, entry(at: location), previewPositions())
        }
        if let press = mouseDown {
            if Mouse.isDown { return true }
            mouseDown = nil
            if hypot(location.x - press.at.x, location.y - press.at.y) < 10 {
                handOver(press.entry, positions: press.positions)
                return true
            }
            mouseAt = location  // a window was dragged, not clicked
        }
        if revealed && hypot(location.x - mouseAt.x, location.y - mouseAt.y) > 3 {
            mouseAt = location
            if let hovered = targets.lastIndex(where: { $0.contains(location) }), hovered != selected {
                selected = hovered
                needsLayout = true
            }
        }
        return false
    }

    private func entry(at point: CGPoint) -> Entry? {
        // Icons without a preview come last and are drawn on top, so search from the end.
        if let i = targets.lastIndex(where: { $0.contains(point) }), entries.indices.contains(i) { return entries[i] }
        // Another window of an app that is listed once.
        let flipped = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
        guard let window = Window.onScreen().first(where: { $0.layer == 0 && $0.bounds.contains(flipped) }) else { return nil }
        return entries.first { $0.app.processIdentifier == window.pid }
    }

    /// Ends our part after a click and lets Mission Control finish. Steps in only if it did not.
    private func handOver(_ target: Entry?, positions before: [CGWindowID: CGRect]) {
        let session = sessionCount
        tearDown()
        closingUntil = CACurrentMediaTime() + 1.2
        guard let target else { return }  // empty space or the Spaces bar: entirely Mission Control's
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            guard session == sessionCount, previewsOpen(in: Window.onScreen()) else { return }
            let now = Dictionary(Window.onScreen().map { ($0.id, $0.bounds) }, uniquingKeysWith: { a, _ in a })
            let isClosing = before.contains { id, old in
                now[id].map { abs($0.minX - old.minX) + abs($0.minY - old.minY) + abs($0.width - old.width) > 12 } ?? false
            }
            if !isClosing {
                activate(target)
                closePreviews()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            guard session == sessionCount, NSWorkspace.shared.frontmostApplication != target.app else { return }
            activate(target)
        }
    }

    /// Mission Control is open if macOS shows its panels, or, should a future macOS change those,
    /// if our windows have shrunk into previews.
    private func previewsOpen(in windows: [Window]) -> Bool {
        MissionControl.isVisible(in: windows) || windows.contains { window in
            startPositions[window.id].map { window.bounds.width < $0.width * 0.9 && window.bounds.height < $0.height * 0.9 } ?? false
        }
    }

    private func previewPositions() -> [CGWindowID: CGRect] {
        let wanted = Set(entries.compactMap(\.window))
        return Dictionary(windows.filter { wanted.contains($0.id) }.map { ($0.id, $0.bounds) },
                          uniquingKeysWith: { a, _ in a })
    }

    /// The window list trails what the Dock draws, so an outline drawn mid-flight visibly lags its
    /// window. Stay hidden until the previews have all but landed, then fade in on top of them.
    private func revealWhenSettled(_ now: Double) {
        let positions = previewPositions()
        func farthest(from old: [CGWindowID: CGRect]) -> CGFloat {
            positions.reduce(0) { most, item in
                guard let before = old[item.key] else { return most }
                let b = item.value
                return max(most, abs(b.minX - before.minX), abs(b.minY - before.minY),
                           abs(b.maxX - before.maxX), abs(b.maxY - before.maxY))
            }
        }
        let landed = farthest(from: startPositions) > 8 && farthest(from: lastPositions) < 6
        lastPositions = positions
        // The time limit covers previews that have nowhere to move, or Mission Control not opening.
        guard landed || now - requestedAt > 0.6 else { return }
        revealed = true
        for overlay in overlays {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = 0.1
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            overlay.root.opacity = 1
            CATransaction.commit()
            overlay.root.add(fade, forKey: "fade")
        }
    }

    private func end(commit: Bool) {
        let target = commit && entries.indices.contains(selected) ? entries[selected] : nil
        tearDown()
        if let target { activate(target) }
        if requestedPreviews { closePreviews() }
    }

    private func tearDown() {
        timer?.invalidate()
        timer = nil
        sessionKeys.forEach(Hotkeys.remove)
        sessionKeys = []
        overlays.forEach { $0.panel.close() }
        overlays = []
        entries = []
        targets = []
        windows = []
        icons.clear()
        onIdle?()
    }

    /// The Dock takes a moment to start and to finish, so a release right after opening
    /// can arrive before Mission Control exists. Look again instead of trusting one check.
    private func closePreviews() {
        let session = sessionCount
        closingUntil = CACurrentMediaTime() + 1.2
        if previewsOpen(in: Window.onScreen()) {
            MissionControl.toggle()
        } else if !sawPreviews {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
                if session == sessionCount && previewsOpen(in: Window.onScreen()) { MissionControl.toggle() }
            }
        } else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            if session == sessionCount && previewsOpen(in: Window.onScreen()) { MissionControl.toggle() }
        }
    }

    private func activate(_ entry: Entry) {
        let app = entry.app
        guard let window = entry.window else {
            if let path = app.bundleURL?.path { openApp(path) }  // unhides, or reopens a window
            return
        }
        app.activate(options: [])
        if AXIsProcessTrusted() { raiseWindow(window, pid: app.processIdentifier) }
    }

    // MARK: Drawing

    private func showOverlays() {
        overlays = NSScreen.screens.map { screen in
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true  // clicks go through to the previews
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.animationBehavior = .none
            panel.title = "Quitch Switcher"
            let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.layer = CALayer()
            view.layer?.opacity = 0  // see revealWhenSettled
            view.wantsLayer = true
            panel.contentView = view
            panel.orderFrontRegardless()
            return Overlay(screen: screen, panel: panel, root: view.layer!)
        }
        guard let main = overlays.first(where: { $0.screen == NSScreen.main }) ?? overlays.first else { return }
        let scale = main.screen.backingScaleFactor

        shelf.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        shelf.cornerRadius = 20
        shelf.zPosition = 1
        ring.borderColor = NSColor.controlAccentColor.cgColor
        ring.borderWidth = 5
        ring.cornerRadius = 14
        ring.zPosition = 2
        labelText.font = Self.labelFont
        labelText.fontSize = Self.labelFont.pointSize
        labelText.alignmentMode = .center
        labelText.truncationMode = .end
        labelText.foregroundColor = .white
        labelText.contentsScale = scale
        place(labelText, in: label)
        label.backgroundColor = NSColor.controlAccentColor.cgColor
        label.cornerRadius = 13
        label.zPosition = 4
        for entry in entries {
            entry.badge.contentsScale = scale
            entry.badge.zPosition = 3
            entry.badge.shadowOpacity = 0.4
            entry.badge.shadowRadius = 4
            entry.badge.shadowOffset = CGSize(width: 0, height: -2)
            if let path = entry.app.bundleURL?.path { entry.badge.contents = icons.get(path, points: Self.badgeSize) }
        }
        layout(animated: false)
    }

    private func layout(animated: Bool) {
        guard let main = overlays.first(where: { $0.screen == NSScreen.main }) ?? overlays.first,
              entries.indices.contains(selected) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.1)
        defer { CATransaction.commit() }

        let positions = previewsUnavailable ? [:] : Dictionary(windows.map { ($0.id, $0.bounds) }, uniquingKeysWith: { a, _ in a })
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let size = Self.badgeSize

        // Apps with nothing to preview sit in a shelf at the bottom.
        let shelved = entries.indices.filter { entries[$0].window.flatMap { positions[$0] } == nil }
        let step = min(size + 16, (main.root.bounds.width - 80) / CGFloat(max(shelved.count, 1)))
        let shelfWidth = CGFloat(shelved.count) * step + 16
        let shelfFrame = CGRect(x: main.root.bounds.midX - shelfWidth / 2,
                                y: main.screen.visibleFrame.minY - main.screen.frame.minY + 10,
                                width: shelfWidth, height: size + 20)
        if shelved.isEmpty {
            shelf.removeFromSuperlayer()
        } else if shelf.superlayer !== main.root {
            main.root.insertSublayer(shelf, at: 0)
        }
        shelf.frame = shelfFrame

        targets.removeAll(keepingCapacity: true)
        for (i, entry) in entries.enumerated() {
            var host = main, target: CGRect, iconFrame: CGRect
            if let window = entry.window, let bounds = positions[window] {
                // Window list is top-left based, layers are bottom-left.
                let global = CGRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
                host = overlays.first { $0.screen.frame.contains(CGPoint(x: global.midX, y: global.midY)) } ?? main
                target = global.offsetBy(dx: -host.screen.frame.minX, dy: -host.screen.frame.minY).insetBy(dx: -7, dy: -7)
                iconFrame = CGRect(x: target.midX - size / 2, y: target.minY + 16, width: size, height: size)
            } else {
                let slot = CGFloat(shelved.firstIndex(of: i) ?? 0)
                iconFrame = CGRect(x: shelfFrame.minX + 8 + slot * step + (step - size) / 2, y: shelfFrame.minY + 10, width: size, height: size)
                target = iconFrame.insetBy(dx: -6, dy: -6)
            }
            place(entry.badge, in: host.root)
            entry.badge.frame = iconFrame
            targets.append(target.offsetBy(dx: host.screen.frame.minX, dy: host.screen.frame.minY))
            guard i == selected else { continue }
            place(ring, in: host.root)
            ring.frame = target
            place(label, in: host.root)
            labelText.string = entry.name
            let width = min(ceil((entry.name as NSString).size(withAttributes: [.font: Self.labelFont]).width) + 28, 360)
            let x = min(max(target.midX - width / 2, 8), host.root.bounds.width - width - 8)
            label.frame = CGRect(x: x, y: iconFrame.maxY + 8, width: width, height: 26)
            // A text layer draws from its top edge, so place it to put the capitals mid-label.
            let font = Self.labelFont, textHeight = ceil(font.ascender - font.descender)
            let top = label.bounds.midY - font.capHeight / 2 + font.ascender + 1  // the layer rounds its baseline down
            labelText.frame = CGRect(x: 10, y: top - textHeight, width: width - 20, height: textHeight)
        }
    }

    private func place(_ layer: CALayer, in parent: CALayer?) {
        guard layer.superlayer !== parent else { return }
        layer.removeFromSuperlayer()
        parent?.addSublayer(layer)
    }
}
