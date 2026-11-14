import AppKit
import ApplicationServices
import LexiVoiceCore

// Diagnostics mode: `open -a LexiVoice --args --dump-ax <bundle-id> [--with-text]`
// Writes the AX structure of that app's front window and exits (runs as LexiVoice so its
// Accessibility permission applies).
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--dump-ax"), i + 1 < args.count {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LexiVoice/diagnostics")
    let url = CaptureService.dumpStructure(bundleID: args[i + 1], includeText: args.contains("--with-text"), to: dir)
    print(url?.path ?? "dump failed (trusted=\(AXPermission.isTrusted))")
    exit(url == nil ? 1 : 0)
}

if let i = args.firstIndex(of: "--probe"), i + 1 < args.count {
    var profiles = SiteProfiles.builtIn
    for k in profiles.indices { profiles[k].enabled = true }
    let r = CaptureService.probe(bundleID: args[i + 1], profiles: profiles)
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LexiVoice/diagnostics")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? r.write(to: dir.appendingPathComponent("probe-\(args[i + 1]).txt"), atomically: true, encoding: .utf8)
    exit(0)
}

if let i = args.firstIndex(of: "--record"), i + 1 < args.count {
    let secs = args.firstIndex(of: "--seconds").flatMap { Double(args[$0 + 1]) } ?? 20
    let r = CaptureService.record(bundleID: args[i + 1], seconds: secs)
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LexiVoice/diagnostics")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? r.write(to: dir.appendingPathComponent("record-\(args[i + 1]).txt"), atomically: true, encoding: .utf8)
    exit(0)
}

if let i = args.firstIndex(of: "--read-selection"), i + 1 < args.count {
    let pid = NSRunningApplication.runningApplications(withBundleIdentifier: args[i + 1]).first?.processIdentifier ?? 0
    // Optional: `--set-range loc,len` selects text in the app's first text area via accessibility (no UI input).
    if pid > 0, let j = args.firstIndex(of: "--set-range"), j + 1 < args.count {
        let parts = args[j + 1].split(separator: ",").compactMap { Int($0) }
        var queue = [AXElement.application(pid: pid)]
        var area: AXElement?
        while !queue.isEmpty, area == nil {
            let n = queue.removeFirst()
            if n.role == "AXTextArea" { area = n } else { queue.append(contentsOf: n.children) }
        }
        if let area, parts.count == 2 {
            var r = CFRange(location: parts[0], length: parts[1])
            if let v = AXValueCreate(.cfRange, &r) {
                AXUIElementSetAttributeValue(area.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(area.ref, kAXSelectedTextRangeAttribute as CFString, v)
            }
        }
        Thread.sleep(forTimeInterval: 0.3)
    }
    let t = pid > 0 ? SelectionReader.axSelection(pid: pid) : ""
    var trig = SelectionTrigger()
    let out = "selection=\(t.isEmpty ? "<none>" : t)\naccepted=\(trig.accept(t, bundleID: args[i + 1]) ?? "<rejected>")"
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LexiVoice/diagnostics")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? out.write(to: dir.appendingPathComponent("selection-\(args[i + 1]).txt"), atomically: true, encoding: .utf8)
    exit(0)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
