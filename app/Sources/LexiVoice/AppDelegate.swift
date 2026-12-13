import AppKit
import Carbon.HIToolbox
import Combine
import LexiVoiceCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = AppModel()
    let panelState = PanelState()
    let hotkeys = HotKeyCenter()
    var statusItem: NSStatusItem!
    var panel: NSPanel?
    var vocabWindow: NSWindow?
    var settingsWindow: NSWindow?
    var guideWindow: NSWindow?
    var debugLog: DebugLog?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--debug-log") || ProcessInfo.processInfo.environment["LEXIVOICE_DEBUG_LOG"] == "1" {
            debugLog = DebugLog(model: model)
        }
        setupStatusItem()
        model.showPanel = { [weak self] in self?.showPanel(activate: false) }
        registerHotkeys()
        if let i = CommandLine.arguments.firstIndex(of: "--render-guide"), i + 1 < CommandLine.arguments.count {
            renderGuide(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            exit(0)
        }
        model.start()
        let automated = CommandLine.arguments.contains("--self-test") || CommandLine.arguments.contains("--headless")
        if !automated {
            let firstLaunch = !UserDefaults.standard.bool(forKey: "guideShown")
            UserDefaults.standard.set(true, forKey: "guideShown")
            // The guide opens on first launch, and whenever a permission is still missing.
            if firstLaunch || !AXPermission.isTrusted { showGuide() }
            if !AXPermission.isTrusted { openAccessibilitySettings() }
        }
        // Once the switch is turned on, bring the guide back so the user sees the green check.
        model.capture.$trusted.dropFirst().filter { $0 }.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, let w = self.guideWindow, w.isVisible else { return }
                NSApp.activate(ignoringOtherApps: true)
                w.makeKeyAndOrderFront(nil)
                self.model.flash("Accessibility access is on")
            }
        }.store(in: &bag)
        if CommandLine.arguments.contains("--show-player") { showPanel(activate: true) }
        if CommandLine.arguments.contains("--self-test") {
            if debugLog == nil { debugLog = DebugLog(model: model) }
            SelfTest.run(self)
        }
        model.player.$state.sink { [weak self] _ in DispatchQueue.main.async { self?.updateStatusIcon() } }.store(in: &bag)
        model.settings.$enabled.sink { [weak self] _ in DispatchQueue.main.async { self?.updateStatusIcon() } }.store(in: &bag)
    }

    func applicationWillTerminate(_ n: Notification) {
        model.server.stop()
    }

    /// `lexivoice://speak?text=allocate`: the Safari extension's "Listen with LexiVoice" menu item.
    /// It reads the text even when capture is switched off, since the user asked for it.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme == "lexivoice", url.host() == "speak",
                  let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                      .queryItems?.first(where: { $0.name == "text" })?.value?
                      .trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            model.speakTerm(String(text.prefix(2000)))
        }
    }

    // MARK: status item

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "LexiVoice")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func updateStatusIcon() {
        let name: String
        switch model.player.state {
        case .playing, .loading: name = "waveform.circle.fill"
        case .waiting: name = "ellipsis.circle"
        default: name = model.settings.enabled ? "waveform.circle" : "speaker.slash.circle"
        }
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "LexiVoice")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let st = model.settings
        let p = model.player
        func item(_ t: String, _ key: String = "", on: Bool? = nil, enabled: Bool = true, _ action: @escaping () -> Void) -> NSMenuItem {
            let i = ClosureMenuItem(title: t, action: action)
            i.keyEquivalent = key
            if let on { i.state = on ? .on : .off }
            i.isEnabled = enabled
            return i
        }
        func header(_ t: String) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
            i.isEnabled = false
            return i
        }

        menu.addItem(item(st.enabled ? "LexiVoice On  ⌃⌥A" : "LexiVoice Off  ⌃⌥A", on: st.enabled) { [weak self] in self?.toggleEnabled() })
        menu.addItem(header(model.server.statusText))
        if case .failed = model.server.status {
            menu.addItem(item("Retry Setup / Restart Engine") { [weak self] in self?.model.server.restart() })
        }
        if !model.capture.trusted {
            menu.addItem(item("Grant Accessibility Access…") { [weak self] in self?.openAccessibilitySettings() })
        }
        menu.addItem(.separator())
        menu.addItem(item("Auto-read AI Responses", on: st.autoPlay, enabled: st.enabled) { st.autoPlay.toggle() })
        menu.addItem(item("Read Selected Text (drag)", on: st.readOnDrag, enabled: st.enabled) { st.readOnDrag.toggle() })
        let langItem = NSMenuItem(title: "Spoken Languages", action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        for lang in SpeechLanguage.allCases {
            langMenu.addItem(item(lang.displayName, on: st.spokenLanguages.contains(lang)) { st.toggle(lang) })
        }
        langItem.submenu = langMenu
        langItem.isEnabled = st.enabled
        menu.addItem(langItem)
        menu.addItem(.separator())
        menu.addItem(item(p.state == .playing ? "Pause  ⌃⌥Space" : "Play  ⌃⌥Space") { p.togglePlayPause() })
        menu.addItem(item("Stop  ⌃⌥.") { p.stop() })

        let speedItem = NSMenuItem(title: String(format: "Speed  %.2g×", st.speed), action: nil, keyEquivalent: "")
        let speedMenu = NSMenu()
        for v in Self.speeds {
            speedMenu.addItem(item(String(format: "%.2g×", v), on: abs(v - st.speed) < 0.001) { st.speed = v })
        }
        speedItem.submenu = speedMenu
        menu.addItem(speedItem)

        let voiceItem = NSMenuItem(title: "Voice  " + currentVoiceName, action: nil, keyEquivalent: "")
        let voiceMenu = NSMenu()
        for e in model.server.engines where e.id != "kokoro-onnx" {
            let english = e.voices.filter { $0.language != .japanese }
            guard !english.isEmpty else { continue }
            voiceMenu.addItem(header(e.label + (e.status == "error" ? " — unavailable" : "")))
            for v in english {
                let g = v.gender == "male" ? " ♂" : v.gender == "female" ? " ♀" : ""
                voiceMenu.addItem(item("\(v.name) · \(v.accent)\(g)", on: st.engine == e.id && st.voice == v.id) { [weak self] in
                    self?.model.setVoice(VoiceSelection(engine: e.id, voice: v.id))
                })
            }
        }
        if model.server.engines.isEmpty { voiceMenu.addItem(header("Speech engine is starting…")) }
        voiceMenu.addItem(.separator())
        voiceMenu.addItem(header("macOS voices (always offline)"))
        for v in model.systemVoices.prefix(12) {
            voiceMenu.addItem(item("\(v.name) · \(v.accent) · \(v.note)", on: st.engine == "system" && st.voice == v.id) { [weak self] in
                self?.model.setVoice(VoiceSelection(engine: "system", voice: v.id))
            })
        }
        voiceItem.submenu = voiceMenu
        menu.addItem(voiceItem)

        let jaItem = NSMenuItem(title: "Japanese Voice  " + currentJapaneseVoiceName, action: nil, keyEquivalent: "")
        let jaMenu = NSMenu()
        let jaVoices = model.japaneseVoices
        for (e, v) in jaVoices {
            let g = v.gender == "male" ? " ♂" : v.gender == "female" ? " ♀" : ""
            let sel = VoiceSelection(engine: e.id, voice: v.id, language: .japanese)
            jaMenu.addItem(item("\(v.name)\(g)" + (e.status == "error" ? " — unavailable" : ""), on: st.japaneseVoice == sel) { [weak self] in
                self?.model.setJapaneseVoice(sel)
            })
        }
        if jaVoices.isEmpty {
            jaMenu.addItem(header(model.server.engines.isEmpty ? "Speech engine is starting…" : "No Japanese voice installed"))
        }
        if let t = model.server.narratorInstallText {
            jaMenu.addItem(.separator())
            jaMenu.addItem(header(t))
        } else if model.server.status == .ready, !model.server.japaneseNarratorInstalled {
            jaMenu.addItem(.separator())
            jaMenu.addItem(item("Install Japanese Narrator Voices… (about 3 GB)") { [weak self] in self?.confirmInstallJapaneseNarrator() })
        }
        jaItem.submenu = jaMenu
        menu.addItem(jaItem)

        menu.addItem(.separator())
        menu.addItem(item("Read Selection  ⌃⌥E") { [weak self] in self?.model.readSelectionFromAnywhere() })
        menu.addItem(item("Read Clipboard") { [weak self] in self?.model.readClipboard() })
        menu.addItem(item("Save Selected Word  ⌃⌥S") { [weak self] in self?.saveSelectionHotkey() })
        menu.addItem(.separator())
        menu.addItem(item((panel?.isVisible == true ? "Hide" : "Show") + " Player  ⌘;") { [weak self] in self?.togglePanel() })
        menu.addItem(item("Vocabulary…") { [weak self] in self?.showVocabulary() })
        menu.addItem(item("Settings…", ",") { [weak self] in self?.showSettings() })
        menu.addItem(item("How to Use LexiVoice…") { [weak self] in self?.showGuide() })
        menu.addItem(.separator())
        menu.addItem(item("Quit LexiVoice", "q") { NSApp.terminate(nil) })
    }

    static let speeds: [Double] = [0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.35, 1.5]

    var currentVoiceName: String {
        let st = model.settings
        if st.engine == "system" { return model.systemVoices.first { $0.id == st.voice }?.name ?? "macOS" }
        return model.server.engines.first { $0.id == st.engine }?.voices.first { $0.id == st.voice }?.name ?? st.voice
    }

    var currentJapaneseVoiceName: String {
        let j = model.settings.japaneseVoice
        return model.japaneseVoices.first { $0.engine.id == j.engine && $0.voice.id == j.voice }?.voice.name ?? j.voice
    }

    func confirmInstallJapaneseNarrator() {
        let a = NSAlert()
        a.messageText = "Install Japanese narrator voices?"
        a.informativeText = "Downloads two Japanese narrator voices (female and male, Qwen3-TTS), about 3 GB. "
            + "It needs the internet once and runs in the background; reading continues meanwhile. "
            + "The speech engine restarts when it is done."
        a.addButton(withTitle: "Install")
        a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { model.installJapaneseNarrator() }
    }

    func toggleEnabled() {
        model.settings.enabled.toggle()
        model.flash(model.settings.enabled ? "LexiVoice on" : "LexiVoice off")
        updateStatusIcon()
    }

    // MARK: windows

    func showPanel(activate: Bool) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
            p.title = "LexiVoice"
            p.titlebarAppearsTransparent = true
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: PlayerView(
                model: model, player: model.player, server: model.server, settings: model.settings,
                capture: model.capture, panel: panelState,
                openVocabulary: { [weak self] in self?.showVocabulary() },
                openSettings: { [weak self] in self?.showSettings() }))
            p.setFrameAutosaveName("LexiVoicePlayer")
            if !p.setFrameUsingName("LexiVoicePlayer"), let screen = NSScreen.main {
                let f = screen.visibleFrame
                p.setFrameOrigin(NSPoint(x: f.maxX - 480, y: f.minY + 40))
            }
            panel = p
        }
        if activate { NSApp.activate(ignoringOtherApps: true); panel?.makeKeyAndOrderFront(nil) } else { panel?.orderFront(nil) }
    }

    func togglePanel() {
        if let p = panel, p.isVisible { p.orderOut(nil) } else { showPanel(activate: true) }
    }

    func showVocabulary() {
        if vocabWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "LexiVoice Vocabulary"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: VocabularyView(model: model))
            w.setFrameAutosaveName("LexiVoiceVocabulary")
            w.center()
            vocabWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        vocabWindow?.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 460), styleMask: [.titled, .closable],
                             backing: .buffered, defer: false)
            w.title = "LexiVoice Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(model: model, settings: model.settings, server: model.server,
                                                                 capture: model.capture, shortcuts: shortcutList))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Registers LexiVoice in the Accessibility list (system prompt) and opens that settings page directly,
    /// so the user only has to turn the switch on. The grant itself is always the user's.
    func openAccessibilitySettings() {
        AXPermission.request()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { AXPermission.openSettings() }
    }

    func showGuide() {
        if guideWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 660), styleMask: [.titled, .closable],
                             backing: .buffered, defer: false)
            w.title = "How to Use LexiVoice"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: guideView(close: { [weak w] in w?.close() }))
            w.center()
            guideWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        guideWindow?.makeKeyAndOrderFront(nil)
    }

    private func guideView(close: @escaping () -> Void) -> GuideView {
        GuideView(model: model, server: model.server, capture: model.capture, shortcuts: shortcutList, close: close)
    }

    /// `--render-guide <file.png>`: draws the guide offscreen (the window is never shown) for checks and docs.
    func renderGuide(to url: URL) {
        let view = NSHostingView(rootView: guideView(close: {}))
        let w = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 540, height: 660), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.contentView = view
        w.backgroundColor = .windowBackgroundColor
        w.ignoresMouseEvents = true
        // Far outside every display, so it is drawn but never visible.
        w.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        w.orderFrontRegardless()
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        w.displayIfNeeded()
        defer { w.orderOut(nil) }
        // SwiftUI draws into layers, which cacheDisplay misses, so render the layer tree instead.
        let scale: CGFloat = 2
        guard let layer = view.layer,
              let ctx = CGContext(data: nil, width: Int(view.bounds.width * scale), height: Int(view.bounds.height * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.translateBy(x: 0, y: view.bounds.height * scale)
        ctx.scaleBy(x: scale, y: -scale)   // the hosting view's layers are flipped
        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.fill(view.bounds)
        layer.render(in: ctx)
        guard let img = ctx.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
    }

    // MARK: hotkeys

    var shortcutList: [(String, String)] = []

    func saveSelectionHotkey() {
        let panelSel: (text: String, context: String)? = (panel?.isKeyWindow == true && !panelState.selection.isEmpty)
            ? (panelState.selection, panelState.selectionContext) : nil
        model.saveSelectionFromAnywhere(panelSelection: panelSel)
    }

    func registerHotkeys() {
        let m = HotKeyCenter.ctrlOpt
        let p = model.player
        let list: [HotKeyCenter.Binding] = [
            .init(id: 1, keyCode: UInt32(kVK_Space), modifiers: m, label: "Play / Pause", display: "⌃⌥Space") { p.togglePlayPause() },
            .init(id: 2, keyCode: UInt32(kVK_RightArrow), modifiers: m, label: "Next sentence", display: "⌃⌥→") { p.next() },
            .init(id: 3, keyCode: UInt32(kVK_LeftArrow), modifiers: m, label: "Previous sentence", display: "⌃⌥←") { p.previous() },
            .init(id: 4, keyCode: UInt32(kVK_ANSI_R), modifiers: m, label: "Repeat sentence", display: "⌃⌥R") { p.repeatCurrent() },
            .init(id: 5, keyCode: UInt32(kVK_ANSI_Period), modifiers: m, label: "Stop", display: "⌃⌥.") { p.stop() },
            .init(id: 6, keyCode: UInt32(kVK_ANSI_S), modifiers: m, label: "Save selected word", display: "⌃⌥S") { [weak self] in self?.saveSelectionHotkey() },
            .init(id: 7, keyCode: UInt32(kVK_ANSI_A), modifiers: m, label: "Turn LexiVoice on / off", display: "⌃⌥A") { [weak self] in
                self?.toggleEnabled()
            },
            .init(id: 8, keyCode: UInt32(kVK_ANSI_E), modifiers: m, label: "Read selection", display: "⌃⌥E") { [weak self] in self?.model.readSelectionFromAnywhere() },
            .init(id: 9, keyCode: UInt32(kVK_ANSI_P), modifiers: m, label: "Show / hide player", display: "⌃⌥P") { [weak self] in self?.togglePanel() },
            .init(id: 10, keyCode: UInt32(kVK_ANSI_L), modifiers: m, label: "Jump to latest response", display: "⌃⌥L") { p.jumpToLatest() },
            // Main open/close shortcut, like a quick-note app: opens the player in front with focus, closes it on the next press.
            .init(id: 11, keyCode: UInt32(kVK_ANSI_Semicolon), modifiers: UInt32(cmdKey), label: "Show / hide player", display: "⌘;") { [weak self] in
                self?.togglePanel()
            },
        ]
        hotkeys.register(list)
        shortcutList = list.map { ($0.label, $0.display + (hotkeys.failed.contains($0.display) ? " (in use by another app)" : "")) }
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let closure: () -> Void
    init(title: String, action: @escaping () -> Void) {
        closure = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { closure() }
}

/// Opt-in debug event log (`--debug-log`) used for end-to-end verification. Contains sentence text,
/// so it is never enabled by default.
@MainActor
final class DebugLog {
    let url: URL
    private var bag = Set<AnyCancellable>()
    private let fh: FileHandle?

    init(model: AppModel) {
        url = ServerProcess.logURL.deletingLastPathComponent().appendingPathComponent("debug-events.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        fh = FileHandle(forWritingAtPath: url.path)
        let p = model.player
        p.$state.removeDuplicates().sink { [weak self] s in self?.write("state \(s.rawValue)") }.store(in: &bag)
        p.$currentIndex.removeDuplicates().sink { [weak self, weak p] i in
            guard let i, let p, i < p.sentences.count else { return }
            let s = p.sentences[i]
            let v = s.spoken.isEmpty ? "silent" : (p.voice(for: s).map { "\(s.language?.rawValue ?? "-") \($0.storageKey)" } ?? "silent")
            self?.write("sentence \(i) [\(v)]: \(s.display)")
        }.store(in: &bag)
        p.$sentences.map(\.count).removeDuplicates().sink { [weak self] c in self?.write("sentences count=\(c)") }.store(in: &bag)
        p.$source.sink { [weak self] s in if let s { self?.write("source \(s.app) | \(s.title) | \(s.url)") } }.store(in: &bag)
        p.$lastMessage.sink { [weak self] m in if let m { self?.write("message \(m)") } }.store(in: &bag)
        model.server.$status.sink { [weak self] s in self?.write("server \(s)") }.store(in: &bag)
        model.capture.$statusLine.sink { [weak self] s in self?.write("capture \(s)") }.store(in: &bag)
        p.$currentWordIndex.compactMap { $0 }.removeDuplicates().sink { [weak self, weak p] w in
            guard let p, w < p.currentWords.count else { return }
            self?.write("word \(w) \(p.currentWords[w].text)")
        }.store(in: &bag)
        let cap = model.capture
        Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.write(String(format: "scanMs %.1f", cap.lastScanMs))
        }.store(in: &bag)
    }

    func write(_ s: String) {
        let line = "\(String(format: "%.3f", Date().timeIntervalSince1970)) \(s)\n"
        fh?.seekToEndOfFile()
        fh?.write(Data(line.utf8))
    }
}
