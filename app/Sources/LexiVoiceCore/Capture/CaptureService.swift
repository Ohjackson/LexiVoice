import AppKit
import ApplicationServices
import Foundation
import os

private let log = Logger(subsystem: "app.lexivoice", category: "capture")

/// System-wide AI response capture using the macOS Accessibility API.
///
/// * Watches only supported AI desktop apps and browsers; inside browsers, only allow-listed AI hosts.
/// * Reads text only from elements identified as assistant responses (never the rest of the page).
/// * AXObserver notifications trigger scans; a light poll covers notifications Chromium/WebKit coalesce.
@MainActor
public final class CaptureService: ObservableObject {
    @Published public var enabled = true
    @Published public private(set) var trusted = AXPermission.isTrusted
    @Published public private(set) var statusLine = "Starting…"
    @Published public private(set) var lastScanMs: Double = 0

    public var profiles: [SiteProfile] = SiteProfiles.builtIn
    public var enabledBundleIDs: Set<String>? = nil  // nil = all supported
    public var onSnapshot: ((ResponseSnapshot) -> Void)?

    private let scanQueue = DispatchQueue(label: "lexivoice.ax.scan", qos: .userInitiated)
    private var observers: [pid_t: AXObserver] = [:]
    private var appInfo: [pid_t: (bundleID: String, name: String)] = [:]
    private var pollTimer: Timer?
    private var trustTimer: Timer?
    private var hotPid: pid_t?
    private var hotUntil = Date.distantPast
    private var pendingScan: [pid_t: Bool] = [:]
    private var lastNotifyScan: [pid_t: Date] = [:]
    nonisolated(unsafe) private var cache: [pid_t: ScanCache] = [:]   // touched only on scanQueue
    nonisolated(unsafe) private var webAreaMisses: [pid_t: Int] = [:]  // scanQueue only
    nonisolated(unsafe) private var growth: [String: GrowthDetector] = [:]  // scanQueue only

    struct ScanCache {
        var windowKey: Int
        var webArea: AXElement?
        var lastResponse: AXElement?
        var responseIndex: Int
        var locatedAt: Date
        /// No element carries the site's response markers (Chromium/Electron expose no DOM classes):
        /// detect the response by watching the conversation area grow instead.
        var growthMode = false
        var conversationRoot: AXElement?
        var growthScanAt = Date.distantPast
        var growthScanCost: Double = 0
    }

    public init() {}

    // MARK: lifecycle

    public func start() {
        trusted = AXPermission.isTrusted
        if !trusted {
            statusLine = "Accessibility permission needed"
            trustTimer?.invalidate()
            trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if AXPermission.isTrusted {
                        self.trusted = true
                        self.trustTimer?.invalidate()
                        self.start()
                    }
                }
            }
            return
        }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(appTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for app in NSWorkspace.shared.runningApplications { attach(app) }
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        updateStatus()
    }

    public func stop() {
        pollTimer?.invalidate(); pollTimer = nil
        for (_, o) in observers { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        observers.removeAll()
        appInfo.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    public func isSupported(bundleID: String) -> Bool {
        if let e = enabledBundleIDs, !e.contains(bundleID) { return false }
        if SiteProfiles.browsers[bundleID] != nil { return true }
        return profiles.contains { $0.enabled && $0.bundleIDs.contains(bundleID) }
    }

    private func updateStatus() {
        let names = Set(appInfo.values.map(\.name)).sorted()
        statusLine = names.isEmpty ? "No supported AI app or browser running" : "Watching: " + names.joined(separator: ", ")
    }

    @objc private func appLaunched(_ n: Notification) {
        if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            // Give the app a moment to create its windows.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.attach(app) }
        }
    }

    @objc private func appTerminated(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        detach(app.processIdentifier)
    }

    @objc private func appActivated(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if appInfo[app.processIdentifier] == nil { attach(app) }
        if SiteProfiles.chromiumBased.contains(app.bundleIdentifier ?? "") { enableWebAccessibility(app.processIdentifier, enhanced: false) }
        requestScan(app.processIdentifier)
    }

    private func attach(_ app: NSRunningApplication) {
        guard let bid = app.bundleIdentifier, isSupported(bundleID: bid), app.processIdentifier > 0 else { return }
        let pid = app.processIdentifier
        guard observers[pid] == nil else { return }
        let name = app.localizedName ?? bid
        appInfo[pid] = (bid, name)
        if SiteProfiles.chromiumBased.contains(bid) { enableWebAccessibility(pid, enhanced: false) }

        var obs: AXObserver?
        let cb: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let svc = Unmanaged<CaptureService>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { svc.notified() }
        }
        guard AXObserverCreate(pid, cb, &obs) == .success, let obs else {
            log.error("AXObserverCreate failed for \(bid, privacy: .public)")
            return
        }
        let appEl = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXValueChangedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification,
                  kAXFocusedWindowChangedNotification, kAXTitleChangedNotification, "AXLiveRegionChanged", "AXLoadComplete"] {
            AXObserverAddNotification(obs, appEl, n as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observers[pid] = obs
        updateStatus()
        log.info("attached to \(bid, privacy: .public)")
    }

    private func detach(_ pid: pid_t) {
        if let o = observers.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
        }
        appInfo[pid] = nil
        scanQueue.async { [weak self] in self?.cache[pid] = nil }
        if hotPid == pid { hotPid = nil }
        updateStatus()
    }

    /// Chromium/Electron build their web accessibility tree only for assistive tech. This is the
    /// documented opt-in (Electron docs: "AXManualAccessibility"). AXEnhancedUserInterface is the
    /// heavier legacy switch, used only if the first one exposes no web content.
    nonisolated private func enableWebAccessibility(_ pid: pid_t, enhanced: Bool) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    }

    // MARK: scheduling

    private func notified() {
        // Notifications can arrive in bursts; scan the frontmost/hot app at most every 150 ms.
        guard enabled, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? hotPid else { return }
        let now = Date()
        if let last = lastNotifyScan[pid], now.timeIntervalSince(last) < 0.15 { return }
        lastNotifyScan[pid] = now
        requestScan(pid)
    }

    private var pollTick = 0

    private func poll() {
        guard enabled, trusted else { return }
        pollTick += 1
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let front, appInfo[front] != nil {
            requestScan(front)
        }
        // Supported apps that are visible on screen but not in front are checked every ~1.4 s,
        // so a response streaming in a window you are looking at is followed without clicking it.
        if pollTick % 4 == 0 {
            for pid in Self.pidsVisibleOnScreen() where pid != front && appInfo[pid] != nil { requestScan(pid) }
        }
        if let hot = hotPid, Date() < hotUntil, hot != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            requestScan(hot)  // keep following a response that is still streaming in a background app
        }
    }

    /// Owners of normal windows on the current Space (no window titles or contents are read).
    nonisolated static func pidsVisibleOnScreen() -> Set<pid_t> {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var out = Set<pid_t>()
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String] as? [String: Double], (b["Width"] ?? 0) > 200, (b["Height"] ?? 0) > 150,
               let pid = w[kCGWindowOwnerPID as String] as? Int {
                out.insert(pid_t(pid))
            }
        }
        return out
    }

    public func requestScan(_ pid: pid_t) {
        guard enabled, let info = appInfo[pid], pendingScan[pid] != true else { return }
        pendingScan[pid] = true
        let profiles = self.profiles
        scanQueue.async { [weak self] in
            guard let self else { return }
            let t0 = CFAbsoluteTimeGetCurrent()
            let snap = self.scan(pid: pid, bundleID: info.bundleID, appName: info.name, profiles: profiles)
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            DispatchQueue.main.async {
                self.pendingScan[pid] = false
                self.lastScanMs = ms
                guard let snap else { return }
                self.onSnapshot?(snap)
            }
        }
    }

    /// Marks an app as having a live response so it keeps being polled in the background.
    public func markHot(_ bundleID: String) {
        if let pid = appInfo.first(where: { $0.value.bundleID == bundleID })?.key {
            hotPid = pid
            hotUntil = Date().addingTimeInterval(30)
        }
    }

    // MARK: scanning (scanQueue)

    nonisolated private func profileFor(bundleID: String, url: String, profiles: [SiteProfile]) -> SiteProfile? {
        if SiteProfiles.browsers[bundleID] != nil {
            guard let host = URL(string: url)?.host else { return nil }
            return profiles.first { $0.enabled && $0.matches(host: host) }
        }
        return profiles.first { $0.enabled && $0.bundleIDs.contains(bundleID) }
    }

    nonisolated private func scan(pid: pid_t, bundleID: String, appName: String, profiles: [SiteProfile]) -> ResponseSnapshot? {
        let app = AXElement.application(pid: pid)
        guard let focused = app.focusedWindow else { return nil }
        var win = focused
        // Browsers: if the focused window's visible tab is not an AI site, look at the visible tab of
        // other windows (only the URL is read for that check; no page text).
        if SiteProfiles.browsers[bundleID] != nil {
            let focusedHost = (cache[pid]?.windowKey == focused.hashKey ? cache[pid]?.webArea : ResponseLocator.findWebArea(in: focused))
                .flatMap { URL(string: $0.url)?.host } ?? ""
            if profiles.first(where: { $0.enabled && $0.matches(host: focusedHost) }) == nil {
                let others = (app.attribute(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXElement.init).prefix(6)
                if let cached = cache[pid], let w = others.first(where: { $0.hashKey == cached.windowKey }), cached.webArea?.role == "AXWebArea",
                   let h = URL(string: cached.webArea!.url)?.host, profiles.contains(where: { $0.enabled && $0.matches(host: h) }) {
                    win = w
                } else if let w = others.first(where: { w in
                    guard let h = ResponseLocator.findWebArea(in: w).flatMap({ URL(string: $0.url)?.host }) else { return false }
                    return profiles.contains { $0.enabled && $0.matches(host: h) }
                }) {
                    win = w
                }
            }
        }
        let winKey = win.hashKey
        var c = cache[pid]
        if c == nil || c!.windowKey != winKey {
            c = ScanCache(windowKey: winKey, webArea: nil, lastResponse: nil, responseIndex: -1, locatedAt: .distantPast)
        }
        // Web area (cached; re-found if it went away, e.g. tab switch or navigation)
        if c!.webArea == nil || c!.webArea!.role != "AXWebArea" {
            c!.webArea = ResponseLocator.findWebArea(in: win)
            c!.lastResponse = nil
            c!.conversationRoot = nil
            c!.locatedAt = .distantPast
            if c!.webArea == nil, SiteProfiles.chromiumBased.contains(bundleID) {
                let misses = (webAreaMisses[pid] ?? 0) + 1
                webAreaMisses[pid] = misses
                if misses == 6 { enableWebAccessibility(pid, enhanced: true) }
            }
        }
        let isBrowser = SiteProfiles.browsers[bundleID] != nil
        let url = c!.webArea?.url ?? ""
        guard let profile = profileFor(bundleID: bundleID, url: url, profiles: profiles) else {
            cache[pid] = c
            return nil   // browser tab on a non-AI site: read nothing
        }
        if isBrowser && c!.webArea == nil { cache[pid] = c; return nil }
        let root: AXElement = c!.webArea ?? win  // native apps without a web view: search the window

        // Full locate at most once a second; otherwise re-read the cached latest response.
        let stale = Date().timeIntervalSince(c!.locatedAt) > (c!.growthMode ? 5.0 : 1.0) || (!c!.growthMode && (c!.lastResponse == nil || c!.lastResponse!.role.isEmpty))
        if stale {
            let rs = ResponseLocator.responses(in: root, profile: profile)
            c!.lastResponse = rs.last
            c!.responseIndex = rs.count - 1
            c!.locatedAt = Date()
            c!.growthMode = rs.isEmpty && (SiteProfiles.chromiumBased.contains(bundleID) || c!.webArea == nil)
        }
        let key = "\(pid)-\(winKey)"
        let src = TextSource(app: isBrowser ? "\(appName) – \(profile.name)" : appName, bundleID: bundleID, title: win.title, url: isBrowser ? url : "")
        if c!.growthMode {
            if c!.conversationRoot == nil || c!.conversationRoot!.role.isEmpty {
                c!.conversationRoot = ResponseLocator.conversationRoot(in: root)
            }
            // Whole-conversation reads are costly in big Electron trees: keep them under ~20% of a core.
            let now = Date()
            if now.timeIntervalSince(c!.growthScanAt) < max(0.3, c!.growthScanCost * 5) { cache[pid] = c; return nil }
            let t0 = CFAbsoluteTimeGetCurrent()
            let pbs = ResponseLocator.conversationBlocks(in: c!.conversationRoot!)
            c!.growthScanAt = now
            c!.growthScanCost = CFAbsoluteTimeGetCurrent() - t0
            cache[pid] = c
            let det = growth[key] ?? GrowthDetector()
            growth[key] = det
            guard let out = det.ingest(pbs) else { return nil }
            return ResponseSnapshot(sourceKey: key + "-g", responseIndex: out.responseIndex, blocks: out.blocks, source: src,
                                    observedGrowing: true)
        }
        cache[pid] = c
        guard let resp = c!.lastResponse else { return nil }
        let blocks = ResponseLocator.blocks(from: resp)
        return ResponseSnapshot(sourceKey: key, responseIndex: c!.responseIndex, blocks: blocks, source: src)
    }

    // MARK: diagnostics

    /// Writes the structure (roles, subroles, DOM classes; no text unless `includeText`) of the frontmost
    /// window of `bundleID` for tuning site profiles. Returns the file URL.
    nonisolated public static func dumpStructure(bundleID: String, includeText: Bool, to dir: URL) -> URL? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
        let pid = app.processIdentifier
        let appEl = AXElement.application(pid: pid)
        var mode = "none"
        if SiteProfiles.chromiumBased.contains(bundleID) {
            let r = AXUIElementSetAttributeValue(appEl.ref, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            mode = "manual(\(r.rawValue))"
            for _ in 0..<6 {
                Thread.sleep(forTimeInterval: 0.5)
                if let w = appEl.focusedWindow, ResponseLocator.findWebArea(in: w) != nil { break }
            }
            if let w = appEl.focusedWindow, ResponseLocator.findWebArea(in: w) == nil {
                let r2 = AXUIElementSetAttributeValue(appEl.ref, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                mode += "+enhanced(\(r2.rawValue))"
                Thread.sleep(forTimeInterval: 2.0)
            }
        }
        let wins = (appEl.attribute(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXElement.init)
        if SiteProfiles.chromiumBased.contains(bundleID), !wins.contains(where: { ResponseLocator.findWebArea(in: $0) != nil }) {
            for _ in 0..<16 {
                Thread.sleep(forTimeInterval: 0.5)
                if wins.contains(where: { ResponseLocator.findWebArea(in: $0) != nil }) { break }
            }
        }
        guard let win = wins.first(where: { ResponseLocator.findWebArea(in: $0) != nil }) ?? appEl.focusedWindow else { return nil }
        var lines: [String] = ["# \(bundleID) trusted=\(AXIsProcessTrusted()) mode=\(mode) windows=\(wins.count) titles=\(wins.map { $0.title.count }) \(Date())"]
        // Text is only ever written for allow-listed AI/test hosts; other pages get structure only.
        var includeText = includeText
        if includeText, SiteProfiles.browsers[bundleID] != nil {
            let host = ResponseLocator.findWebArea(in: win).flatMap { URL(string: $0.url)?.host } ?? ""
            if !SiteProfiles.builtIn.contains(where: { $0.matches(host: host) }) {
                includeText = false
                lines.append("# text omitted: front tab is not an allow-listed AI site")
            }
        }
        var count = 0
        func walk(_ n: AXElement, _ d: Int) {
            guard count < 8000, d < 60 else { return }
            count += 1
            var l = String(repeating: "  ", count: d) + n.role
            let sr = n.subrole; if !sr.isEmpty { l += " [\(sr)]" }
            let cl = n.classList; if !cl.isEmpty { l += " ." + cl.joined(separator: ".") }
            if n.role == "AXWebArea" { l += includeText ? " url=\(URL(string: n.url)?.host ?? "?")" : "" }
            if includeText {
                let v = n.stringValue; if !v.isEmpty { l += " \"\(v.prefix(60))\"" }
                let ds = n.axDescription; if !ds.isEmpty { l += " desc=\"\(ds.prefix(40))\"" }
            } else if n.role == "AXStaticText" {
                l += " (\(n.stringValue.count) chars)"
            }
            lines.append(l)
            for ch in n.children { walk(ch, d + 1) }
        }
        walk(win, 0)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("ax-\(bundleID).txt")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

extension CaptureService {
    /// Diagnostics: runs the real locator on every window of `bundleID` and reports what it finds.
    /// Hosts and text are reported only for allow-listed AI/test sites; other pages show as "other".
    nonisolated public static func probe(bundleID: String, profiles: [SiteProfile]) -> String {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return "\(bundleID) not running" }
        let pid = app.processIdentifier
        let appEl = AXElement.application(pid: pid)
        if SiteProfiles.chromiumBased.contains(bundleID) {
            AXUIElementSetAttributeValue(appEl.ref, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            Thread.sleep(forTimeInterval: 2)
        }
        var out = ["probe \(bundleID) trusted=\(AXIsProcessTrusted())"]
        let wins = (appEl.attribute(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXElement.init)
        let focusedKey = appEl.focusedWindow?.hashKey
        out.append("windows=\(wins.count) focused=\(focusedKey.map(String.init) ?? "nil") appChildren=\(appEl.children.map(\.role))")
        for (i, w) in wins.enumerated() {
            let wa = ResponseLocator.findWebArea(in: w)
            if let wa {
                var names: CFArray?
                func attrs(_ e: AXElement) -> [String] {
                    AXUIElementCopyAttributeNames(e.ref, &names)
                    return (names as? [String]) ?? []
                }
                out.append("webArea attrs=\(attrs(wa))")
                if let g = wa.children.first(where: { $0.role == "AXGroup" }) {
                    out.append("group attrs=\(attrs(g))")
                    out.append("group classList=\(g.classList) domId=\(g.domIdentifier) roleDesc=\(g.attribute(kAXRoleDescriptionAttribute) as? String ?? "")")
                }
            }
            let host = wa.flatMap { URL(string: $0.url)?.host } ?? ""
            let profile = SiteProfiles.browsers[bundleID] != nil
                ? profiles.first { $0.matches(host: host) }
                : profiles.first { $0.bundleIDs.contains(bundleID) }
            if let wa, profile != nil {
                _ = ResponseLocator.responses(in: wa, profile: profile!)  // first pass may upgrade the AX mode
                Thread.sleep(forTimeInterval: 3)
            }
            var line = "win\(i) focused=\(w.hashKey == focusedKey) webArea=\(wa != nil) host=\(profile != nil ? host : "other") profile=\(profile?.id ?? "-")"
            if let p = profile {
                let rs = ResponseLocator.responses(in: wa ?? w, profile: p)
                line += " responses=\(rs.count)"
                if let last = rs.last {
                    let b = ResponseLocator.blocks(from: last)
                    line += " blocks=\(b.map { "\($0.kind.rawValue):\($0.text.count)" })"
                    if p.id == "local-test" { line += " text=\(b.map(\.text))" }
                }
                let conv = ResponseLocator.conversationRoot(in: wa ?? w)
                let pbs = ResponseLocator.conversationBlocks(in: conv)
                line += " convRoot=\(conv.role)/\(conv.subrole) convBlocks=\(pbs.count)"
                if p.id == "local-test" { line += " conv=\(pbs.map { "\($0.path):\($0.block.text.prefix(30))" })" }
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }
}

extension CaptureService {
    /// Diagnostics: samples the conversation area of `bundleID`'s focused window every 0.35 s and
    /// records block kinds, lengths and paths (never text) plus the growth detector's output.
    nonisolated public static func record(bundleID: String, seconds: Double) -> String {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return "not running" }
        let appEl = AXElement.application(pid: app.processIdentifier)
        AXUIElementSetAttributeValue(appEl.ref, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 1)
        let det = GrowthDetector()
        var out: [String] = []
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let t0 = CFAbsoluteTimeGetCurrent()
            guard let w = appEl.focusedWindow, let wa = ResponseLocator.findWebArea(in: w) else { out.append("no window"); Thread.sleep(forTimeInterval: 0.35); continue }
            let pbs = ResponseLocator.conversationBlocks(in: ResponseLocator.conversationRoot(in: wa))
            let o = det.ingest(pbs)
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            let tail = pbs.suffix(5).map { "\($0.block.kind.rawValue.prefix(1))\($0.block.text.count)@\($0.path.map(String.init).joined(separator: "."))" }
            out.append(String(format: "%.0fms n=%d out=%@ tail=%@", ms, pbs.count,
                              o.map { "#\($0.responseIndex):\($0.blocks.count)b/\($0.blocks.reduce(0) { $0 + $1.text.count })c" } ?? "-",
                              tail.joined(separator: " ")))
            Thread.sleep(forTimeInterval: 0.35)
        }
        return out.joined(separator: "\n")
    }
}
