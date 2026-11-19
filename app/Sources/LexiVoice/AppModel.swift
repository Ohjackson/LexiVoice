import AppKit
import Combine
import LexiVoiceCore
import os

private let log = Logger(subsystem: "app.lexivoice", category: "app")

/// Wires capture → tracker → playback, owns the vocabulary store and the TTS server.
@MainActor
final class AppModel: ObservableObject {
    let settings = AppSettings()
    let server = ServerProcess()
    let capture = CaptureService()
    let tracker = ResponseTracker()
    let synth = FallbackSynthesizer(server: nil)
    let player: PlaybackController
    let dragReader = DragReader()
    let vocab: VocabularyStore?
    let vocabError: String?

    @Published var toast: String?
    @Published var vocabRevision = 0
    @Published var systemVoices: [VoiceInfo] = SystemSpeechSynthesizer.englishVoices()

    var showPanel: (() -> Void)?
    private var bag = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?

    init() {
        player = PlaybackController(synth: synth, output: AVAudioOutput())
        do {
            vocab = try VocabularyStore()
            vocabError = nil
        } catch {
            vocab = nil
            vocabError = error.localizedDescription
        }
        applySettings()

        synth.onFallback = { [weak self] msg in
            Task { @MainActor in self?.flash(msg) }
        }
        server.onClientChange = { [weak self] c in self?.synth.server = c }
        capture.onSnapshot = { [weak self] snap in self?.ingest(snap) }

        // persist & propagate settings changes
        settings.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &bag)
        // The Japanese voice list comes from the server; re-check availability when it changes.
        server.$engines.sink { [weak self] _ in
            DispatchQueue.main.async { self?.applySettings() }
        }.store(in: &bag)
        player.$autoPlay.dropFirst().sink { [weak self] v in
            guard let s = self?.settings, s.enabled, s.autoPlay != v else { return }
            s.autoPlay = v
        }.store(in: &bag)
    }

    func start() {
        server.engine = settings.engine.hasPrefix("kokoro") ? "kokoro" : settings.engine
        server.offline = settings.offlineMode
        server.start()
        capture.start()
        dragReader.isEnabled = { [weak self] in
            guard let s = self?.settings else { return false }
            return s.enabled && s.readOnDrag
        }
        dragReader.onSelection = { [weak self] text, sel in
            guard let self else { return }
            let langs = self.settings.spokenLanguages
            if !LanguageGate.contains(text, anyOf: langs) {
                let names = SpeechLanguage.allCases.filter(langs.contains).map(\.displayName).joined(separator: " or ")
                self.flash(names.isEmpty ? "No spoken language is turned on — not read" : "Not \(names) — not read")
                return
            }
            self.player.loadText(text, source: sel.source, options: self.settings.segmenterOptions)
            if self.settings.showPanelOnAutoPlay { self.showPanel?() }
        }
        dragReader.start()
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.player.pause() }
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.player.pause() }
        }
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.player.pause() }  // fast user switching
        }
    }

    func applySettings() {
        player.autoPlay = settings.enabled && settings.autoPlay
        if capture.enabled != settings.enabled {
            capture.enabled = settings.enabled
            if !settings.enabled { player.stop() }
        }
        if player.speed != settings.speed { player.speed = settings.speed }
        let v = settings.englishVoice
        if player.voice != v { player.voice = v }
        let ja = availableJapaneseVoice
        if player.japaneseVoice != ja { player.japaneseVoice = ja }
        player.stopAfterReplay = settings.stopAfterReplay
        player.announcePlaceholders = settings.announcePlaceholders
        tracker.config.options = settings.segmenterOptions
        capture.profiles = settings.profiles
        let supported = Set(SiteProfiles.browsers.keys).union(SiteProfiles.builtIn.flatMap(\.bundleIDs))
        capture.enabledBundleIDs = supported.subtracting(settings.disabledApps)
        if let sys = systemVoices.first(where: { $0.accent == "en-US" }) { synth.systemVoiceID = sys.id }
    }

    private func ingest(_ snap: ResponseSnapshot) {
        let events = tracker.ingest(snap)
        for e in events {
            switch e {
            case .newResponse(_, _, _, let live) where live:
                capture.markHot(snap.source.bundleID)
                if settings.autoPlay && settings.showPanelOnAutoPlay { showPanel?() }
            case .becameLive:
                capture.markHot(snap.source.bundleID)
                if settings.autoPlay && settings.showPanelOnAutoPlay { showPanel?() }
            case .appended:
                capture.markHot(snap.source.bundleID)
            default: break
            }
            player.handle(e)
        }
    }

    // MARK: actions

    func flash(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func saveWord(_ term: String, context: String, source: TextSource?, notes: String = "") {
        guard let vocab else { flash("Vocabulary database unavailable: \(vocabError ?? "")"); return }
        do {
            let e = try vocab.save(term: term, context: context, source: source ?? .manual, notes: notes)
            vocabRevision += 1
            flash(e.timesSaved > 1 ? "Saved “\(e.term)” again (×\(e.timesSaved))" : "Saved “\(e.term)”")
        } catch {
            flash(error.localizedDescription)
        }
    }

    /// Hotkey: save the selection from the player transcript, or from whatever app is frontmost.
    func saveSelectionFromAnywhere(panelSelection: (text: String, context: String)?) {
        if let s = panelSelection, !s.text.isEmpty {
            saveWord(s.text, context: s.context, source: player.source)
            return
        }
        Task {
            guard let sel = await SelectionReader.current() else { flash("Select a word first, then press ⌃⌥S."); return }
            saveWord(sel.text, context: sel.context, source: sel.source)
        }
    }

    func readSelectionFromAnywhere() {
        Task {
            guard let sel = await SelectionReader.current() else { flash("Select text in any app, then press ⌃⌥E."); return }
            player.loadText(sel.text, source: sel.source, options: settings.segmenterOptions)
            showPanel?()
        }
    }

    func readClipboard() {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { flash("Clipboard has no text."); return }
        player.loadText(s, source: TextSource(app: "Clipboard"), options: settings.segmenterOptions)
        showPanel?()
    }

    func speakTerm(_ term: String) {
        player.loadText(term, source: TextSource(app: "Vocabulary"), options: settings.segmenterOptions)
    }

    /// Japanese voices the server offers (`lang == "ja"`), by engine.
    var japaneseVoices: [(engine: EngineInfo, voice: VoiceInfo)] {
        server.engines.filter { $0.id != "kokoro-onnx" }.flatMap { e in e.voices.filter { $0.language == .japanese }.map { (e, $0) } }
    }

    /// The chosen Japanese voice, or nil when the running server does not have it (those sentences stay silent).
    /// While the server is still starting the list is unknown, so the choice is kept and errors decide.
    var availableJapaneseVoice: VoiceSelection? {
        let want = settings.japaneseVoice
        guard server.status == .ready, !server.engines.isEmpty else { return want }
        return japaneseVoices.contains { $0.engine.id == want.engine && $0.voice.id == want.voice } ? want : nil
    }

    func setJapaneseVoice(_ v: VoiceSelection) {
        settings.japaneseVoice = v
        if let c = server.client {
            Task {
                flash("Loading Japanese voice…")
                _ = try? await c.synthesize("準備ができました。", voice: v, speed: 1)
                await server.refreshEngines()
                if let e = server.engines.first(where: { $0.id == v.engine }), e.status == "error" { flash("\(e.label) failed: \(e.error)") } else { flash("Japanese voice ready") }
            }
        }
    }

    func installJapaneseNarrator() {
        Task {
            do {
                try await server.installJapaneseNarrator()
                flash("Japanese narrator voices installed. Restarting the speech engine…")
            } catch {
                flash(error.localizedDescription)
            }
        }
    }

    func setVoice(_ v: VoiceSelection) {
        settings.engine = v.engine
        settings.voice = v.voice
        if v.engine != "system", let c = server.client {
            Task {
                flash("Loading \(v.engine) voice…")
                _ = try? await c.synthesize("Ready.", voice: v, speed: 1)
                await server.refreshEngines()
                if let e = server.engines.first(where: { $0.id == v.engine }), e.status == "error" { flash("\(e.label) failed: \(e.error)") } else { flash("Voice ready") }
            }
        }
    }
}
