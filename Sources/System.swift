import AppKit
import Carbon.HIToolbox

/// The private macOS calls Quitch relies on. None of them needs a privacy permission.
/// They are looked up while running instead of linked, so if a macOS update removes one,
/// only that feature goes away and Quitch still starts.
@MainActor enum Private {
    private typealias SetHotKey = @convention(c) (Int32, Bool) -> Int32
    private typealias IsHotKey = @convention(c) (Int32) -> Bool
    private typealias Notify = @convention(c) (CFString, Int32) -> Int32
    private typealias Connection = @convention(c) () -> Int32
    private typealias Spaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias AXWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static func find<T>(_ name: String, _ type: T.Type) -> T? {
        // RTLD_DEFAULT: everything AppKit already loaded.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
            NSLog("Quitch: this macOS no longer has %@", name)
            return nil
        }
        return unsafeBitCast(symbol, to: type)
    }

    private static let setHotKey = find("CGSSetSymbolicHotKeyEnabled", SetHotKey.self)
    private static let isHotKey = find("CGSIsSymbolicHotKeyEnabled", IsHotKey.self)
    private static let notifyDock = find("CoreDockSendNotification", Notify.self)
    private static let connection = find("CGSMainConnectionID", Connection.self)
    private static let spaces = find("CGSCopySpacesForWindows", Spaces.self)
    private static let axWindow = find("_AXUIElementGetWindow", AXWindow.self)

    static func setSystemHotKey(_ key: Int32, enabled: Bool) { _ = setHotKey?(key, enabled) }
    static func isSystemHotKeyEnabled(_ key: Int32) -> Bool { isHotKey?(key) ?? false }
    static func toggleMissionControl() { _ = notifyDock?("com.apple.expose.awake" as CFString, 0) }

    /// nil when macOS can't say.
    static func hasDesktop(_ window: CGWindowID) -> Bool? {
        guard let connection, let spaces else { return nil }
        return spaces(connection(), 7, [window] as CFArray).map { CFArrayGetCount($0.takeRetainedValue()) > 0 } ?? false
    }

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let axWindow, axWindow(element, &id) == .success else { return nil }
        return id
    }
}

/// macOS's own shortcuts that Quitch switches off while it runs.
@MainActor enum SystemShortcuts {
    private static let commandTab: [Int32] = [1, 2]  // ⌘Tab, ⇧⌘Tab
    private static let spotlight: Int32 = 64
    private(set) static var tookSpotlight = false

    static func take() {
        commandTab.forEach { Private.setSystemHotKey($0, enabled: false) }
        if Private.isSystemHotKeyEnabled(spotlight) {
            tookSpotlight = true
            Private.setSystemHotKey(spotlight, enabled: false)
        }
    }

    static func giveBackCommandTab() { commandTab.forEach { Private.setSystemHotKey($0, enabled: true) } }

    static func giveBack() {
        commandTab.forEach { Private.setSystemHotKey($0, enabled: true) }
        if tookSpotlight { Private.setSystemHotKey(spotlight, enabled: true) }
    }
}

/// Global hotkeys through Carbon: the system wakes us only for these exact keys.
@MainActor enum Hotkeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var refs: [UInt32: EventHotKeyRef] = [:]
    private static var nextID: UInt32 = 1
    private static var installed = false

    @discardableResult
    static func add(_ key: Int, _ modifiers: Int, _ action: @escaping () -> Void) -> UInt32? {
        install()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers),
                                         EventHotKeyID(signature: 0x5154_4348, id: id),
                                         GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else {
            NSLog("Quitch: could not register hotkey %d (%d)", key, status)
            return nil
        }
        refs[id] = ref
        actions[id] = action
        return id
    }

    static func remove(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        actions[id] = nil
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = id.id
            MainActor.assumeIsolated { Hotkeys.actions[key]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// Mission Control, drawn by the Dock. It renders the live previews, so Quitch never captures the screen.
@MainActor enum MissionControl {
    static func toggle() { Private.toggleMissionControl() }

    static var isVisible: Bool { isVisible(in: Window.onScreen()) }

    /// While it is open, WindowManager keeps full-width panels above normal windows.
    /// The Dock's own window can't tell: a Dock that is always showing looks the same.
    static func isVisible(in windows: [Window]) -> Bool {
        let narrowest = NSScreen.screens.map(\.frame.width).min() ?? 0
        return windows.contains { $0.isWindowManager && $0.layer > 0 && $0.bounds.width >= narrowest * 0.95 }
    }
}

/// Window geometry only. Titles and pixels would need Screen Recording, so they are never requested.
struct Window: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    let alpha: Double
    let bounds: CGRect  // global, top-left origin
    let isWindowManager: Bool

    init?(_ info: [String: Any]) {
        guard let id = info[kCGWindowNumber as String] as? CGWindowID,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let layer = info[kCGWindowLayer as String] as? Int,
              let dict = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dict) else { return nil }
        self.id = id
        self.pid = pid
        self.layer = layer
        self.bounds = bounds
        isWindowManager = info[kCGWindowOwnerName as String] as? String == "WindowManager"
        alpha = info[kCGWindowAlpha as String] as? Double ?? 1
    }

    /// Front to back, current Spaces only.
    static func onScreen() -> [Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]] ?? []).compactMap(Window.init)
    }

    /// Whether an app has a window anywhere: any desktop, minimized or hidden.
    /// Apps also keep invisible helper windows, but those belong to no desktop.
    @MainActor static func exists(for pid: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]] ?? []).contains { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, let window = Window(info),
                  window.layer == 0, window.bounds.width > 80, window.bounds.height > 80 else { return false }
            return Private.hasDesktop(window.id) ?? true
        }
    }
}

/// Raises one exact window. Only used if the user has chosen to grant Accessibility.
@MainActor func raiseWindow(_ id: CGWindowID, pid: pid_t) {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.2)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
          let windows = value as? [AXUIElement] else { return }
    for window in windows {
        guard Private.windowID(of: window) == id else { continue }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        return
    }
}

/// Mouse state read by polling during ⌘Tab only. Needs no permission, unlike watching the keyboard.
@MainActor enum Mouse {
    static var clicks: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown) }
    static var isDown: Bool { CGEventSource.buttonState(.combinedSessionState, button: .left) }
    static var location: CGPoint { NSEvent.mouseLocation }  // global, bottom-left origin
}
