import CoreGraphics
import Foundation

/// Minimal read-only view of an accessibility element. Implemented by the real AX wrapper and by
/// in-memory fakes in tests, so the locating/extraction logic is unit-testable.
public protocol AXNodeLike {
    var role: String { get }
    var subrole: String { get }
    var classList: [String] { get }
    var stringValue: String { get }
    var url: String { get }
    var frame: CGRect? { get }
    var children: [Self] { get }
}

public enum ResponseLocator {
    public struct Limits: Sendable {
        public var maxNodes = 40_000
        public var maxDepth = 80
        public init() {}
    }

    /// Finds the first AXWebArea under `root` that has content (breadth-first, bounded). Electron apps
    /// can stack an empty overlay web view above the real one; that one is skipped.
    public static func findWebArea<N: AXNodeLike>(in root: N, limits: Limits = .init()) -> N? {
        var queue: [(N, Int)] = [(root, 0)]
        var visited = 0
        var empty: N? = nil
        while !queue.isEmpty, visited < limits.maxNodes {
            let (n, d) = queue.removeFirst()
            visited += 1
            if n.role == "AXWebArea" {
                let kids = n.children
                if kids.contains(where: { $0.subrole != "AXEmptyGroup" }) { return n }
                if empty == nil { empty = n }
                continue
            }
            if d < 25 { queue.append(contentsOf: n.children.map { ($0, d + 1) }) }
        }
        return empty
    }

    /// All outermost response elements in document order. Elements inside excluded subtrees are skipped.
    public static func responses<N: AXNodeLike>(in root: N, profile: SiteProfile, limits: Limits = .init()) -> [N] {
        var out: [N] = []
        var visited = 0
        func walk(_ n: N, _ depth: Int) {
            guard visited < limits.maxNodes, depth < limits.maxDepth else { return }
            visited += 1
            let cl = n.classList
            if profile.isExcluded(classList: cl) { return }
            if profile.isResponse(classList: cl) { out.append(n); return }
            if n.role == "AXStaticText" { return }
            let kids = n.children
            if let heads = profile.assistantHeadings, !heads.isEmpty,
               kids.contains(where: { isTurnHeading($0, heads) }) { out.append(n); return }
            for c in kids { walk(c, depth + 1) }
        }
        walk(root, 0)
        return out
    }

    /// A heading that names the assistant, e.g. ChatGPT's hidden "ChatGPT said:".
    static func isTurnHeading<N: AXNodeLike>(_ n: N, _ markers: [String]) -> Bool {
        guard n.role == "AXHeading" else { return false }
        let t = n.children.filter { $0.role == "AXStaticText" }.map(\.stringValue).joined()
        guard !t.isEmpty, t.count < 60 else { return false }
        return markers.contains { t.localizedCaseInsensitiveContains($0) }
    }

    /// Screen-reader-only elements ("ChatGPT said:") are never shown, so they are never read.
    static func isScreenReaderOnly<N: AXNodeLike>(_ n: N) -> Bool { n.classList.contains("sr-only") }

    static let codeMarkers = ["hljs", "language-", "code-block", "codeblock", "code_block", "prism"]

    static func isCodeBlock<N: AXNodeLike>(_ n: N) -> Bool {
        let cl = n.classList
        if cl.contains(where: { c in codeMarkers.contains { c.contains($0) } }) { return true }
        return false
    }

    /// Converts a response subtree to structural blocks.
    public static func blocks<N: AXNodeLike>(from response: N, limits: Limits = .init()) -> [TextBlock] {
        blocksWithAnchors(from: response, limits: limits).map(\.0)
    }

    /// Like `blocks(from:)`, also returning the element each block starts in.
    static func blocksWithAnchors<N: AXNodeLike>(from response: N, limits: Limits = .init()) -> [(TextBlock, N?)] {
        var blocks: [(TextBlock, N?)] = []
        var anchor: N? = nil
        var buf = ""
        var bufKind: BlockKind = .paragraph
        var lastFrame: CGRect? = nil
        var lastContainer: Int = -1
        var containerCounter = 0
        var visited = 0

        func flush() {
            let t = buf.replacingOccurrences(of: "\u{00A0}", with: " ")
                .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { blocks.append((TextBlock(bufKind, t), anchor)) }
            anchor = nil
            buf = ""
            bufKind = .paragraph
        }

        func allText(_ n: N, _ depth: Int, sep: String = "") -> String {
            guard visited < limits.maxNodes, depth < limits.maxDepth else { return "" }
            visited += 1
            if n.role == "AXStaticText" { return n.stringValue }
            return n.children.map { allText($0, depth + 1, sep: sep) }.joined(separator: sep)
        }

        func walk(_ n: N, _ depth: Int, container: Int, kind: BlockKind) {
            guard visited < limits.maxNodes, depth < limits.maxDepth else { return }
            visited += 1
            switch n.role {
            case "AXStaticText":
                let v = n.stringValue
                guard !v.isEmpty else { return }
                if container != lastContainer {
                    // Different block-level ancestor: a new block if it begins on a new line.
                    let f = n.frame
                    let newLine: Bool = {
                        guard let f, let lf = lastFrame else { return true }
                        return f.minY >= lf.maxY - 2
                    }()
                    if newLine || kind != bufKind { flush(); bufKind = kind }
                    lastContainer = container
                    lastFrame = f ?? lastFrame
                } else if let f = n.frame {
                    lastFrame = f
                }
                if anchor == nil { anchor = n }
                buf += v
                return
            case "AXHeading":
                if isScreenReaderOnly(n) { return }
                flush()
                blocks.append((TextBlock(.heading, allText(n, depth + 1).trimmingCharacters(in: .whitespacesAndNewlines)), n))
                lastContainer = -1
                return
            case "AXTable":
                flush()
                var rows: [String] = []
                for row in n.children where row.role == "AXRow" {
                    let cells = row.children.map { allText($0, depth + 2).trimmingCharacters(in: .whitespacesAndNewlines) }
                    rows.append("| " + cells.joined(separator: " | ") + " |")
                }
                if !rows.isEmpty { blocks.append((TextBlock(.table, rows.joined(separator: "\n")), n)) }
                lastContainer = -1
                return
            case "AXImage", "AXButton":
                return  // copy buttons, icons, "Copy code" labels
            default:
                break
            }
            if isCodeBlock(n) || (n.subrole == "AXCodeStyleGroup" && allTextContainsNewline(n)) {
                flush()
                let code = allText(n, depth + 1)
                if !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { blocks.append((TextBlock(.code, code), n)) }
                lastContainer = -1
                return
            }
            var k = kind
            var cont = container
            let blockish: Set<String> = ["AXGroup", "AXList", "AXListItem", "AXParagraph", "AXBlockquote", "AXCell", "AXSection", "AXArticle"]
            if blockish.contains(n.role) {
                containerCounter += 1
                cont = containerCounter
                if n.role == "AXListItem" || n.subrole == "AXListItem" { k = .listItem }
                if n.role == "AXBlockquote" { k = .quote }
            }
            for c in n.children { walk(c, depth + 1, container: cont, kind: k) }
        }

        func allTextContainsNewline(_ n: N) -> Bool { allText(n, 0).contains("\n") }

        for c in response.children { walk(c, 1, container: 0, kind: .paragraph) }
        flush()
        return blocks
    }
}
