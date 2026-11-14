import Foundation

/// Turns display text into text that TTS engines pronounce well.
/// Only fixes things measured to go wrong (see bench report) or that are noise when spoken.
public enum SpeechNormalizer {
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }

    private static let rules: [(NSRegularExpression, String)] = [
        // citations / footnotes: [1], [12], 【4†source】, (¹)
        (re(#"\s*【[^】]*】"#), ""),
        (re(#"\s*\[\d{1,3}(?:[,–-]\s?\d{1,3})*\]"#), ""),
        (re(#"[¹²³⁴⁵⁶⁷⁸⁹⁰]+"#), ""),
        // URLs -> "link"
        (re(#"https?://\S+"#), "link"),
        (re(#"\bwww\.\S+"#), "link"),
        // "Elm St." (street) vs "St. Louis" (saint): street when preceded by a capitalised word
        // and not followed by a capitalised word.
        (re(#"(?<=\b[A-Z][a-z]{1,20} )St\.(?!\s+[A-Z])"#), "Street"),
        (re(#"(?<=\b[A-Z][a-z]{1,20} )Ave\.(?!\s+[A-Z])"#), "Avenue"),
        (re(#"(?<=\b[A-Z][a-z]{1,20} )Rd\.(?!\s+[A-Z])"#), "Road"),
        (re(#"\be\.g\.,?"#), "for example,"),
        (re(#"\bi\.e\.,?"#), "that is,"),
        (re(#"\bvs\.?(?=\s)"#), "versus"),
        // symbols that engines read literally or skip
        (re(#"\s*→\s*"#), " to "),
        (re(#"\s*←\s*"#), " from "),
        (re(#"\s*&\s*"#), " and "),
        (re(#"[*_#`>|~]+"#), " "),
        (re(#"^[•·▪◦-]\s+"#), ""),
        // emoji & pictographs are not spoken
        (re(#"[\p{Extended_Pictographic}\x{FE0F}]"#), ""),
        (re(#"\s{2,}"#), " "),
    ]

    public static func speakable(_ s: String) -> String {
        var t = s
        for (r, rep) in rules {
            t = r.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: rep)
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        // Must contain something pronounceable
        return t.contains(where: { $0.isLetter || $0.isNumber }) ? t : ""
    }
}
