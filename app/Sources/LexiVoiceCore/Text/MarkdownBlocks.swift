import Foundation

/// Converts raw text that may contain Markdown (selection, clipboard, copied answers)
/// into structural blocks. Rendered web content captured via AX normally arrives already
/// as blocks, but text with leftover markdown syntax is cleaned here too.
public enum MarkdownBlocks {
    public static func parse(_ raw: String) -> [TextBlock] {
        var blocks: [TextBlock] = []
        var para: [String] = []
        var code: [String]? = nil
        var table: [String] = []

        func flushPara() {
            let t = para.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { blocks.append(TextBlock(.paragraph, inline(t))) }
            para.removeAll()
        }
        func flushTable() {
            guard !table.isEmpty else { return }
            blocks.append(TextBlock(.table, table.joined(separator: "\n")))
            table.removeAll()
        }

        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if let c = code {
                    blocks.append(TextBlock(.code, c.joined(separator: "\n")))
                    code = nil
                } else {
                    flushPara(); flushTable()
                    code = []
                }
                continue
            }
            if code != nil { code!.append(line); continue }

            if trimmed.hasPrefix("|") && trimmed.dropFirst().contains("|") {
                flushPara()
                // skip separator rows like |---|:---:|
                let isSep = trimmed.allSatisfy { "|-: ".contains($0) }
                if !isSep { table.append(trimmed) }
                continue
            } else {
                flushTable()
            }

            if trimmed.isEmpty { flushPara(); continue }

            if let h = headingText(trimmed) {
                flushPara(); blocks.append(TextBlock(.heading, inline(h))); continue
            }
            if let li = listItemText(trimmed) {
                flushPara(); blocks.append(TextBlock(.listItem, inline(li))); continue
            }
            if trimmed.hasPrefix(">") {
                flushPara()
                blocks.append(TextBlock(.quote, inline(String(trimmed.drop(while: { $0 == ">" || $0 == " " })))))
                continue
            }
            if trimmed.allSatisfy({ "-*_ ".contains($0) }) && trimmed.count >= 3 { flushPara(); continue } // hr
            para.append(trimmed)
        }
        if let c = code { blocks.append(TextBlock(.code, c.joined(separator: "\n"))) } // unterminated fence (streaming)
        flushPara(); flushTable()
        return blocks
    }

    static func headingText(_ s: String) -> String? {
        guard s.hasPrefix("#") else { return nil }
        let hashes = s.prefix(while: { $0 == "#" })
        guard hashes.count <= 6 else { return nil }
        let rest = s.dropFirst(hashes.count)
        guard rest.first == " " else { return nil }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    static func listItemText(_ s: String) -> String? {
        for m in ["- ", "* ", "+ ", "• "] where s.hasPrefix(m) {
            return String(s.dropFirst(m.count))
        }
        // ordered: "12. text" or "3) text"
        let digits = s.prefix(while: { $0.isNumber })
        if !digits.isEmpty, digits.count <= 3 {
            let rest = s.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") { return String(rest.dropFirst(2)) }
        }
        return nil
    }

    /// Strips inline markdown: emphasis, inline code ticks, links/images, footnote refs.
    public static func inline(_ s: String) -> String {
        var t = s
        // images ![alt](url) -> alt ; links [text](url) -> text
        t = t.replacingOccurrences(of: #"!\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[\^[^\]]+\]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(\*\*|__)(.+?)\1"#, with: "$2", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<!\w)_(?!\s)(.+?)(?<!\s)_(?!\w)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "`", with: "")
        t = t.replacingOccurrences(of: "~~", with: "")
        return t
    }
}
