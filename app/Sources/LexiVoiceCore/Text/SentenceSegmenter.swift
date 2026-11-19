import Foundation

public struct SegmenterOptions: Equatable, Sendable {
    public enum CodePolicy: String, Codable, Sendable, CaseIterable { case placeholder, skip, read }
    public enum TablePolicy: String, Codable, Sendable, CaseIterable { case readRows, placeholder }
    public var code: CodePolicy = .placeholder
    /// Languages that are spoken; sentences in other languages are shown but silent.
    public var spokenLanguages: Set<SpeechLanguage> = [.english]
    public var table: TablePolicy = .readRows
    /// Sentences longer than this are split at clause boundaries to keep TTS latency low.
    public var maxChars: Int = 280
    public init() {}
}

/// Rule-based English sentence splitter designed for *streamed* text:
/// the last sentence of the last block is only considered complete when more text follows
/// it or the stream is final, so "The value is 3." is not emitted before it becomes "3.5".
public enum SentenceSegmenter {

    static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "mt", "vs", "etc", "e.g", "i.e", "eg", "ie",
        "fig", "figs", "no", "nos", "vol", "approx", "inc", "ltd", "co", "corp", "dept", "est", "u.s", "u.k",
        "a.m", "p.m", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "ph.d", "cf", "al", "ca", "resp", "min", "max", "sec", "gen", "gov", "rev", "ave", "blvd", "rd",
    ]
    /// Abbreviations that are usually followed by a capitalised name, never ending a sentence.
    static let titleAbbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "st", "mt", "gen", "gov", "rev", "sr", "jr"]

    /// Closing quotes and brackets that stay with the sentence they end.
    static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»", "」", "』", "）", "】", "〕", "〉", "》"]

    /// Splits text into sentences. Returns (sentences, lastIsTerminated).
    public static func split(_ text: String) -> (sentences: [String], lastTerminated: Bool) {
        let chars = Array(text)
        var out: [String] = []
        var start = 0
        var i = 0
        let n = chars.count

        func emit(_ end: Int) {
            let s = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            start = end
        }

        while i < n {
            let c = chars[i]
            if c == "\n" {
                emit(i + 1); i += 1; continue
            }
            if c == "。" || c == "！" || c == "？" {
                // Japanese sentence end: no space follows it, and it never sits inside a number or abbreviation.
                var j = i + 1
                while j < n, "。！？!?…".contains(chars[j]) { j += 1 }
                while j < n, Self.closers.contains(chars[j]) { j += 1 }
                if j >= n { emit(j); return (out, true) }
                emit(j); i = j; continue
            }
            if c == "." || c == "!" || c == "?" || c == "…" {
                // absorb runs like "?!" "..." and closing quotes/brackets
                var j = i + 1
                while j < n, ".!?…".contains(chars[j]) { j += 1 }
                while j < n, Self.closers.contains(chars[j]) { j += 1 }
                if j >= n {
                    // terminal punctuation at end of available text
                    if c == "." && isNonTerminalDot(chars, i) { i = j; continue }
                    emit(j)
                    return (out, true)
                }
                guard chars[j].isWhitespace else { i = j; continue } // "3.5", "e.g.,", "U.S.A"
                // look at next non-space char
                var k = j
                while k < n, chars[k].isWhitespace, chars[k] != "\n" { k += 1 }
                if k < n, chars[k] == "\n" { emit(j); i = j; continue }
                let next: Character? = k < n ? chars[k] : nil
                if c == "." && isNonTerminalDot(chars, i) {
                    // abbreviation: only break if the abbreviation can end a sentence ("etc.") and next is uppercase
                    let w = wordBefore(chars, i).lowercased()
                    if !titleAbbreviations.contains(w), w.count > 1, let nx = next, nx.isUppercase, !isInitial(chars, i) {
                        emit(j)
                    }
                    i = j; continue
                }
                if let nx = next, nx.isLowercase, c == "." || c == "…" {
                    i = j; continue // "... and then", "approx. ten"
                }
                emit(j); i = j; continue
            }
            i += 1
        }
        if start < n { emit(n) }
        return (out, false)
    }

    static func wordBefore(_ chars: [Character], _ dot: Int) -> String {
        var s = dot - 1
        while s >= 0, chars[s].isLetter || chars[s] == "." { s -= 1 }
        var w = String(chars[(s + 1)..<dot])
        while w.hasPrefix(".") { w.removeFirst() }
        return w
    }

    static func isInitial(_ chars: [Character], _ dot: Int) -> Bool {
        // single capital letter like "J." in "J. K. Rowling"
        guard dot >= 1, chars[dot - 1].isUppercase else { return false }
        return dot == 1 || !(chars[dot - 2].isLetter)
    }

    static func isNonTerminalDot(_ chars: [Character], _ dot: Int) -> Bool {
        if dot + 1 < chars.count, chars[dot + 1].isNumber { return true }  // decimal
        let w = wordBefore(chars, dot)
        if w.isEmpty { return false }
        if abbreviations.contains(w.lowercased()) { return true }
        if isInitial(chars, dot) { return true }
        return false
    }

    /// Breaks overly long sentences at "; " / ": " / ", " (or Japanese "、") nearest the middle.
    static func limitLength(_ s: String, maxChars: Int) -> [String] {
        guard s.count > maxChars else { return [s] }
        let chars = Array(s)
        let target = chars.count / 2
        // Japanese clause marks need no following space; cut right after them.
        let japanese = chars.indices.filter { "、，；：".contains(chars[$0]) && $0 + 1 < chars.count }
        if let b = japanese.min(by: { abs($0 - target) < abs($1 - target) }), b >= 8, chars.count - b > 8 {
            return limitLength(String(chars[...b]), maxChars: maxChars)
                + limitLength(String(chars[(b + 1)...]).trimmingCharacters(in: .whitespaces), maxChars: maxChars)
        }
        var best: Int? = nil
        for (idx, ch) in chars.enumerated() where (ch == ";" || ch == ":" || ch == ",") && idx + 1 < chars.count && chars[idx + 1] == " " {
            if best == nil || abs(idx - target) < abs(best! - target) { best = idx }
        }
        guard let b = best, b > 20, chars.count - b > 20 else {
            // no clause boundary: cut at the space nearest the middle
            guard let sp = chars.indices.filter({ chars[$0] == " " }).min(by: { abs($0 - target) < abs($1 - target) }) else { return [s] }
            return limitLength(String(chars[..<sp]), maxChars: maxChars) + limitLength(String(chars[(sp + 1)...]), maxChars: maxChars)
        }
        return limitLength(String(chars[...b]), maxChars: maxChars) + limitLength(String(chars[(b + 2)...]), maxChars: maxChars)
    }

    /// Converts blocks into complete sentences. When `isFinal` is false the trailing,
    /// possibly still-growing sentence is withheld and returned as `pending`.
    public static func segment(_ blocks: [TextBlock], isFinal: Bool, options: SegmenterOptions = .init())
        -> (sentences: [Sentence], pending: String?)
    {
        var result: [Sentence] = []
        var pending: String? = nil
        let lastIdx = blocks.count - 1

        var bi = 0
        func add(_ display: String, spoken: String? = nil, placeholder: Bool = false, kind: BlockKind) {
            if placeholder {
                result.append(Sentence(id: result.count, display: display, spoken: spoken ?? "", isPlaceholder: true,
                                       blockKind: kind, blockIndex: bi, language: .english))
                return
            }
            // Code lines are read with the English voice.
            let lang = kind == .code ? .english : LanguageGate.language(of: display)
            guard let lang, options.spokenLanguages.contains(lang) else {
                result.append(Sentence(id: result.count, display: display, spoken: "", isPlaceholder: true,
                                       blockKind: kind, blockIndex: bi, language: nil))
                return
            }
            result.append(Sentence(id: result.count, display: display,
                                   spoken: spoken ?? SpeechNormalizer.speakable(display),
                                   isPlaceholder: false, blockKind: kind, blockIndex: bi, language: lang))
        }

        /// Japanese packs far more speech into each character, so its pieces are shorter.
        func limit(_ p: String) -> [String] {
            let max = LanguageGate.language(of: p) == .japanese ? options.maxChars / 3 : options.maxChars
            return limitLength(p, maxChars: max)
        }

        for (blockIdx, block) in blocks.enumerated() {
            bi = blockIdx
            let isLastBlock = blockIdx == lastIdx
            switch block.kind {
            case .code:
                // A code block is complete once anything follows it (or the stream ended).
                if isLastBlock && !isFinal { pending = ""; continue }
                switch options.code {
                case .skip: continue
                case .placeholder: add("[code block]", spoken: "", placeholder: true, kind: .code)
                case .read:
                    for line in block.text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                        add(String(line), kind: .code)
                    }
                }
            case .table:
                if options.table == .placeholder {
                    if isLastBlock && !isFinal { pending = ""; continue }
                    add("[table]", spoken: "", placeholder: true, kind: .table); continue
                }
                let rows = block.text.split(separator: "\n").map(String.init)
                for (ri, row) in rows.enumerated() {
                    if isLastBlock && !isFinal && ri == rows.count - 1 { pending = row; continue }
                    let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    guard !cells.isEmpty else { continue }
                    let joined = cells.map { MarkdownBlocks.inline($0) }.joined(separator: ", ")
                    add(joined, kind: .table)
                }
            default:
                let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let (parts, lastTerminated) = split(text)
                for (pi, p) in parts.enumerated() {
                    let isTail = isLastBlock && pi == parts.count - 1
                    if isTail && !isFinal {
                        // Even a terminated tail may still grow ("3." -> "3.5"); hold it.
                        _ = lastTerminated
                        pending = p
                        continue
                    }
                    for piece in limit(p) {
                        add(piece, kind: block.kind)
                    }
                }
            }
        }
        return (result, pending)
    }
}
