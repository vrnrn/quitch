import AppKit

struct AppItem {
    let name: String
    let path: String
    let key: [UInt8]       // lowercased, accent-free
    let wordStarts: [Int]  // offsets into key

    init(name: String, path: String) {
        self.name = name
        self.path = path
        var key: [UInt8] = [], starts: [Int] = [], previousWasLetter = false, previousWasLower = false
        // Word starts include camel humps, so initials like "vsc" work. Folding one character at a
        // time keeps each start pointing at the right byte, whatever the script.
        for character in name {
            let isWord = character.isLetter || character.isNumber
            if isWord && (!previousWasLetter || (character.isUppercase && previousWasLower)) { starts.append(key.count) }
            previousWasLetter = isWord
            previousWasLower = character.isLowercase
            key += AppItem.fold(String(character))
        }
        self.key = key
        wordStarts = starts.filter { $0 < key.count }
    }

    static func fold(_ s: String) -> [UInt8] {
        Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8)
    }

    /// 0 means no match.
    func score(_ q: [UInt8]) -> Int {
        guard q.count <= key.count else { return 0 }
        if key.starts(with: q) { return key.count == q.count ? 1000 : 900 - min(key.count, 99) }
        for start in wordStarts where key[start...].starts(with: q) { return 700 - min(key.count, 99) }
        var matched = 0
        for start in wordStarts where matched < q.count && key[start] == q[matched] { matched += 1 }
        if matched == q.count { return 600 - min(key.count, 99) }
        if q.count > 1 {
            for i in 0...(key.count - q.count) where key[i...].starts(with: q) { return 400 - min(key.count, 99) }
        }
        // Letters in order, starting at a word: "slk" finds Slack.
        guard let first = wordStarts.first(where: { key[$0] == q[0] }) else { return 0 }
        var qi = 0, gaps = 0
        for i in first..<key.count {
            if key[i] == q[qi] { qi += 1; if qi == q.count { return max(1, 200 - gaps * 5) } } else { gaps += 1 }
        }
        return 0
    }
}

@MainActor final class AppIndex: NSObject {
    private(set) var apps: [AppItem] = []
    /// Most recently used first.
    private(set) var recent: [pid_t] = []
    private var folderDates: [String: Date] = [:]
    private var scanning = false
    private var uses = UserDefaults.standard.dictionary(forKey: "uses") as? [String: Int] ?? [:]

    override init() {
        super.init()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(quit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // Window order is the best guess at what was used before Quitch started.
        for window in Window.onScreen() where window.layer == 0 && !recent.contains(window.pid) { recent.append(window.pid) }
        (apps, folderDates) = Self.scan()
    }

    @objc private func activated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        recent.removeAll { $0 == app.processIdentifier }
        recent.insert(app.processIdentifier, at: 0)
    }

    @objc private func quit(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        recent.removeAll { $0 == app.processIdentifier }
    }

    /// Regular apps that are running, most recently used first.
    /// Finder always runs, so it only counts while it has a window.
    func running() -> [NSRunningApplication] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && ($0.bundleIdentifier != "com.apple.finder" || Window.exists(for: $0.processIdentifier))
        }
        let rank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return apps.sorted { (rank[$0.processIdentifier] ?? .max) < (rank[$1.processIdentifier] ?? .max) }
    }

    /// Taken once each time the bar opens, so typing only has to compare strings.
    private var runningItems: [AppItem] = []
    private var frontPath: String?
    private(set) var runningPaths = Set<String>()

    func noteRunning() {
        runningItems = running().compactMap { app in
            guard let path = app.bundleURL?.path else { return nil }
            return AppItem(name: app.localizedName ?? (path as NSString).lastPathComponent, path: path)
        }
        runningPaths = Set(runningItems.map(\.path))
        frontPath = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
    }

    /// Rescans only when an app folder changed. Costs a few stat calls otherwise.
    func refreshIfNeeded(_ done: @escaping @MainActor () -> Void) {
        guard !scanning, folderDates.contains(where: { Self.modified($0.key) != $0.value }) else { return }
        scanning = true
        Task.detached(priority: .userInitiated) {
            let result = Self.scan()
            await MainActor.run {
                (self.apps, self.folderDates) = result
                self.scanning = false
                done()
            }
        }
    }

    /// The app last picked for each first letter typed. Only the letter is kept, never the search.
    private var lastPick = UserDefaults.standard.dictionary(forKey: "lastPick") as? [String: String] ?? [:]

    private func firstLetter(_ query: String) -> String? {
        query.trimmingCharacters(in: .whitespaces).first.map {
            String($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
    }

    func used(_ path: String, query: String) {
        uses[path] = min(uses[path] ?? 0, 1000) + 1
        UserDefaults.standard.set(uses, forKey: "uses")
        if let letter = firstLetter(query), lastPick[letter] != path {
            lastPick[letter] = path
            UserDefaults.standard.set(lastPick, forKey: "lastPick")
        }
    }

    func search(_ query: String, limit: Int) -> [AppItem] {
        let running = runningItems
        let q = AppItem.fold(query.trimmingCharacters(in: .whitespaces))
        if q.isEmpty {
            // Previous app first, so ⌘Space then Return flips between two apps.
            return Array((running.filter { $0.path != frontPath } + running.filter { $0.path == frontPath }).prefix(limit))
        }
        let known = Set(apps.map(\.path))
        // For a single letter the last pick wins outright. After that it is only a nudge.
        let picked = firstLetter(query).flatMap { lastPick[$0] }, boost = q.count == 1 ? 2000 : 100
        return (apps + running.filter { !known.contains($0.path) })
            .compactMap { app -> (AppItem, Int)? in
                let score = app.score(q)
                guard score > 0 else { return nil }
                return (app, score + min(uses[app.path] ?? 0, 20) * 8 + (runningPaths.contains(app.path) ? 40 : 0)
                    + (app.path == picked ? boost : 0))
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
            .prefix(limit).map(\.0)
    }

    nonisolated private static func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    nonisolated private static func scan() -> ([AppItem], [String: Date]) {
        let fm = FileManager.default
        var apps: [AppItem] = [], dates: [String: Date] = [:]
        func add(_ path: String) {
            var name = fm.displayName(atPath: path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            apps.append(AppItem(name: name, path: path))
        }
        func walk(_ folder: String, _ depth: Int) {
            guard let entries = try? fm.contentsOfDirectory(atPath: folder) else { return }
            dates[folder] = modified(folder)
            for entry in entries where !entry.hasPrefix(".") {
                let path = folder + "/" + entry
                if entry.hasSuffix(".app") { add(path); continue }
                var isFolder: ObjCBool = false
                if depth > 0, fm.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue { walk(path, depth - 1) }
            }
        }
        autoreleasepool {
            walk("/Applications", 2)
            walk("/System/Applications", 1)
            walk(NSHomeDirectory() + "/Applications", 2)
        }
        return (apps, dates)
    }
}

/// Small icon bitmaps, kept only while a panel is open.
@MainActor final class Icons {
    private var cache: [String: CGImage] = [:]

    func get(_ path: String, points: CGFloat) -> CGImage? {
        if let hit = cache[path] { return hit }
        let px = Int(points * 2)
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        // The full-size icon is freed right away; only the small bitmap stays.
        autoreleasepool { NSWorkspace.shared.icon(forFile: path).draw(in: NSRect(x: 0, y: 0, width: px, height: px)) }
        NSGraphicsContext.restoreGraphicsState()
        let image = ctx.makeImage()
        cache[path] = image
        return image
    }

    func clear() { cache = [:] }
}

@MainActor func openApp(_ path: String) {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config) { _, error in
        if let error { NSLog("Quitch: could not open %@: %@", path, error.localizedDescription) }
    }
}
