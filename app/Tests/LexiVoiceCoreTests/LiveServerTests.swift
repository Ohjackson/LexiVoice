import XCTest
@testable import LexiVoiceCore

/// Opt-in check against a running speech server (skipped by default; never plays sound):
/// LEXIVOICE_TEST_SERVER=http://127.0.0.1:PORT LEXIVOICE_TEST_TOKEN=... [LEXIVOICE_TEST_OUT=dir] swift test --filter LiveServerTests
@MainActor
final class LiveServerTests: XCTestCase {
    final class SilentOutput: AudioOutput {
        var onFinish: (() -> Void)?
        var currentTime: TimeInterval = 0
        var isPlaying = false
        var played: [Data] = []
        func play(wav: Data) throws { played.append(wav); isPlaying = true }
        func pause() { isPlaying = false }
        func resume() { isPlaying = true }
        func stop() { isPlaying = false }
        func finish() { isPlaying = false; onFinish?() }
    }

    final class Recorder: SpeechSynthesizing, @unchecked Sendable {
        let inner: SpeechSynthesizing
        var results: [String: (VoiceSelection, SynthesizedAudio)] = [:]
        let lock = NSLock()
        init(_ inner: SpeechSynthesizing) { self.inner = inner }
        func synthesize(_ text: String, voice: VoiceSelection, speed: Double) async throws -> SynthesizedAudio {
            let a = try await inner.synthesize(text, voice: voice, speed: speed)
            lock.withLock { results[text] = (voice, a) }
            return a
        }
    }

    func testMixedResponseUsesBothVoices() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["LEXIVOICE_TEST_SERVER"].flatMap(URL.init(string:)), let token = env["LEXIVOICE_TEST_TOKEN"] else {
            throw XCTSkip("set LEXIVOICE_TEST_SERVER and LEXIVOICE_TEST_TOKEN")
        }
        let server = LocalServerSynthesizer(baseURL: base, token: token, timeout: 120)
        let engines = try await server.engines()
        let ja = engines.flatMap { e in e.voices.filter { $0.language == .japanese }.map { "\(e.id)/\($0.id)" } }
        print("LIVE engines:", engines.map(\.id), "japanese voices:", ja)
        XCTAssertTrue(ja.contains("kokoro/jf_alpha"))

        let rec = Recorder(FallbackSynthesizer(server: server))
        let out = SilentOutput()
        let pc = PlaybackController(synth: rec, output: out)
        var o = SegmenterOptions(); o.spokenLanguages = [.english, .japanese]
        let text = "Here is the Japanese for good morning. おはようございます。It is used until about ten in the morning. 今日はいい天気ですね。이 문장은 한국어라서 읽지 않습니다. That is all for today."
        pc.loadText(text, source: .manual, options: o)
        let spoken = pc.sentences.filter { !$0.spoken.isEmpty }.count
        let end = Date().addingTimeInterval(240)
        while out.played.count < spoken && Date() < end {
            if out.isPlaying { out.finish() }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(out.played.count, spoken, pc.lastMessage ?? "")
        let dir = env["LEXIVOICE_TEST_OUT"].map { URL(fileURLWithPath: $0) }
        if let dir { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        for (i, s) in pc.sentences.enumerated() {
            guard let (v, a) = rec.results[s.spoken] else { print("LIVE \(i) [silent] \(s.display)"); continue }
            let ranges = PlaybackController.wordRanges(in: s.display, words: a.words)
            let marked = zip(a.words, ranges).map { w, r in r.map { (s.display as NSString).substring(with: $0) } ?? "?\(w.text)" }
            print("LIVE \(i) [\(s.language?.rawValue ?? "-") asked=\(v.storageKey) got=\(a.engine)/\(a.voice) \(a.synthMs)ms] \(s.display)")
            print("LIVE    words: \(marked.joined(separator: " | "))")
            XCTAssertEqual(a.voice, s.language == .japanese ? "jf_alpha" : "af_heart")
            XCTAssertFalse(ranges.contains { $0 == nil }, "unmatched word in \(s.display)")
            if let dir { try a.wav.write(to: dir.appendingPathComponent(String(format: "%02d_%@_%@.wav", i, s.language?.rawValue ?? "x", a.voice))) }
        }
    }
}
