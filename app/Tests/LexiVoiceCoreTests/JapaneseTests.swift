import Combine
import XCTest
@testable import LexiVoiceCore

final class JapaneseLanguageTests: XCTestCase {
    func testLanguageOfSentence() {
        XCTAssertEqual(LanguageGate.language(of: "Photosynthesis converts light energy into chemical energy."), .english)
        XCTAssertEqual(LanguageGate.language(of: "OK."), .english)
        XCTAssertEqual(LanguageGate.language(of: "この文は日本語です。"), .japanese)
        XCTAssertEqual(LanguageGate.language(of: "コーヒーをください。"), .japanese)
        // Japanese with English words: more Japanese characters, so Japanese.
        XCTAssertEqual(LanguageGate.language(of: "このライブラリは React で動きます。"), .japanese)
        // More Latin than Japanese but not English by the English rule: still Japanese (it has kana).
        XCTAssertEqual(LanguageGate.language(of: "これは React の useEffect フックです。"), .japanese)
        // English with a Japanese word: English.
        XCTAssertEqual(LanguageGate.language(of: "The word ねこ means cat in Japanese, and people use it every day."), .english)
        XCTAssertNil(LanguageGate.language(of: "광합성은 빛 에너지를 화학 에너지로 바꿉니다."))
        // Kanji only, no kana: could be Chinese, not read.
        XCTAssertNil(LanguageGate.language(of: "这是一个中文句子。"))
        XCTAssertNil(LanguageGate.language(of: "東京大学"))
        XCTAssertNil(LanguageGate.language(of: "12345 — 3.5%"))
        XCTAssertNil(LanguageGate.language(of: "Le chat est assis sur le canapé et regarde la fenêtre."))
    }

    func testContainsLanguages() {
        XCTAssertFalse(LanguageGate.contains("こんにちは。元気ですか。", anyOf: [.english]))
        XCTAssertTrue(LanguageGate.contains("こんにちは。元気ですか。", anyOf: [.japanese]))
        XCTAssertTrue(LanguageGate.contains("안녕하세요. Nice to meet you.", anyOf: [.english, .japanese]))
        XCTAssertFalse(LanguageGate.contains("안녕하세요. 这是中文。", anyOf: [.english, .japanese]))
        XCTAssertFalse(LanguageGate.contains("Hello there.", anyOf: []))
    }

    func testSpokenLanguagesMigration() {
        XCTAssertEqual(SpeechLanguage.resolveSpoken(saved: nil, legacyEnglishOnly: true), [.english])
        XCTAssertEqual(SpeechLanguage.resolveSpoken(saved: nil, legacyEnglishOnly: false), [.english, .japanese])
        XCTAssertEqual(SpeechLanguage.resolveSpoken(saved: nil, legacyEnglishOnly: nil), [.english, .japanese])
        XCTAssertEqual(SpeechLanguage.resolveSpoken(saved: ["ja"], legacyEnglishOnly: true), [.japanese])
        XCTAssertEqual(SpeechLanguage.resolveSpoken(saved: [], legacyEnglishOnly: nil), [])
        XCTAssertEqual(SpeechLanguage.storageList([.japanese, .english]), ["en", "ja"])
    }

    func testVoiceSelectionStorageKey() {
        XCTAssertEqual(VoiceSelection.defaultJapanese.storageKey, "kokoro/jf_alpha")
        XCTAssertEqual(VoiceSelection(storageKey: "qwen3-ja/male_calm", language: .japanese),
                       VoiceSelection(engine: "qwen3-ja", voice: "male_calm", language: .japanese))
        XCTAssertNil(VoiceSelection(storageKey: "kokoro", language: .japanese))
    }

    func testVoiceInfoLangDefaultsToEnglish() throws {
        let old = #"{"id":"af_heart","name":"Heart","accent":"American","gender":"female","note":""}"#
        let new = #"{"id":"jf_alpha","name":"Alpha","accent":"Japanese","gender":"female","note":"","lang":"ja"}"#
        XCTAssertEqual(try JSONDecoder().decode(VoiceInfo.self, from: Data(old.utf8)).language, .english)
        XCTAssertEqual(try JSONDecoder().decode(VoiceInfo.self, from: Data(new.utf8)).language, .japanese)
    }
}

final class JapaneseSegmenterTests: XCTestCase {
    func testSplitsJapaneseWithoutSpaces() {
        XCTAssertEqual(SentenceSegmenter.split("今日は晴れです。明日は雨でしょう！本当？").sentences,
                       ["今日は晴れです。", "明日は雨でしょう！", "本当？"])
        XCTAssertEqual(SentenceSegmenter.split("彼は「行こう。」と言った。それから歩いた。").sentences,
                       ["彼は「行こう。」", "と言った。", "それから歩いた。"])
        // English decimals are untouched.
        XCTAssertEqual(SentenceSegmenter.split("It is 3.5 times bigger. これは日本語です。").sentences,
                       ["It is 3.5 times bigger.", "これは日本語です。"])
    }

    func testMixedParagraphLanguages() {
        let blocks = [TextBlock(.paragraph, "This is English. これは日本語の文です。Back to English. 이것은 한국어입니다.")]
        var o = SegmenterOptions()
        o.spokenLanguages = [.english, .japanese]
        let s = SentenceSegmenter.segment(blocks, isFinal: true, options: o).sentences
        XCTAssertEqual(s.map(\.display), ["This is English.", "これは日本語の文です。", "Back to English.", "이것은 한국어입니다."])
        XCTAssertEqual(s.map(\.language), [.english, .japanese, .english, nil])
        XCTAssertEqual(s.map(\.isPlaceholder), [false, false, false, true])
        XCTAssertEqual(s[1].spoken, "これは日本語の文です。")

        // English only (the old default): Japanese stays silent.
        let en = SentenceSegmenter.segment(blocks, isFinal: true).sentences
        XCTAssertEqual(en.map(\.isPlaceholder), [false, true, false, true])
        XCTAssertEqual(en[1].spoken, "")

        // Japanese only.
        o.spokenLanguages = [.japanese]
        XCTAssertEqual(SentenceSegmenter.segment(blocks, isFinal: true, options: o).sentences.map(\.isPlaceholder), [true, false, true, true])
    }

    func testStreamingHoldsJapaneseTail() {
        var o = SegmenterOptions(); o.spokenLanguages = [.english, .japanese]
        let r = SentenceSegmenter.segment([TextBlock(.paragraph, "これは日本語です。次の文")], isFinal: false, options: o)
        XCTAssertEqual(r.sentences.map(\.display), ["これは日本語です。"])
        XCTAssertEqual(r.pending, "次の文")
    }

    func testLongJapaneseSentenceSplitsAtComma() {
        let long = String(repeating: "あ", count: 60) + "、" + String(repeating: "い", count: 60) + "。"
        var o = SegmenterOptions(); o.spokenLanguages = [.japanese]
        let s = SentenceSegmenter.segment([TextBlock(.paragraph, long)], isFinal: true, options: o).sentences
        XCTAssertEqual(s.count, 2)
        XCTAssertTrue(s[0].display.hasSuffix("、"))
        XCTAssertEqual(s.map(\.display).joined(), long)
    }
}

final class JapaneseWordTests: XCTestCase {
    func testWordRangesForMorphemes() {
        let display = "これは日本語の文です。"
        let words = ["これ", "は", "日本語", "の", "文", "です"].enumerated().map { WordTiming(text: $1, start: Double($0), end: Double($0) + 1) }
        let r = MainActor.assumeIsolated { PlaybackController.wordRanges(in: display, words: words) }
        XCTAssertEqual(r.map { $0?.location }, [0, 2, 3, 6, 7, 8])
        XCTAssertEqual(r.map { $0?.length }, [2, 1, 3, 1, 1, 2])
    }

    func testWordRangesKeepDakuten() {
        // "が" must not match the earlier "か".
        let words = [WordTiming(text: "東京", start: 0, end: 1), WordTiming(text: "が", start: 1, end: 2)]
        let r = MainActor.assumeIsolated { PlaybackController.wordRanges(in: "東京かが好き。", words: words) }
        XCTAssertEqual(r.map { $0?.location }, [0, 3])
    }

    func testVocabularyKeysForJapanese() throws {
        XCTAssertNotEqual(VocabularyStore.normalizeKey("かき"), VocabularyStore.normalizeKey("がき"))
        XCTAssertEqual(VocabularyStore.normalizeKey("「日本語」"), "日本語")
        XCTAssertEqual(VocabularyStore.normalizeKey("Café"), "cafe")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lv-ja-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try VocabularyStore(url: dir.appendingPathComponent("v.sqlite"))
        let e = try store.save(term: "日本語", context: "これは日本語の文です。", source: .manual)
        XCTAssertEqual(e.term, "日本語")
        XCTAssertEqual(try store.all(search: "日本語").first?.context, "これは日本語の文です。")
    }
}

// MARK: - Playback with two voices

final class VoiceRecordingSynth: SpeechSynthesizing, @unchecked Sendable {
    var calls: [(text: String, voice: VoiceSelection)] = []
    var failLanguage: SpeechLanguage?
    let lock = NSLock()
    func voice(of text: String) -> VoiceSelection? { lock.withLock { calls.last { $0.text == text }?.voice } }
    func synthesize(_ text: String, voice: VoiceSelection, speed: Double) async throws -> SynthesizedAudio {
        lock.withLock { calls.append((text, voice)) }
        try await Task.sleep(nanoseconds: 3_000_000)
        if voice.language == failLanguage { throw SynthesisError.badRequest("unknown voice") }
        return SynthesizedAudio(wav: Data(text.utf8), words: [], timingsExact: false, engine: voice.engine, voice: voice.voice, synthMs: 1, cached: false)
    }
}

@MainActor
final class JapanesePlaybackTests: XCTestCase {
    func waitUntil(_ cond: @escaping () -> Bool, timeout: TimeInterval = 2) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { try? await Task.sleep(nanoseconds: 2_000_000) }
    }

    var both: SegmenterOptions { var o = SegmenterOptions(); o.spokenLanguages = [.english, .japanese]; return o }
    let text = "Hello there. これは日本語です。Back again. もう一度日本語です。"

    func testEachSentenceUsesItsLanguageVoice() async {
        let synth = VoiceRecordingSynth(), out = FakeOutput()
        let pc = PlaybackController(synth: synth, output: out)
        pc.loadText(text, source: .manual, options: both)
        for n in 1...4 {
            await waitUntil { out.played.count == n }
            if n < 4 { out.finish() }
        }
        XCTAssertEqual(out.played, ["Hello there.", "これは日本語です。", "Back again.", "もう一度日本語です。"])
        XCTAssertEqual(synth.voice(of: "Hello there."), .default)
        XCTAssertEqual(synth.voice(of: "これは日本語です。"), .defaultJapanese)
        XCTAssertEqual(synth.voice(of: "Back again."), .default)
        XCTAssertTrue(pc.silenced.isEmpty)
        XCTAssertNil(pc.lastMessage)
    }

    func testChangingJapaneseVoiceAppliesToNextJapaneseSentence() async {
        let synth = VoiceRecordingSynth(), out = FakeOutput()
        let pc = PlaybackController(synth: synth, output: out)
        pc.loadText(text, source: .manual, options: both)
        await waitUntil { out.played.count == 1 }
        out.finish()
        await waitUntil { out.played.count == 2 }
        let qwen = VoiceSelection(engine: "qwen3-ja", voice: "female_calm", language: .japanese)
        pc.japaneseVoice = qwen   // while the first Japanese sentence plays (the next one is already prefetched)
        out.finish()
        await waitUntil { out.played.count == 3 }
        out.finish()
        await waitUntil { out.played.count == 4 }
        XCTAssertEqual(out.played.count, 4)
        XCTAssertEqual(synth.voice(of: "もう一度日本語です。"), qwen)
        XCTAssertEqual(synth.calls.first { $0.text == "これは日本語です。" }?.voice, .defaultJapanese)
    }

    func testMissingJapaneseVoiceSilencesOnlyJapanese() async {
        let synth = VoiceRecordingSynth(), out = FakeOutput()
        let pc = PlaybackController(synth: synth, output: out)
        pc.japaneseVoice = nil
        pc.loadText(text, source: .manual, options: both)
        await waitUntil { out.played.count == 1 }
        out.finish()
        await waitUntil { out.played.count == 2 }
        XCTAssertEqual(out.played, ["Hello there.", "Back again."])
        XCTAssertEqual(pc.silenced, [1])
        XCTAssertNotNil(pc.lastMessage)
        pc.lastMessage = nil
        out.finish()
        await waitUntil { pc.state == .idle }
        XCTAssertEqual(pc.silenced, [1, 3])
        XCTAssertNil(pc.lastMessage)  // told only once
        XCTAssertFalse(synth.calls.contains { $0.voice.language == .japanese })
    }

    func testFailingJapaneseVoiceSkipsAndContinues() async {
        let synth = VoiceRecordingSynth(), out = FakeOutput()
        synth.failLanguage = .japanese
        let pc = PlaybackController(synth: synth, output: out)
        var messages: [String] = []
        let sub = pc.$lastMessage.compactMap { $0 }.sink { messages.append($0) }
        defer { sub.cancel() }
        pc.loadText(text, source: .manual, options: both)
        await waitUntil { out.played.count == 1 }
        out.finish()
        await waitUntil { out.played.count == 2 }
        out.finish()
        await waitUntil { pc.state == .idle }
        XCTAssertEqual(out.played, ["Hello there.", "Back again."])
        XCTAssertEqual(pc.silenced, [1, 3])
        XCTAssertEqual(messages.count, 1)
    }

    func testFallbackNeverReadsJapaneseWithEnglishVoice() async {
        let f = FallbackSynthesizer(server: nil)
        do {
            _ = try await f.synthesize("これは日本語です。", voice: .defaultJapanese, speed: 1)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? SynthesisError, .serverUnavailable("Local TTS server not running"))
        }
    }
}
