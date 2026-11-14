import Foundation
import NaturalLanguage

/// Decides whether a sentence is English, so that only English is spoken.
/// Non-English sentences stay visible in the transcript but are never sent to the voice.
public enum LanguageGate {
    /// Letters only (digits, punctuation and emoji are ignored).
    static func letterCounts(_ text: String) -> (letters: Int, latin: Int) {
        var letters = 0, latin = 0
        for u in text.unicodeScalars where u.properties.isAlphabetic {
            letters += 1
            // Basic Latin + Latin-1 Supplement + Latin Extended-A/B
            if (0x41...0x5A).contains(u.value) || (0x61...0x7A).contains(u.value) || (0xC0...0x24F).contains(u.value) { latin += 1 }
        }
        return (letters, latin)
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
        let parts = SentenceSegmenter.split(text).sentences
        return (parts.isEmpty ? [text] : parts).contains { isEnglish($0) }
    }
}
