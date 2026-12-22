import AppKit
import Carbon.HIToolbox
import ServiceManagement

if CommandLine.arguments.contains("--restore") {
    // Puts ⌘Tab back if Quitch was ever force-killed.
    SystemShortcuts.giveBack()
    exit(0)
}

if CommandLine.arguments.contains("--open-at-login") {
    // Same as "Open at login" in the bar, for scripts.
    do { try SMAppService.mainApp.register() } catch { print("Could not turn on open at login: \(error.localizedDescription)") }
    print(SMAppService.mainApp.status == .enabled ? "Quitch opens at login." : "Not on yet. Check System Settings > General > Login Items.")
    exit(0)
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    private var signals: [any DispatchSourceSignal] = []
    private let index = AppIndex()
    private var trim: DispatchWorkItem?
    private static let trimDelay = 15.0
    private var commandTabWorks = false
    private var bar: Bar!
    private var switcher: Switcher!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy would fight the first over the same keys.
        let me = NSRunningApplication.current
        if let id = me.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != me && !$0.isTerminated }) {
            exit(0)
        }
        makePanels()
        SystemShortcuts.take()
        // macOS can switch its own shortcuts back on across sleep and user switching.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(retakeShortcuts), name: name, object: nil)
        }
        CrashGuard.start(tookSpotlight: SystemShortcuts.tookSpotlight)
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            source.resume()
            signals.append(source)
        }
        Hotkeys.add(kVK_Space, cmdKey) { [unowned self] in bar.toggle() }
        let forward = Hotkeys.add(kVK_Tab, cmdKey) { [unowned self] in bar.close(); switcher.press(1) }
        Hotkeys.add(kVK_Tab, cmdKey | shiftKey) { [unowned self] in bar.close(); switcher.press(-1) }
        // Never leave the Mac with no ⌘Tab at all.
        commandTabWorks = forward != nil
        if !commandTabWorks { SystemShortcuts.giveBackCommandTab() }

        // There is no Dock icon or window, so show something the first time.
        if !UserDefaults.standard.bool(forKey: "opened") {
            UserDefaults.standard.set(true, forKey: "opened")
            bar.open()
        }
    }

    @objc private func retakeShortcuts() {
        SystemShortcuts.take()
        if !commandTabWorks { SystemShortcuts.giveBackCommandTab() }
    }

    /// Opening the app again shows the bar, which is also where its settings are.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !bar.isOpen { bar.open() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        SystemShortcuts.giveBack()
        CrashGuard.quitNormally()
    }

    private func makePanels() {
        bar = Bar(index: index)
        switcher = Switcher(index: index)
        bar.onIdle = { [weak self] in self?.trimSoon() }
        switcher.onIdle = { [weak self] in self?.trimSoon() }
        bar.prepare()
    }

    /// Once Quitch has been left alone for a bit, start over with fresh, never-shown panels.
    /// They have no graphics buffers yet, and freed memory goes back to macOS.
    private func trimSoon() {
        trim?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !bar.isOpen, !switcher.isActive else { return }
            autoreleasepool {
                bar.discard()
                makePanels()
            }
            DispatchQueue.main.async { malloc_zone_pressure_relief(nil, 0) }
        }
        trim = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.trimDelay, execute: work)
    }
}

let delegate = Delegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
