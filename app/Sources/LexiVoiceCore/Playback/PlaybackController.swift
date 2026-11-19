import Combine
import Foundation

public enum PlaybackState: String, Sendable {
    case idle        // nothing loaded or finished
    case loading     // synthesising the sentence about to play
    case playing
    case paused
    case waiting     // reached the end of a response that is still streaming
}

/// Sentence queue with prefetching, cancellation, replay and word-position tracking.
///
/// Concurrency model: everything runs on the main actor. Every jump/stop bumps `generation`;
/// async synthesis results carrying an older generation are discarded, so rapid clicking never
/// plays stale audio or plays two sentences at once.
@MainActor
public final class PlaybackController: ObservableObject {
    @Published public private(set) var sentences: [Sentence] = []
    @Published public private(set) var currentIndex: Int?
    @Published public private(set) var currentWordIndex: Int?
    @Published public private(set) var currentWords: [WordTiming] = []
    @Published public private(set) var state: PlaybackState = .idle
    @Published public private(set) var source: TextSource?
    @Published public private(set) var responseLive = false
    @Published public private(set) var responseFinished = true
    @Published public var lastMessage: String?
    @Published public var autoPlay = true
    @Published public var speed: Double = 1.0
    /// Voice for English sentences (and code lines / placeholder cues).
    @Published public var voice: VoiceSelection = .default
    /// Voice for Japanese sentences. Nil when no Japanese voice is available: those sentences stay silent.
    @Published public var japaneseVoice: VoiceSelection? = .defaultJapanese {
        didSet { if oldValue != japaneseVoice { japaneseNoticeShown = false } }
    }
    /// Sentences left silent because their voice is missing or failed (indices into `sentences`).
    @Published public private(set) var silenced: Set<Int> = []
    /// When true, clicking a sentence plays only that sentence; otherwise playback continues.
    @Published public var stopAfterReplay = true
    /// Read placeholder sentences ("[code block]") aloud as a short cue.
    @Published public var announcePlaceholders = false

    public private(set) var responseID: UUID?
    public var prefetchAhead = 2
    public var audioCacheLimit = 48

    private let synth: SpeechSynthesizing
    private let output: AudioOutput
    private var generation = 0
    private var singleMode = false
    /// Paused in the middle of a sentence (resume continues the audio) vs. after it ended.
    private var pausedMidSentence = false
    private var wordTimer: Timer?
    private var japaneseNoticeShown = false

    private struct Key: Hashable { let text: String; let voice: VoiceSelection; let speed: Double }
    private var cache: [Key: SynthesizedAudio] = [:]
    private var cacheOrder: [Key] = []
    private var inflight: [Key: Task<SynthesizedAudio, Error>] = [:]

    /// Latest response observed from capture even if not displayed (e.g. while another is playing).
    private var latest: (id: UUID, source: TextSource, sentences: [Sentence], live: Bool, finished: Bool)?

    public init(synth: SpeechSynthesizing, output: AudioOutput) {
        self.synth = synth
        self.output = output
        output.onFinish = { [weak self] in self?.sentenceFinished() }
    }

    // MARK: - Loading content

    /// Feed tracker events from automatic capture.
    public func handle(_ event: TrackerEvent) {
        switch event {
        case let .newResponse(id, src, sents, live):
            latest = (id, src, sents, live, false)
            if live && autoPlay {
                show(id: id, source: src, sentences: sents, live: true, finished: false)
                play(from: 0)
            } else if live || state == .idle || state == .paused && responseFinished && currentIndex == nil {
                // live (auto-play off) or nothing in progress: show it without speaking
                if !isBusy { show(id: id, source: src, sentences: sents, live: live, finished: false) }
            }
        case let .becameLive(id):
            guard var l = latest, l.id == id else { return }
            l.live = true
            latest = l
            if autoPlay {
                show(id: id, source: l.source, sentences: l.sentences, live: true, finished: false)
                play(from: 0)
            } else if responseID == id {
                responseLive = true
            }
        case let .appended(id, sents):
            if latest?.id == id { latest!.sentences += sents }
            guard id == responseID else { return }
            let before = sentences.count
            sentences += sents
            // A long pause (e.g. "thinking") can make the tracker finalize early; growth re-opens it.
            let wasFinishedAtEnd = responseFinished && state == .idle && responseLive && autoPlay && currentIndex == before - 1
            responseFinished = false
            if state == .waiting || wasFinishedAtEnd { start((currentIndex ?? -1) + 1, keepWaitingIfEmpty: true) } else { prefetch() }
        case let .revised(id, from, sents):
            if latest?.id == id { latest!.sentences = sents }
            guard id == responseID else { return }
            sentences = sents
            silenced = silenced.filter { $0 < from }
            if let i = currentIndex, i >= from, state == .playing || state == .loading || state == .waiting {
                // The sentence being read changed (regenerate / edit): restart from the first changed one.
                start(min(from, max(0, sents.count - 1)), keepWaitingIfEmpty: true)
            } else if let i = currentIndex, i >= sents.count {
                currentIndex = sents.isEmpty ? nil : sents.count - 1
            }
        case let .finished(id):
            if latest?.id == id { latest!.finished = true }
            guard id == responseID else { return }
            responseFinished = true
            if state == .waiting {
                let n = (currentIndex ?? -1) + 1
                if n < sentences.count { start(n) } else { state = .idle; currentWordIndex = nil }
            }
        }
    }

    /// Load arbitrary text (selection, clipboard, demo) and optionally start speaking.
    public func loadText(_ text: String, source: TextSource, autoplay: Bool = true, options: SegmenterOptions = .init()) {
        let blocks = MarkdownBlocks.parse(text)
        let sents = SentenceSegmenter.segment(blocks, isFinal: true, options: options).sentences
        let id = UUID()
        latest = (id, source, sents, false, true)
        show(id: id, source: source, sentences: sents, live: false, finished: true)
        if autoplay { play(from: 0) }
    }

    /// Show the newest captured response (if the user was looking at something else).
    public func jumpToLatest() {
        guard let l = latest else { return }
        show(id: l.id, source: l.source, sentences: l.sentences, live: l.live, finished: l.finished)
    }

    private var isBusy: Bool { state == .playing || state == .loading || state == .waiting }

    private func show(id: UUID, source: TextSource, sentences: [Sentence], live: Bool, finished: Bool) {
        stopAudio()
        responseID = id
        self.source = source
        self.sentences = sentences
        responseLive = live
        responseFinished = finished
        currentIndex = nil
        currentWordIndex = nil
        currentWords = []
        silenced = []
        state = .idle
    }

    // MARK: - Transport

    public func play(from index: Int) {
        singleMode = false
        start(index, keepWaitingIfEmpty: true)
    }

    /// Click-to-replay: plays exactly that sentence (then stops if `stopAfterReplay`).
    public func replay(_ index: Int) {
        guard sentences.indices.contains(index) else { return }
        singleMode = stopAfterReplay
        start(index)
    }

    public func togglePlayPause() {
        switch state {
        case .playing: pause()
        case .paused: resume()
        case .idle: play(from: currentIndex.map { $0 + 1 < sentences.count ? $0 + 1 : 0 } ?? 0)
        case .loading, .waiting: pause()
        }
    }

    public func pause() {
        switch state {
        case .playing:
            output.pause()
            pausedMidSentence = true
            wordTimer?.invalidate(); wordTimer = nil
        case .loading, .waiting:
            generation += 1   // drop the pending synthesis; resume() restarts this sentence
            pausedMidSentence = false
        default:
            return
        }
        state = .paused
    }

    /// Resume after pause. After a single-sentence replay ended, continues with the next sentence.
    public func resume() {
        guard state == .paused else { return }
        singleMode = false
        if pausedMidSentence {
            pausedMidSentence = false
            output.resume()
            state = .playing
            startWordTimer()
        } else if let i = currentIndex {
            start(finishedCurrent ? i + 1 : i, keepWaitingIfEmpty: true)
        } else {
            play(from: 0)
        }
    }

    public func stop() {
        stopAudio()
        state = .idle
        currentWordIndex = nil
    }

    public func next() {
        let i = (currentIndex ?? -1) + 1
        guard i < sentences.count else { return }
        singleMode = false
        start(i)
    }

    public func previous() {
        // Within the first 1.5 s go to the previous sentence, otherwise restart the current one.
        guard let c = currentIndex else { return }
        let i = (output.currentTime > 1.5 || c == 0) ? c : c - 1
        singleMode = false
        start(i)
    }

    public func repeatCurrent() {
        guard let c = currentIndex else { return }
        singleMode = true
        start(c)
    }

    /// The voice a sentence is read with: by its language. Nil = no voice for it (stays silent).
    public func voice(for s: Sentence) -> VoiceSelection? {
        switch s.language {
        case .japanese: return japaneseVoice
        case .english, nil: return voice
        }
    }

    /// Clears cached audio (e.g. after the voice or speed changes the server output).
    public func invalidateAudioCache() {
        cache.removeAll(); cacheOrder.removeAll()
    }

    // MARK: - Core loop

    private var finishedCurrent = false

    private func stopAudio() {
        pausedMidSentence = false
        finishedCurrent = false
        generation += 1
        output.stop()
        wordTimer?.invalidate(); wordTimer = nil
    }

    private func start(_ index: Int, keepWaitingIfEmpty: Bool = false) {
        stopAudio()
        let gen = generation
        guard index < sentences.count else {
            if !responseFinished && (keepWaitingIfEmpty || index == sentences.count) {
                // Caught up with a response that is still streaming: wait for the next sentence.
                currentIndex = index > 0 ? min(index - 1, sentences.count - 1) : nil
                state = .waiting
            } else {
                state = .idle
            }
            return
        }
        currentIndex = index
        currentWordIndex = nil
        currentWords = []
        let s = sentences[index]
        let announce = s.spoken.isEmpty && s.isPlaceholder && announcePlaceholders && (s.blockKind == .code || s.blockKind == .table)
        let text = announce ? (s.blockKind == .code ? "Code block." : "Table.") : s.spoken
        if text.isEmpty {
            // Placeholder / unpronounceable: skip without a gap.
            skip(index, gen: gen)
            return
        }
        guard let v = announce ? voice : voice(for: s) else {
            silence(index, reason: "no Japanese voice is installed")
            skip(index, gen: gen)
            return
        }
        let key = Key(text: text, voice: v, speed: speed)
        if let audio = cache[key] {
            begin(audio, gen: gen)
        } else {
            state = .loading
            let task = audioTask(for: key)
            Task { [weak self] in
                do {
                    let audio = try await task.value
                    guard let self, self.generation == gen else { return }
                    self.begin(audio, gen: gen)
                } catch {
                    guard let self, self.generation == gen else { return }
                    if case SynthesisError.cancelled = error { return }
                    if v.language != .english {
                        // A missing or broken Japanese voice must not stop the English reading.
                        self.silence(index, reason: error.localizedDescription)
                        self.skip(index, gen: gen)
                        return
                    }
                    self.lastMessage = error.localizedDescription
                    self.state = .paused
                }
            }
        }
        prefetch(after: index)
    }

    /// Moves on from a sentence that is not read (or stops there in single-sentence mode).
    private func skip(_ index: Int, gen: Int) {
        if singleMode { finishedCurrent = true; state = .paused; return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == gen else { return }
            self.start(index + 1, keepWaitingIfEmpty: true)
        }
    }

    /// Marks a sentence silent and tells the user once (until the Japanese voice changes).
    private func silence(_ index: Int, reason: String) {
        silenced.insert(index)
        guard !japaneseNoticeShown else { return }
        japaneseNoticeShown = true
        lastMessage = "Japanese voice unavailable (\(reason)). Japanese sentences stay silent."
    }

    private func audioTask(for key: Key) -> Task<SynthesizedAudio, Error> {
        if let t = inflight[key] { return t }
        let synth = self.synth
        let t = Task { try await synth.synthesize(key.text, voice: key.voice, speed: key.speed) }
        inflight[key] = t
        Task { [weak self] in
            let r = try? await t.value
            guard let self else { return }
            self.inflight[key] = nil
            if let r { self.store(key, r) }
        }
        return t
    }

    private func store(_ key: Key, _ a: SynthesizedAudio) {
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = a
        while cacheOrder.count > audioCacheLimit { cache[cacheOrder.removeFirst()] = nil }
    }

    private func prefetch(after index: Int? = nil) {
        guard let base = index ?? currentIndex else { return }
        var n = 0
        var i = base + 1
        while n < prefetchAhead, i < sentences.count {
            let t = sentences[i].spoken
            if !t.isEmpty, let v = voice(for: sentences[i]) {
                let key = Key(text: t, voice: v, speed: speed)
                if cache[key] == nil { _ = audioTask(for: key) }
                n += 1
            }
            i += 1
        }
    }

    private func begin(_ audio: SynthesizedAudio, gen: Int) {
        guard gen == generation else { return }
        do {
            try output.play(wav: audio.wav)
        } catch {
            lastMessage = "Audio output error: \(error.localizedDescription)"
            state = .paused
            return
        }
        currentWords = audio.words
        state = .playing
        startWordTimer()
    }

    private func startWordTimer() {
        wordTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickWords() }
        }
        RunLoop.main.add(t, forMode: .common)
        wordTimer = t
    }

    private func tickWords() {
        guard state == .playing else { return }
        let t = output.currentTime
        // last word whose start <= t (keeps highlight on a word through the following gap)
        var idx: Int? = nil
        for (i, w) in currentWords.enumerated() where w.start <= t + 0.03 { idx = i }
        if idx != currentWordIndex { currentWordIndex = idx }
    }

    private func sentenceFinished() {
        wordTimer?.invalidate(); wordTimer = nil
        currentWordIndex = nil
        guard let i = currentIndex else { state = .idle; return }
        if singleMode {
            singleMode = false
            finishedCurrent = true
            state = .paused
            return
        }
        if i + 1 < sentences.count {
            start(i + 1)
        } else if !responseFinished {
            state = .waiting
        } else {
            state = .idle
        }
    }

    // MARK: - Helpers for the UI

    /// Returns the sentence index containing the character offset of the transcript text built by `transcriptLayout`.
    public static func transcriptLayout(_ sentences: [Sentence]) -> (text: String, ranges: [NSRange]) {
        var text = ""
        var ranges: [NSRange] = []
        var lastBlock: Int? = nil
        for s in sentences {
            if let lb = lastBlock {
                text += (lb == s.blockIndex) ? " " : "\n\n"
            }
            let start = (text as NSString).length
            text += s.display
            ranges.append(NSRange(location: start, length: (s.display as NSString).length))
            lastBlock = s.blockIndex
        }
        return (text, ranges)
    }

    /// Maps word timings to character ranges inside the sentence display text (best effort; tokens may differ).
    public static func wordRanges(in display: String, words: [WordTiming]) -> [NSRange?] {
        let ns = display as NSString
        var cursor = 0
        return words.map { w in
            let token = w.text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            guard !token.isEmpty, cursor < ns.length else { return nil }
            // Diacritic folding would merge kana like は/ば, so Japanese tokens match exactly (width aside).
            let opts: NSString.CompareOptions = LanguageGate.hasCJK(token) ? [.widthInsensitive] : [.caseInsensitive, .diacriticInsensitive]
            let r = ns.range(of: token, options: opts, range: NSRange(location: cursor, length: ns.length - cursor))
            guard r.location != NSNotFound, r.location - cursor < 40 else { return nil }
            cursor = r.location + r.length
            return r
        }
    }
}
