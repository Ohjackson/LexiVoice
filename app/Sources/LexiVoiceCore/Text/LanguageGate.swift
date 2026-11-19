import Foundation
import NaturalLanguage

/// A language LexiVoice can speak. Each one has its own voice.
public enum SpeechLanguage: String, Codable, Sendable, CaseIterable, Hashable {
    case english = "en"
    case japanese = "ja"

    public var displayName: String {
        switch self {
        case .english: return "English"
        case .japanese: return "Japanese"
        }
    }

    /// Spoken languages from saved settings. `saved` is the stored list (raw values); when there is none,
    /// the old "English only" switch is migrated: on → English only, off (read every language) → English and Japanese.
    /// With neither (new install), both are spoken.
    public static func resolveSpoken(saved: [String]?, legacyEnglishOnly: Bool?) -> Set<SpeechLanguage> {
        if let saved { return Set(saved.compactMap(SpeechLanguage.init(rawValue:))) }
        if legacyEnglishOnly == true { return [.english] }
        return [.english, .japanese]
    }

    /// Stable order for storing.
    public static func storageList(_ set: Set<SpeechLanguage>) -> [String] {
        allCases.filter(set.contains).map(\.rawValue)
    }
}

/// Decides which language a sentence is in, so each sentence goes to a voice of its language.
/// Sentences in other languages stay visible in the transcript but are never sent to a voice.
public enum LanguageGate {
    struct Counts {
        var letters = 0, latin = 0, kana = 0, han = 0
        var japanese: Int { kana + han }
    }

    /// Letters only (digits, punctuation and emoji are ignored).
    static func counts(_ text: String) -> Counts {
        var c = Counts()
        for u in text.unicodeScalars {
            let v = u.value
            if isKana(u) {
                c.kana += 1; c.letters += 1
            } else if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v) || v == 0x3005 {
                // CJK ideographs (Kanji / Hanzi) and the iteration mark 々.
                c.han += 1; c.letters += 1
            } else if u.properties.isAlphabetic {
                c.letters += 1
                // Basic Latin + Latin-1 Supplement + Latin Extended-A/B
                if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) || (0xC0...0x24F).contains(v) { c.latin += 1 }
            }
        }
        return c
    }

    /// Hiragana, Katakana (incl. the long-vowel mark), Katakana extensions, half-width Katakana.
    static func isKana(_ u: Unicode.Scalar) -> Bool {
        let v = u.value
        return (0x3041...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) || (0x31F0...0x31FF).contains(v) || (0xFF66...0xFF9D).contains(v)
    }

    /// True when `text` has Japanese script (kana or kanji).
    public static func hasCJK(_ text: String) -> Bool {
        let c = counts(text)
        return c.japanese > 0
    }

    static func letterCounts(_ text: String) -> (letters: Int, latin: Int) {
        let c = counts(text)
        return (c.letters, c.latin)
    }

    /// The language to speak `text` in, or nil when it should stay silent.
    ///
    /// - Hiragana or Katakana present: Japanese. When Latin letters outnumber the Japanese
    ///   characters and the sentence passes the English rule, it is English instead.
    /// - Kanji without any kana could be Chinese: not Japanese.
    /// - Otherwise the English rule (`isEnglish`) decides.
    public static func language(of text: String) -> SpeechLanguage? {
        let c = counts(text)
        if c.kana > 0 {
            if c.latin > c.japanese, isEnglish(text) { return .english }
            return .japanese
        }
        return isEnglish(text) ? .english : nil
    }

    public static func isEnglish(_ text: String) -> Bool {
        let (letters, latin) = letterCounts(text)
        guard letters > 0 else { return false }
        // Korean, Japanese, Chinese, Cyrillic, ... (a few English words inside are not enough).
        if Double(latin) / Double(letters) < 0.7 { return false }
        // Too short for reliable detection ("OK.", "Yes, exactly."): Latin text counts as English.
        if latin < 16 { return true }
        let r = NLLanguageRecognizer()
        r.processString(text)
        let hyp = r.languageHypotheses(withMaximum: 3)
        let en = hyp[.english] ?? 0
        guard let (top, p) = hyp.max(by: { $0.value < $1.value }) else { return true }
        if top == .english { return true }
        // Clearly another Latin-script language (French, Spanish, German, ...).
        return !(p >= 0.7 && en < 0.15)
    }

    /// True when at least one sentence of `text` is English.
    public static func containsEnglish(_ text: String) -> Bool {
        contains(text, anyOf: [.english])
    }

    /// True when at least one sentence of `text` is in one of `languages`.
    public static func contains(_ text: String, anyOf languages: Set<SpeechLanguage>) -> Bool {
        let parts = SentenceSegmenter.split(text).sentences
        return (parts.isEmpty ? [text] : parts).contains { language(of: $0).map(languages.contains) ?? false }
    }
}
