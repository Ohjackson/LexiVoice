import AppKit
import LexiVoiceCore
import SwiftUI

/// Read-only transcript with sentence + word highlighting, click-to-replay and selection-to-save.
struct TranscriptView: NSViewRepresentable {
    @ObservedObject var player: PlaybackController
    var fontSize: CGFloat
    var onSelection: (_ text: String, _ context: String) -> Void
    var onSave: (_ text: String, _ context: String, _ withNote: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let tv = TranscriptTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 14, height: 12)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.delegate = context.coordinator
        tv.coordinator = context.coordinator
        tv.setAccessibilityLabel("Transcript")
        scroll.documentView = tv
        context.coordinator.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TranscriptView
        weak var textView: TranscriptTextView?
        var ranges: [NSRange] = []
        var renderedKeys: [String] = []
        var renderedFont: CGFloat = 0
        var lastSentence: Int?
        var lastWord: Int?
        var wordRangeCache: (index: Int, ranges: [NSRange?])?
        /// Sentences already drawn as silent because their voice was unavailable.
        var renderedSilenced: Set<Int> = []

        init(_ p: TranscriptView) { parent = p }

        var bodyFont: NSFont { NSFont.systemFont(ofSize: parent.fontSize) }

        func sync() {
            guard let tv = textView, let storage = tv.textStorage else { return }
            let sents = parent.player.sentences
            let keys = sents.map { "\($0.blockIndex)|\($0.display)" }
            if keys != renderedKeys || renderedFont != parent.fontSize {
                // Append-only fast path keeps the user's selection while text streams in.
                let (text, rs) = PlaybackController.transcriptLayout(sents)
                let isAppend = !renderedKeys.isEmpty && keys.count > renderedKeys.count && Array(keys.prefix(renderedKeys.count)) == renderedKeys && renderedFont == parent.fontSize
                if isAppend {
                    let start = storage.length
                    let tail = (text as NSString).substring(from: start)
                    storage.append(NSAttributedString(string: tail, attributes: baseAttributes()))
                    for (i, s) in sents.enumerated() where i >= renderedKeys.count && s.isPlaceholder {
                        storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: rs[i])
                    }
                } else {
                    let a = NSMutableAttributedString(string: text, attributes: baseAttributes())
                    for (i, s) in sents.enumerated() where s.isPlaceholder {
                        a.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: rs[i])
                    }
                    for (i, s) in sents.enumerated() where s.blockKind == .heading {
                        a.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: parent.fontSize + 1), range: rs[i])
                    }
                    storage.setAttributedString(a)
                    lastSentence = nil; lastWord = nil
                    renderedSilenced = []
                }
                ranges = rs
                renderedKeys = keys
                renderedFont = parent.fontSize
                wordRangeCache = nil
            }
            let silenced = parent.player.silenced
            if silenced != renderedSilenced {
                for i in silenced.subtracting(renderedSilenced) where i < ranges.count {
                    storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: ranges[i])
                }
                renderedSilenced = silenced
            }
            highlight()
        }

        func baseAttributes() -> [NSAttributedString.Key: Any] {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 4
            p.paragraphSpacing = 2
            return [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
        }

        func highlight() {
            guard let tv = textView, let storage = tv.textStorage else { return }
            let cur = parent.player.currentIndex
            let word = parent.player.currentWordIndex
            guard cur != lastSentence || word != lastWord else { return }
            storage.beginEditing()
            if let l = lastSentence, l < ranges.count { storage.removeAttribute(.backgroundColor, range: ranges[l]) }
            if let c = cur, c < ranges.count {
                let r = ranges[c]
                storage.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.16), range: r)
                if let w = word {
                    if wordRangeCache?.index != c {
                        wordRangeCache = (c, PlaybackController.wordRanges(in: parent.player.sentences[c].display, words: parent.player.currentWords))
                    }
                    if let wrs = wordRangeCache?.ranges, w < wrs.count, let wr = wrs[w] {
                        storage.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.45),
                                             range: NSRange(location: r.location + wr.location, length: wr.length))
                    }
                } else {
                    wordRangeCache = nil
                }
                if c != lastSentence { tv.scrollRangeToVisible(r) }
            }
            storage.endEditing()
            lastSentence = cur
            lastWord = word
        }

        func sentenceIndex(at char: Int) -> Int? {
            ranges.firstIndex { NSLocationInRange(char, $0) || char == $0.location + $0.length }
        }

        func contextFor(_ sel: NSRange) -> String {
            let hit = ranges.enumerated().filter { NSIntersectionRange($0.element, sel).length > 0 }.map { $0.offset }
            return hit.map { parent.player.sentences[$0].display }.joined(separator: " ")
        }

        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = textView else { return }
            let r = tv.selectedRange()
            let s = r.length > 0 ? (tv.string as NSString).substring(with: r) : ""
            parent.onSelection(s.trimmingCharacters(in: .whitespacesAndNewlines), r.length > 0 ? contextFor(r) : "")
        }

        func clicked(at char: Int) {
            if let i = sentenceIndex(at: char) { parent.player.replay(i) }
        }

        func save(withNote: Bool) {
            guard let tv = textView else { return }
            let r = tv.selectedRange()
            guard r.length > 0 else { return }
            let s = (tv.string as NSString).substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            parent.onSave(s, contextFor(r), withNote)
        }
    }
}

final class TranscriptTextView: NSTextView {
    weak var coordinator: TranscriptView.Coordinator?

    override func mouseDown(with event: NSEvent) {
        let before = selectedRange()
        super.mouseDown(with: event)  // runs the selection tracking loop until mouse up
        let after = selectedRange()
        guard after.length == 0, event.clickCount == 1 else { return }
        _ = before
        let p = convert(event.locationInWindow, from: nil)
        let idx = characterIndexForInsertion(at: p)
        MainActor.assumeIsolated { coordinator?.clicked(at: idx) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = super.menu(for: event) ?? NSMenu()
        guard selectedRange().length > 0 else { return m }
        m.insertItem(NSMenuItem.separator(), at: 0)
        let note = NSMenuItem(title: "Save to Vocabulary with Note…", action: #selector(saveWithNote), keyEquivalent: "")
        note.target = self
        m.insertItem(note, at: 0)
        let save = NSMenuItem(title: "Save to Vocabulary", action: #selector(saveSelection), keyEquivalent: "")
        save.target = self
        m.insertItem(save, at: 0)
        return m
    }

    @objc func saveSelection() { MainActor.assumeIsolated { coordinator?.save(withNote: false) } }
    @objc func saveWithNote() { MainActor.assumeIsolated { coordinator?.save(withNote: true) } }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "s" {
            saveSelection(); return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // Space toggles playback when the transcript has focus.
        if event.charactersIgnoringModifiers == " " && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            MainActor.assumeIsolated { coordinator?.parent.player.togglePlayPause() }
            return
        }
        super.keyDown(with: event)
    }
}
