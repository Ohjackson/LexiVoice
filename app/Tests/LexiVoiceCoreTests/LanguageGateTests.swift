import XCTest
@testable import LexiVoiceCore

final class LanguageGateTests: XCTestCase {
    func testEnglishAndOthers() {
        XCTAssertTrue(LanguageGate.isEnglish("Photosynthesis converts light energy into chemical energy."))
        XCTAssertTrue(LanguageGate.isEnglish("OK."))
        XCTAssertTrue(LanguageGate.isEnglish("Use the `git rebase` command, e.g. git rebase -i HEAD~3."))
        XCTAssertFalse(LanguageGate.isEnglish("광합성은 빛 에너지를 화학 에너지로 바꿉니다."))
        XCTAssertFalse(LanguageGate.isEnglish("この文は日本語です。"))
        XCTAssertFalse(LanguageGate.isEnglish("Le chat est assis sur le canapé et regarde la fenêtre."))
        XCTAssertFalse(LanguageGate.isEnglish("El perro corre muy rápido por el parque todos los días."))
        XCTAssertFalse(LanguageGate.isEnglish("12345 — 3.5%"))
        // Korean sentence with a few English words is still Korean.
        XCTAssertFalse(LanguageGate.isEnglish("이 함수는 React의 useEffect 훅을 사용해서 데이터를 불러옵니다."))
    }

    func testSegmenterSilencesNonEnglishSentences() {
        let blocks = [TextBlock(.paragraph, "This is English. 이 문장은 한국어입니다. Back to English.")]
        let s = SentenceSegmenter.segment(blocks, isFinal: true).sentences
        XCTAssertEqual(s.count, 3)
        XCTAssertFalse(s[0].isPlaceholder); XCTAssertFalse(s[0].spoken.isEmpty)
        XCTAssertTrue(s[1].isPlaceholder); XCTAssertEqual(s[1].spoken, ""); XCTAssertEqual(s[1].display, "이 문장은 한국어입니다.")
        XCTAssertFalse(s[2].isPlaceholder)
        // Korean is not a spoken language, even with every spoken language on.
        var o = SegmenterOptions(); o.spokenLanguages = Set(SpeechLanguage.allCases)
        XCTAssertTrue(SentenceSegmenter.segment(blocks, isFinal: true, options: o).sentences[1].isPlaceholder)
    }

    func testContainsEnglish() {
        XCTAssertFalse(LanguageGate.containsEnglish("안녕하세요. 반갑습니다."))
        XCTAssertTrue(LanguageGate.containsEnglish("안녕하세요. Nice to meet you."))
    }
}
