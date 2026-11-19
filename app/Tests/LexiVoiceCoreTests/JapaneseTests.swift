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
