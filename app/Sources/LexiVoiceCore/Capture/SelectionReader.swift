import AppKit
import ApplicationServices
import Foundation

/// Reads the user's current selection in any app (for "Read selection" and "Save word" hotkeys).
public enum SelectionReader {
    public struct Selection: Sendable {
        public var text: String
        public var context: String
        public var source: TextSource
    }

    /// Accessibility first (no side effects). If the app does not expose AXSelectedText,
    /// falls back to a simulated ⌘C and restores the previous clipboard contents.
    @MainActor
    public static func current(allowCopyFallback: Bool = true) async -> Selection? {
        let front = NSWorkspace.shared.frontmostApplication
        let src = TextSource(app: front?.localizedName ?? "Unknown", bundleID: front?.bundleIdentifier ?? "")
        if let el = AXElement.systemWide.focusedElement {
            let sel = el.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sel.isEmpty {
                return Selection(text: sel, context: contextSentence(for: sel, in: surroundingText(el)), source: src)
            }
            // Web content: the focused element is often the page itself; ask it (or its web area) for the
            // selected text-marker range.
            var cur: AXElement? = el
            for _ in 0..<12 {
                guard let c = cur else { break }
                let w = c.selectedWebText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !w.isEmpty { return Selection(text: w, context: w, source: src) }
                if c.role == "AXWebArea" { break }
                cur = c.parent
            }
        }
        if let pid = front?.processIdentifier, let win = AXElement.application(pid: pid).focusedWindow,
           let wa = ResponseLocator.findWebArea(in: win) {
            let w = wa.selectedWebText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !w.isEmpty { return Selection(text: w, context: w, source: src) }
        }
        guard allowCopyFallback, AXPermission.isTrusted else { return nil }
        guard let copied = await copyViaPasteboard(), !copied.isEmpty else { return nil }
        return Selection(text: copied, context: copied, source: src)
    }

    /// Accessibility-only selection of one app (diagnostics; no clipboard use).
    public static func axSelection(pid: pid_t) -> String {
        let app = AXElement.application(pid: pid)
        if let el = app.focusedElement {
            let t = el.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
            var cur: AXElement? = el
            for _ in 0..<12 {
                guard let c = cur else { break }
                let w = c.selectedWebText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !w.isEmpty { return w }
                if c.role == "AXWebArea" { break }
                cur = c.parent
            }
        }
        return ""
    }

    static func surroundingText(_ el: AXElement) -> String {
        // Text fields/areas expose their whole value; web content: walk up to a block with text.
        let v = el.stringValue
        if v.count > 0 { return v }
        var p = el.parent
        for _ in 0..<4 {
            guard let cur = p else { break }
            let t = cur.children.filter { $0.role == "AXStaticText" }.map(\.stringValue).joined()
            if t.count > 20 { return t }
            p = cur.parent
        }
        return ""
    }

    /// The sentence of `text` that contains `term` (falls back to the term itself).
    public static func contextSentence(for term: String, in text: String) -> String {
        guard !text.isEmpty else { return term }
        let sentences = SentenceSegmenter.split(text).sentences
        return sentences.first { $0.range(of: term, options: .caseInsensitive) != nil } ?? term
    }

    @MainActor
    static func copyViaPasteboard() async -> String? {
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item -> [(NSPasteboard.PasteboardType, Data)] in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        } ?? []
        let before = pb.changeCount
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: true)  // 'c'
        let up = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if pb.changeCount != before { break }
        }
        guard pb.changeCount != before else { return nil }
        let text = pb.string(forType: .string)
        // restore previous clipboard
        pb.clearContents()
        for itemData in saved {
            let item = NSPasteboardItem()
            for (t, d) in itemData { item.setData(d, forType: t) }
            pb.writeObjects([item])
        }
        return text?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
