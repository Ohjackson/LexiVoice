import XCTest
@testable import LexiVoiceCore

final class VocabularyTests: XCTestCase {
    var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lv-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testSaveSearchDeletePersist() throws {
        let url = dir.appendingPathComponent("v.sqlite3")
        let src = TextSource(app: "Claude", bundleID: "x", title: "Chat", url: "")
        do {
            let s = try VocabularyStore(url: url)
            try s.save(term: "  ubiquitous ", context: "Phones are ubiquitous today.", source: src, notes: "everywhere")
            try s.save(term: "Ubiquitous", context: "Phones are ubiquitous today.", source: src) // duplicate -> bump
            try s.save(term: "serendipity", context: "It was pure serendipity.", source: src)
            XCTAssertEqual(try s.count(), 2)
            let u = try s.all(search: "ubiq")
            XCTAssertEqual(u.count, 1)
            XCTAssertEqual(u[0].timesSaved, 2)
            XCTAssertEqual(u[0].notes, "everywhere")
            XCTAssertEqual(try s.all(search: "pure").map(\.term), ["serendipity"])
            XCTAssertThrowsError(try s.save(term: "   ", context: "", source: src))
        }
        // reopen = app restart
        let s2 = try VocabularyStore(url: url)
        XCTAssertEqual(try s2.count(), 2)
        let id = try s2.all(search: "serendipity")[0].id
        try s2.updateNotes(id: id, notes: "luck")
        XCTAssertEqual(try s2.all(search: "luck").count, 1)
        try s2.delete(ids: [id])
        XCTAssertEqual(try s2.count(), 1)
    }

    func testSearchEscapesWildcards() throws {
        let s = try VocabularyStore(url: dir.appendingPathComponent("w.sqlite3"))
        try s.save(term: "100%", context: "We are 100% sure.", source: .manual)
        try s.save(term: "plain", context: "Nothing special.", source: .manual)
        XCTAssertEqual(try s.all(search: "%").map(\.term), ["100%"])
    }

    func testExports() throws {
        let s = try VocabularyStore(url: dir.appendingPathComponent("e.sqlite3"))
        try s.save(term: "quirk", context: "A \"strange\" quirk, really.", source: TextSource(app: "Safari", title: "ChatGPT", url: "https://chatgpt.com/c/1"))
        let csv = String(decoding: try s.export(.csv), as: UTF8.self)
        XCTAssertTrue(csv.hasPrefix("term,context,notes"))
        XCTAssertTrue(csv.contains("\"A \"\"strange\"\" quirk, really.\""))
        let json = try JSONSerialization.jsonObject(with: try s.export(.json)) as! [[String: Any]]
        XCTAssertEqual(json.first?["term"] as? String, "quirk")
        let anki = String(decoding: try s.export(.ankiTSV), as: UTF8.self)
        XCTAssertTrue(anki.contains("quirk\tA \"strange\" <b>quirk</b>, really.\tSafari"))
        try s.save(term: "a|b", context: "Pipes | and\nnew lines.", source: .manual, notes: "note")
        let md = String(decoding: try s.export(.markdown), as: UTF8.self)
        let rows = md.split(separator: "\n")
        XCTAssertEqual(rows.count, 4)
        XCTAssertTrue(rows[0].hasPrefix("| # | Word / phrase | Context |"))
        XCTAssertTrue(md.contains("| a\\|b | Pipes \\| and new lines. | note |"))
        let prompt = VocabularyStore.aiPrompt(try s.all())
        XCTAssertTrue(prompt.contains("quiz"))
        XCTAssertTrue(prompt.hasSuffix(md))
    }

    func testBackupCreatesCopy() throws {
        let s = try VocabularyStore(url: dir.appendingPathComponent("b.sqlite3"))
        try s.save(term: "x", context: "y", source: .manual)
        let b = try XCTUnwrap(s.backup())
        XCTAssertEqual(try VocabularyStore(url: b).count(), 1)
    }
}

// MARK: - Playback

final class FakeSynth: SpeechSynthesizing, @unchecked Sendable {
    var calls: [String] = []
    var delayNs: UInt64 = 5_000_000
    var failText: String?
    let lock = NSLock()
    func synthesize(_ text: String, voice: VoiceSelection, speed: Double) async throws -> SynthesizedAudio {
        lock.withLock { calls.append(text) }
        try await Task.sleep(nanoseconds: delayNs)
        if text == failText { throw SynthesisError.engineFailed("boom") }
        return SynthesizedAudio(wav: Data(text.utf8), words: estimateWordTimings(text, duration: 1), timingsExact: false,
                                engine: voice.engine, voice: voice.voice, synthMs: 1, cached: false)
    }
}

@MainActor
final class FakeOutput: AudioOutput {
    var onFinish: (() -> Void)?
    var currentTime: TimeInterval = 0
    var isPlaying = false
    var played: [String] = []
    func play(wav: Data) throws { played.append(String(decoding: wav, as: UTF8.self)); isPlaying = true; currentTime = 0 }
    func pause() { isPlaying = false }
    func resume() { isPlaying = true }
    func stop() { isPlaying = false }
    func finish() { isPlaying = false; onFinish?() }
}

@MainActor
final class PlaybackTests: XCTestCase {
    func waitUntil(_ cond: @escaping () -> Bool, timeout: TimeInterval = 2) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { try? await Task.sleep(nanoseconds: 2_000_000) }
    }

    func make() -> (PlaybackController, FakeSynth, FakeOutput) {
        let s = FakeSynth(), o = FakeOutput()
        return (PlaybackController(synth: s, output: o), s, o)
    }

    func testPlaysSequentiallyAndPrefetches() async {
        let (pc, synth, out) = make()
        pc.loadText("One. Two. Three.", source: .manual)
        await waitUntil { out.played.count == 1 }
        XCTAssertEqual(out.played, ["One."])
        await waitUntil { synth.calls.count >= 3 }
        XCTAssertEqual(Set(synth.calls), ["One.", "Two.", "Three."])  // prefetched ahead
        out.finish()
        await waitUntil { out.played.count == 2 }
        out.finish()
        await waitUntil { out.played.count == 3 }
        out.finish()
        XCTAssertEqual(out.played, ["One.", "Two.", "Three."])
        XCTAssertEqual(pc.state, .idle)
        XCTAssertEqual(synth.calls.count, 3) // no duplicate synthesis
    }

    func testReplaySingleSentenceStops() async {
        let (pc, _, out) = make()
        pc.loadText("One. Two. Three.", source: .manual, autoplay: false)
        pc.replay(1)
        await waitUntil { out.played == ["Two."] }
        out.finish()
        XCTAssertEqual(pc.state, .paused)
        XCTAssertEqual(pc.currentIndex, 1)
        pc.resume() // continues with the next sentence
        await waitUntil { out.played.last == "Three." }
        XCTAssertEqual(out.played, ["Two.", "Three."])
    }

    func testRapidClicksPlayOnlyLast() async {
        let (pc, synth, out) = make()
        synth.delayNs = 30_000_000
        pc.loadText("A one. B two. C three. D four.", source: .manual, autoplay: false)
        pc.replay(0); pc.replay(2); pc.replay(1); pc.replay(3)
        await waitUntil { !out.played.isEmpty }
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(out.played, ["D four."])
    }

    func testStreamingWaitAndResume() async {
        let (pc, _, out) = make()
        let id = UUID()
        pc.handle(.newResponse(id: id, source: .manual, sentences: [], live: true))
        XCTAssertEqual(pc.state, .waiting)
        pc.handle(.appended(id: id, sentences: [Sentence(id: 0, display: "Hello.", spoken: "Hello.")]))
        await waitUntil { out.played == ["Hello."] }
        out.finish()
        XCTAssertEqual(pc.state, .waiting)
        pc.handle(.appended(id: id, sentences: [Sentence(id: 1, display: "World.", spoken: "World.")]))
        await waitUntil { out.played == ["Hello.", "World."] }
        out.finish()
        pc.handle(.finished(id: id))
        XCTAssertEqual(pc.state, .idle)
    }

    func testNewLiveResponseInterruptsAndHistoricalDoesNot() async {
        let (pc, _, out) = make()
        pc.loadText("Old one. Old two.", source: .manual)
        await waitUntil { out.played == ["Old one."] }
        pc.handle(.newResponse(id: UUID(), source: .manual, sentences: [Sentence(id: 0, display: "Hist.", spoken: "Hist.")], live: false))
        XCTAssertEqual(pc.sentences.first?.display, "Old one.") // not replaced while busy
        let live = UUID()
        pc.handle(.newResponse(id: live, source: .manual, sentences: [Sentence(id: 0, display: "New.", spoken: "New.")], live: true))
        await waitUntil { out.played.last == "New." }
        XCTAssertEqual(pc.responseID, live)
    }

    func testAutoPlayOffDoesNotSpeak() async {
        let (pc, _, out) = make()
        pc.autoPlay = false
        let id = UUID()
        pc.handle(.newResponse(id: id, source: .manual, sentences: [Sentence(id: 0, display: "Hi.", spoken: "Hi.")], live: true))
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(out.played.isEmpty)
        XCTAssertEqual(pc.sentences.count, 1)
    }

    func testRevisionRestartsAtChangedSentence() async {
        let (pc, _, out) = make()
        let id = UUID()
        let s = ["Alpha.", "Beta."].enumerated().map { Sentence(id: $0, display: $1, spoken: $1) }
        pc.handle(.newResponse(id: id, source: .manual, sentences: s, live: true))
        await waitUntil { out.played == ["Alpha."] }
        pc.handle(.revised(id: id, from: 0, sentences: [Sentence(id: 0, display: "Gamma.", spoken: "Gamma.")]))
        await waitUntil { out.played.last == "Gamma." }
        XCTAssertEqual(out.played, ["Alpha.", "Gamma."])
    }

    func testPlaceholdersSkippedAndErrorsSurface() async {
        let (pc, synth, out) = make()
        synth.failText = "Bad."
        pc.loadText("Start.\n\n```\ncode\n```\n\nBad.", source: .manual)
        await waitUntil { out.played == ["Start."] }
        out.finish()
        await waitUntil { pc.lastMessage != nil }
        XCTAssertEqual(pc.state, .paused)
        XCTAssertEqual(pc.currentIndex, 2)
        XCTAssertEqual(out.played, ["Start."])
    }

    func testPauseResumeMidSentence() async {
        let (pc, _, out) = make()
        pc.loadText("One. Two.", source: .manual)
        await waitUntil { out.played == ["One."] }
        out.currentTime = 0.4
        pc.pause()
        XCTAssertEqual(pc.state, .paused)
        XCTAssertFalse(out.isPlaying)
        pc.resume()
        XCTAssertEqual(pc.state, .playing)
        XCTAssertEqual(out.played, ["One."]) // resumed, not restarted
    }

    func testTranscriptLayoutAndWordRanges() {
        let s = [Sentence(id: 0, display: "Hi there.", spoken: "", blockIndex: 0), Sentence(id: 1, display: "Next.", spoken: "", blockIndex: 0),
                 Sentence(id: 2, display: "New para.", spoken: "", blockIndex: 1)]
        let (t, r) = PlaybackController.transcriptLayout(s)
        XCTAssertEqual(t, "Hi there. Next.\n\nNew para.")
        XCTAssertEqual(r.map(\.location), [0, 10, 17])
        let wr = PlaybackController.wordRanges(in: "Dr. Smith's car.", words: [WordTiming(text: "Dr.", start: 0, end: 1), WordTiming(text: "Smith's", start: 1, end: 2), WordTiming(text: "car", start: 2, end: 3)])
        XCTAssertEqual(wr.compactMap { $0?.location }, [0, 4, 12])
    }
}

@MainActor
final class PlaybackResumeAfterEarlyFinishTests: XCTestCase {
    func testGrowthAfterEarlyFinishContinues() async {
        let s = FakeSynth(), o = FakeOutput()
        let pc = PlaybackController(synth: s, output: o)
        let id = UUID()
        pc.handle(.newResponse(id: id, source: .manual, sentences: [Sentence(id: 0, display: "One.", spoken: "One.")], live: true))
        for _ in 0..<100 where o.played.isEmpty { try? await Task.sleep(nanoseconds: 2_000_000) }
        pc.handle(.finished(id: id))
        o.finish()
        XCTAssertEqual(pc.state, .idle)
        pc.handle(.appended(id: id, sentences: [Sentence(id: 1, display: "Two.", spoken: "Two.")]))
        for _ in 0..<100 where o.played.count < 2 { try? await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertEqual(o.played, ["One.", "Two."])
    }
}
