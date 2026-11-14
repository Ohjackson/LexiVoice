import CoreGraphics
import Foundation

/// A text block plus the accessibility path (child indices from the conversation root) of the element
/// it starts in. Paths let the detector tell conversation turns apart without any DOM class names.
public struct PathBlock: Equatable, Sendable {
    public var block: TextBlock
    public var path: [Int]
    public init(_ block: TextBlock, _ path: [Int]) { self.block = block; self.path = path }
}

/// Markup-independent response detection for Chromium/Electron, which do not expose DOM classes
/// through accessibility. It watches the conversation area as a list of blocks and treats text that
/// is appended *and keeps growing* (token streaming) as the AI response.
///
/// * The first observation of a window is a baseline: nothing already on screen is read.
/// * A user prompt appears at once and never grows. When growth is seen, the conversation turn is the
///   child of the lowest common ancestor of the growing block and a block from an earlier turn, so the
///   prompt (a sibling turn) is never part of the response.
/// * A change that is not an append (switching conversations, navigation, loading older messages)
///   resets the baseline.
public final class GrowthDetector {
    public struct Output: Equatable {
        public var responseIndex: Int
        public var blocks: [TextBlock]
    }

    private var prev: [PathBlock]?
    private var settled: [TextBlock] = []   // the page as it was when last quiet for a while
    private var quietScans = 0
    private var responseStart: Int?
    private var turnPrefix: [Int]?
    private var responseIndex = 0
    public var settleScans = 3

    public init() {}

    public func reset() {
        prev = nil
        responseStart = nil
        turnPrefix = nil
        quietScans = 0
    }

    public func ingest(_ new: [PathBlock]) -> Output? {
        let newBlocks = new.map(\.block)
        guard let old = prev else {
            prev = new
            settled = newBlocks
            return nil
        }
        if newBlocks == old.map(\.block) {
            quietScans += 1
            if quietScans >= settleScans { settled = newBlocks }
            return current(new)
        }
        defer { prev = new; quietScans = 0 }

        // Changed region: everything between the common prefix and the common suffix. Apps often keep
        // fixed text below the answer (disclaimers, buttons' labels), so growth need not be at the very end.
        var k = 0
        while k < old.count, k < new.count, old[k].block == new[k].block { k += 1 }
        var sfx = 0
        while sfx < old.count - k, sfx < new.count - k, old[old.count - 1 - sfx].block == new[new.count - 1 - sfx].block { sfx += 1 }
        let oldMid = old[k..<(old.count - sfx)]
        let newMid = new[k..<(new.count - sfx)]
        let inserted = oldMid.isEmpty && !newMid.isEmpty
        let grew: Bool = {
            guard oldMid.count == 1, let o = oldMid.first, let n = newMid.first else { return false }
            return n.block.kind == o.block.kind && n.block.text.count > o.block.text.count && n.block.text.hasPrefix(o.block.text)
        }()

        guard inserted || grew else {
            if let s = responseStart, k >= s { return current(new) }   // re-render / regenerate inside the response
            // Something above changed (conversation switch, a status line replaced by the answer, ...).
            // Nothing is read unless the new content is then seen streaming.
            responseStart = nil
            turnPrefix = nil
            return nil
        }
        guard let growing = newMid.last else { return current(new) }
        if let p = turnPrefix, growing.path.starts(with: p) { return current(new) }   // the current response grows

        // Streaming signature: a block's text got longer. Whole blocks appearing (a prompt, a
        // conversation rendering progressively while it loads) never start a response on their own.
        guard grew else { return current(new) }

        // Reference: the last block before this burst (the previous answer or the prompt). In an empty
        // conversation the first new block is the prompt. With nothing to compare against, wait.
        var regionStart = 0
        while regionStart < settled.count, regionStart < new.count, settled[regionStart] == newBlocks[regionStart] { regionStart += 1 }
        regionStart = min(regionStart, k)
        let ref: [Int]
        if regionStart > 0 {
            ref = new[regionStart - 1].path
        } else if new.first.map({ $0.path != growing.path }) == true {
            ref = new[0].path
        } else {
            return nil
        }
        let l = zip(ref, growing.path).prefix { $0 == $1 }.count
        guard l < growing.path.count else { return current(new) }
        let prefix = Array(growing.path.prefix(l + 1))
        guard let start = new.indices.first(where: { $0 >= regionStart && new[$0].path.starts(with: prefix) }) else {
            return current(new)
        }
        turnPrefix = prefix
        responseStart = start
        responseIndex += 1
        return current(new)
    }

    private func current(_ b: [PathBlock]) -> Output? {
        guard let s = responseStart, let p = turnPrefix, s < b.count else { return nil }
        return Output(responseIndex: responseIndex, blocks: b[s...].filter { $0.path.starts(with: p) }.map(\.block))
    }
}

extension ResponseLocator {
    static let excludedSubroles: Set<String> = ["AXLandmarkNavigation", "AXLandmarkBanner", "AXLandmarkContentInfo",
                                                "AXLandmarkComplementary", "AXLandmarkSearch"]
    static let excludedRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXButton", "AXMenu", "AXMenuBar",
                                             "AXToolbar", "AXPopUpButton", "AXImage", "AXCheckBox", "AXRadioButton", "AXSlider",
                                             "AXMenuButton", "AXTabGroup"]

    /// The main conversation container: the ARIA main landmark if present, else `root` itself.
    public static func conversationRoot<N: AXNodeLike>(in root: N) -> N {
        var queue: [(N, Int)] = [(root, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 3000 {
            let (n, d) = queue.removeFirst()
            visited += 1
            if n.subrole == "AXLandmarkMain" { return n }
            if n.role == "AXStaticText" { continue }
            if d < 12 { queue.append(contentsOf: n.children.map { ($0, d + 1) }) }
        }
        return root
    }

    /// Blocks of the whole conversation area with their paths, skipping navigation, input fields
    /// (the composer, so a prompt being typed is never read) and controls.
    public static func conversationBlocks<N: AXNodeLike>(in root: N, limits: Limits = .init()) -> [PathBlock] {
        blocksWithAnchors(from: PathNode(root, []), limits: limits).compactMap { b, anchor in
            // ChatGPT-style visually hidden turn headings ("ChatGPT said:", "You said:") are never read.
            if b.kind == .heading, b.text.range(of: #"\b(said|says|wrote)\s*:?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return nil
            }
            return PathBlock(b, anchor?.path ?? [])
        }
    }
}

/// AXNodeLike adapter that records each node's path and hides excluded subtrees.
struct PathNode<N: AXNodeLike>: AXNodeLike {
    let base: N
    let path: [Int]
    init(_ b: N, _ p: [Int]) { base = b; path = p }
    var role: String { base.role }
    var subrole: String { base.subrole }
    var classList: [String] { base.classList }
    var stringValue: String { base.stringValue }
    var url: String { base.url }
    var frame: CGRect? { base.frame }
    var children: [PathNode<N>] {
        base.children.enumerated().compactMap { i, c in
            if ResponseLocator.excludedRoles.contains(c.role) || ResponseLocator.excludedSubroles.contains(c.subrole) { return nil }
            return PathNode(c, path + [i])
        }
    }
}
