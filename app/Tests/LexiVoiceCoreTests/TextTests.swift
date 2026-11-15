import XCTest
@testable import LexiVoiceCore

final class SegmenterTests: XCTestCase {
    func split(_ s: String) -> [String] { SentenceSegmenter.split(s).sentences }

    func testBasicSplit() {
        XCTAssertEqual(split("Hello there. How are you? I'm fine!"), ["Hello there.", "How are you?", "I'm fine!"])
    }

    func testAbbreviationsDecimalsInitials() {
        XCTAssertEqual(split("Dr. Smith paid $3.5 billion. Then he left."), ["Dr. Smith paid $3.5 billion.", "Then he left."])
        XCTAssertEqual(split("Use tools, e.g. a hammer. Done."), ["Use tools, e.g. a hammer.", "Done."])
        XCTAssertEqual(split("J. K. Rowling wrote it. Yes."), ["J. K. Rowling wrote it.", "Yes."])
        XCTAssertEqual(split("It is 5 p.m. in the U.S. today."), ["It is 5 p.m. in the U.S. today."])
        XCTAssertEqual(split("We tested apples, pears, etc. Results were good."), ["We tested apples, pears, etc.", "Results were good."])
    }

    func testQuotesEllipsisAndNewlines() {
        XCTAssertEqual(split("He said \"Stop!\" Then silence."), ["He said \"Stop!\"", "Then silence."])
        XCTAssertEqual(split("Wait... and then it happened. OK"), ["Wait... and then it happened.", "OK"])
        XCTAssertEqual(split("Line one\nLine two"), ["Line one", "Line two"])
        XCTAssertEqual(split("Version 2.0.1 is out. Great."), ["Version 2.0.1 is out.", "Great."])
    }

    func testStreamingHoldsTail() {
        let r1 = SentenceSegmenter.segment([TextBlock(.paragraph, "The value is 3.")], isFinal: false)
        XCTAssertTrue(r1.sentences.isEmpty)
        XCTAssertEqual(r1.pending, "The value is 3.")
        let r2 = SentenceSegmenter.segment([TextBlock(.paragraph, "The value is 3.5 today. Next")], isFinal: false)
        XCTAssertEqual(r2.sentences.map(\.display), ["The value is 3.5 today."])
        let r3 = SentenceSegmenter.segment([TextBlock(.paragraph, "The value is 3.5 today. Next one.")], isFinal: true)
        XCTAssertEqual(r3.sentences.map(\.display), ["The value is 3.5 today.", "Next one."])
    }

    func testBlocksCodeAndTables() {
        let blocks = [TextBlock(.heading, "Setup"), TextBlock(.code, "pip install x"), TextBlock(.table, "| A | B |\n| 1 | 2 |"), TextBlock(.paragraph, "Done.")]
        let r = SentenceSegmenter.segment(blocks, isFinal: true)
        XCTAssertEqual(r.sentences.map(\.display), ["Setup", "[code block]", "A, B", "1, 2", "Done."])
        XCTAssertEqual(r.sentences[1].spoken, "")
        XCTAssertTrue(r.sentences[1].isPlaceholder)
        XCTAssertEqual(r.sentences.map(\.blockIndex), [0, 1, 2, 2, 3])
        var o = SegmenterOptions(); o.code = .skip; o.table = .placeholder
        XCTAssertEqual(SentenceSegmenter.segment(blocks, isFinal: true, options: o).sentences.map(\.display), ["Setup", "[table]", "Done."])
    }

    func testUnfinishedCodeBlockIsHeld() {
        let r = SentenceSegmenter.segment([TextBlock(.paragraph, "Run this."), TextBlock(.code, "ls -la")], isFinal: false)
        XCTAssertEqual(r.sentences.map(\.display), ["Run this."])
    }

    func testLongSentenceSplit() {
        let long = (0..<40).map { "word\($0)" }.joined(separator: " ") + ", and then " + (0..<40).map { "more\($0)" }.joined(separator: " ") + "."
        let r = SentenceSegmenter.segment([TextBlock(.paragraph, long)], isFinal: true)
        XCTAssertGreaterThan(r.sentences.count, 1)
        XCTAssertTrue(r.sentences.allSatisfy { $0.display.count <= 280 })
    }
}

final class NormalizerTests: XCTestCase {
    func testStreetVsSaint() {
        XCTAssertEqual(SpeechNormalizer.speakable("Dr. Smith lives on Elm St., near the library."), "Dr. Smith lives on Elm Street, near the library.")
        XCTAssertEqual(SpeechNormalizer.speakable("He moved to St. Louis."), "He moved to St. Louis.")
    }

    func testCitationsLinksSymbols() {
        XCTAssertEqual(SpeechNormalizer.speakable("Water boils at 100°C [1][2]."), "Water boils at 100°C.")
        XCTAssertEqual(SpeechNormalizer.speakable("See https://example.com/x?y=1 for more."), "See link for more.")
        XCTAssertEqual(SpeechNormalizer.speakable("Input → output 🚀"), "Input to output")
        XCTAssertEqual(SpeechNormalizer.speakable("Use **bold** and `code`"), "Use bold and code")
        XCTAssertEqual(SpeechNormalizer.speakable("Facts【3†source】 matter"), "Facts matter")
        XCTAssertEqual(SpeechNormalizer.speakable("---"), "")
    }
}

final class MarkdownTests: XCTestCase {
    func testParse() {
        let md = """
        # Title
        Some **bold** text with a [link](http://x.y).
        Continues here.

        - item one
        2. item two
        > quoted

        ```swift
        let x = 1
        ```
        | h1 | h2 |
        |----|----|
        | a | b |
        """
        let b = MarkdownBlocks.parse(md)
        XCTAssertEqual(b.map(\.kind), [.heading, .paragraph, .listItem, .listItem, .quote, .code, .table])
        XCTAssertEqual(b[1].text, "Some bold text with a link. Continues here.")
        XCTAssertEqual(b[5].text, "let x = 1")
        XCTAssertEqual(b[6].text, "| h1 | h2 |\n| a | b |")
    }
}

final class TrackerTests: XCTestCase {
    let src = TextSource(app: "Test", bundleID: "t", title: "Chat", url: "")
    func snap(_ text: String, index: Int = 0, key: String = "w1", hint: Bool? = nil) -> ResponseSnapshot {
        ResponseSnapshot(sourceKey: key, responseIndex: index, blocks: [TextBlock(.paragraph, text)], source: src, isStreamingHint: hint)
    }

    func testFirstAttachIsHistoricalThenNewMessageIsLive() {
        let t = ResponseTracker()
        let t0 = Date()
        guard case let .newResponse(_, _, s, live) = t.ingest(snap("Old answer. Done.", index: 3), now: t0).first else { return XCTFail() }
        XCTAssertFalse(live)
        XCTAssertEqual(s.map(\.display), ["Old answer."])
        // a new message appears (index 4) -> live
        guard case let .newResponse(_, _, _, live2) = t.ingest(snap("Hi", index: 4), now: t0 + 1).first else { return XCTFail() }
        XCTAssertTrue(live2)
    }

    /// Two visible windows are scanned in turn. An unchanged answer in the other window must not take over
    /// (that restarted playback every 1.4 s); a new message or growing text there does.
    func testOtherWindowTakesOverOnlyWithSomethingNew() {
        let t = ResponseTracker()
        let t0 = Date()
        _ = t.ingest(snap("Big old answer. Lots of text.", index: 7, key: "app"), now: t0)
        _ = t.ingest(snap("Earlier reply.", index: 2, key: "safari"), now: t0 + 0.1)   // first sight: ignored
        guard case let .newResponse(_, _, _, live) = t.ingest(snap("Great! We can", index: 3, key: "safari"), now: t0 + 0.4).first
        else { return XCTFail("new message in the other window should take over") }
        XCTAssertTrue(live)
        let id = t.currentID
        // the app window comes round again, unchanged: no events, the Safari answer stays current
        XCTAssertTrue(t.ingest(snap("Big old answer. Lots of text.", index: 7, key: "app"), now: t0 + 1.4).isEmpty)
        let ev = t.ingest(snap("Great! We can chat. Since", index: 3, key: "safari"), now: t0 + 1.5)
        XCTAssertEqual(t.currentID, id)
        XCTAssertTrue(ev.contains { if case let .appended(_, s) = $0 { return s.map(\.display) == ["We can chat."] }; return false })
        // the app window starts growing: it takes over, live
        guard case let .newResponse(_, _, _, live2) = t.ingest(snap("Big old answer. Lots of text. More", index: 7, key: "app"), now: t0 + 3).first
        else { return XCTFail("growing text in the other window should take over") }
        XCTAssertTrue(live2)
    }

    func testGrowthAppendsWithoutDuplicates() {
        let t = ResponseTracker()
        let t0 = Date()
        _ = t.ingest(snap("", index: 0), now: t0)
        var ev = t.ingest(snap("First sentence. Sec", index: 0), now: t0 + 0.3)
        XCTAssertTrue(ev.contains { if case .becameLive = $0 { return true }; return false })
        XCTAssertTrue(ev.contains { if case let .appended(_, s) = $0 { return s.map(\.display) == ["First sentence."] }; return false })
        // same content re-rendered: nothing
        XCTAssertTrue(t.ingest(snap("First sentence. Sec", index: 0), now: t0 + 0.4).isEmpty)
        ev = t.ingest(snap("First sentence. Second one. Thi", index: 0), now: t0 + 0.6)
        XCTAssertEqual(ev, [.appended(id: t.currentID!, sentences: [Sentence(id: 1, display: "Second one.", spoken: "Second one.")])])
        // quiet period finalizes and flushes the tail
        _ = t.ingest(snap("First sentence. Second one. Third.", index: 0), now: t0 + 0.8)
        ev = t.ingest(snap("First sentence. Second one. Third.", index: 0), now: t0 + 2.5)
        XCTAssertTrue(ev.contains { if case let .appended(_, s) = $0 { return s.map(\.display) == ["Third."] }; return false })
        XCTAssertTrue(ev.contains { if case .finished = $0 { return true }; return false })
        // after final, nothing more
        XCTAssertTrue(t.ingest(snap("First sentence. Second one. Third.", index: 0), now: t0 + 5).isEmpty)
    }

    func testRegenerateRevisesFromZero() {
        let t = ResponseTracker()
        let t0 = Date()
        _ = t.ingest(snap("", index: 0), now: t0)
        _ = t.ingest(snap("Alpha one. Alpha two. x", index: 0), now: t0 + 0.2)
        let ev = t.ingest(snap("Beta one. B", index: 0), now: t0 + 0.4)
        guard case let .revised(_, from, s)? = ev.last else { return XCTFail("\(ev)") }
        XCTAssertEqual(from, 0)
        XCTAssertEqual(s.map(\.display), ["Beta one."])
    }

    func testTransientTruncationIgnored() {
        let t = ResponseTracker()
        let t0 = Date()
        _ = t.ingest(snap("", index: 0), now: t0)
        _ = t.ingest(snap("A one. A two. A three. X", index: 0), now: t0 + 0.2)
        XCTAssertTrue(t.ingest(snap("A one. A tw", index: 0), now: t0 + 0.3).isEmpty)
        XCTAssertEqual(t.currentSentences.count, 3)
    }

    func testStreamingHintDelaysFinalize() {
        let t = ResponseTracker()
        let t0 = Date()
        _ = t.ingest(snap("", index: 0), now: t0)
        _ = t.ingest(snap("Thinking. Still", index: 0, hint: true), now: t0 + 0.1)
        XCTAssertTrue(t.ingest(snap("Thinking. Still", index: 0, hint: true), now: t0 + 10).isEmpty)
        let ev = t.ingest(snap("Thinking. Still", index: 0, hint: false), now: t0 + 10.1)
        XCTAssertTrue(ev.contains { if case .finished = $0 { return true }; return false })
    }
}
