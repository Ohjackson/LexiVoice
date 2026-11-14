import CoreGraphics
import XCTest
@testable import LexiVoiceCore

/// Chromium-style trees: no DOM classes, turns are sibling groups inside the main landmark.
final class GrowthDetectorTests: XCTestCase {
    struct Turn { var paragraphs: [String] }

    func page(_ turns: [Turn], composer: String = "", footer: Bool = false) -> FakeNode {
        var y: CGFloat = 0
        let turnNodes: [FakeNode] = turns.map { t in
            group([], t.paragraphs.map { p in y += 20; return group([], [text(p, y: y)]) })
        }
        let main = FakeNode(role: "AXGroup", subrole: "AXLandmarkMain", children: [
            group([], turnNodes),
            footer ? group([], [text("ChatGPT can make mistakes. Check important info.", y: 880)]) : group([], []),
            FakeNode(role: "AXTextArea", stringValue: composer, children: [text(composer, y: 900)]),
            FakeNode(role: "AXButton", children: [text("Send", y: 900)]),
        ])
        let nav = FakeNode(role: "AXGroup", subrole: "AXLandmarkNavigation", children: [text("Chat history title", y: 0)])
        return FakeNode(role: "AXWebArea", url: "https://claude.ai/chat/1", children: [nav, main])
    }

    func feed(_ d: GrowthDetector, _ n: FakeNode) -> GrowthDetector.Output? {
        d.ingest(ResponseLocator.conversationBlocks(in: ResponseLocator.conversationRoot(in: n)))
    }

    func testConversationBlocksSkipNavigationComposerAndHiddenHeadings() {
        let web = FakeNode(role: "AXWebArea", children: [
            FakeNode(role: "AXGroup", subrole: "AXLandmarkNavigation", children: [text("Old chat", y: 0)]),
            FakeNode(role: "AXGroup", subrole: "AXLandmarkMain", children: [
                FakeNode(role: "AXHeading", children: [text("ChatGPT said:", y: 10)]),
                group([], [text("Answer text.", y: 20)]),
                FakeNode(role: "AXTextArea", children: [text("draft prompt being typed", y: 30)]),
            ]),
        ])
        let b = ResponseLocator.conversationBlocks(in: ResponseLocator.conversationRoot(in: web)).map(\.block.text)
        XCTAssertEqual(b, ["Answer text."])
    }

    func testOnlyStreamingResponseIsReportedNeverPromptOrHistory() {
        let d = GrowthDetector()
        var turns = [Turn(paragraphs: ["Old private prompt"]), Turn(paragraphs: ["Old answer already on screen."])]
        XCTAssertNil(feed(d, page(turns)))                 // baseline
        for _ in 0..<3 { XCTAssertNil(feed(d, page(turns))) }   // quiet
        // Typing in the composer changes nothing we read.
        XCTAssertNil(feed(d, page(turns, composer: "my new question")))
        // Prompt appears (all at once) together with the first chunk of the answer.
        turns += [Turn(paragraphs: ["PRIVATE new question"]), Turn(paragraphs: ["Here"])]
        XCTAssertNil(feed(d, page(turns)))
        turns[3].paragraphs[0] = "Here is the"
        let o1 = feed(d, page(turns))
        XCTAssertEqual(o1?.blocks.map(\.text), ["Here is the"])
        turns[3].paragraphs[0] = "Here is the answer."
        turns[3].paragraphs.append("Second")
        let o2 = feed(d, page(turns))
        XCTAssertEqual(o2?.blocks.map(\.text), ["Here is the answer.", "Second"])
        XCTAssertEqual(o2?.responseIndex, o1?.responseIndex)
        XCTAssertFalse(o2!.blocks.contains { $0.text.contains("PRIVATE") || $0.text.contains("Old") })
    }

    func testPromptThenDelayedAnswerAndSecondResponse() {
        let d = GrowthDetector()
        var turns = [Turn(paragraphs: ["Q0"]), Turn(paragraphs: ["A0."])]
        _ = feed(d, page(turns))
        turns.append(Turn(paragraphs: ["PRIVATE question 1"]))
        XCTAssertNil(feed(d, page(turns)))
        for _ in 0..<4 { XCTAssertNil(feed(d, page(turns))) }   // "thinking"
        turns.append(Turn(paragraphs: ["One"]))
        XCTAssertNil(feed(d, page(turns)))                     // whole block appeared: not yet streaming
        turns[3].paragraphs[0] = "One two"
        let first = feed(d, page(turns))
        XCTAssertEqual(first?.blocks.map(\.text), ["One two"])
        for _ in 0..<4 { _ = feed(d, page(turns)) }
        turns += [Turn(paragraphs: ["PRIVATE question 2"]), Turn(paragraphs: ["Next"])]
        _ = feed(d, page(turns))
        turns[5].paragraphs[0] = "Next answer"
        let second = feed(d, page(turns))
        XCTAssertEqual(second?.blocks.map(\.text), ["Next answer"])
        XCTAssertEqual(second!.responseIndex, first!.responseIndex + 1)
    }

    func testLoadingAConversationIsNotRead() {
        let d = GrowthDetector()
        _ = feed(d, page([Turn(paragraphs: ["Conversation A"])]))
        // Switch conversation: content replaced, then rendered progressively in whole blocks.
        var turns = [Turn(paragraphs: ["Conversation B prompt"])]
        XCTAssertNil(feed(d, page(turns)))
        turns.append(Turn(paragraphs: ["B answer one.", "B answer two."]))
        XCTAssertNil(feed(d, page(turns)))
        turns.append(Turn(paragraphs: ["B follow-up"]))
        XCTAssertNil(feed(d, page(turns)))
        XCTAssertNil(feed(d, page(turns)))
    }

    func testFirstMessageInEmptyConversation() {
        let d = GrowthDetector()
        _ = feed(d, page([]))
        var turns = [Turn(paragraphs: ["PRIVATE first question"]), Turn(paragraphs: ["Hel"])]
        XCTAssertNil(feed(d, page(turns)))
        turns[1].paragraphs[0] = "Hello there"
        XCTAssertEqual(feed(d, page(turns))?.blocks.map(\.text), ["Hello there"])
    }

    func testTrackerTreatsGrowthSnapshotsAsLive() {
        let t = ResponseTracker()
        let snap = ResponseSnapshot(sourceKey: "w", responseIndex: 1, blocks: [TextBlock(.paragraph, "Hello there. More")],
                                    source: .manual, observedGrowing: true)
        let ev = t.ingest(snap)
        guard case .newResponse(_, _, _, let live)? = ev.first else { return XCTFail("\(ev)") }
        XCTAssertTrue(live)
    }

    func testGrowthAboveFixedFooterIsDetected() {
        let d = GrowthDetector()
        var turns = [Turn(paragraphs: ["Old prompt"]), Turn(paragraphs: ["Old answer."])]
        for _ in 0..<4 { XCTAssertNil(feed(d, page(turns, footer: true))) }
        turns += [Turn(paragraphs: ["PRIVATE question"]), Turn(paragraphs: ["Sure"])]
        XCTAssertNil(feed(d, page(turns, footer: true)))
        turns[3].paragraphs[0] = "Sure, here"
        XCTAssertEqual(feed(d, page(turns, footer: true))?.blocks.map(\.text), ["Sure, here"])
        turns[3].paragraphs[0] = "Sure, here it is."
        turns[3].paragraphs.append("More")
        let o = feed(d, page(turns, footer: true))
        XCTAssertEqual(o?.blocks.map(\.text), ["Sure, here it is.", "More"])
    }

    func testEmptyConversationWithFooter() {
        let d = GrowthDetector()
        _ = feed(d, page([], footer: true))
        var turns = [Turn(paragraphs: ["PRIVATE first"]), Turn(paragraphs: ["Hi"])]
        XCTAssertNil(feed(d, page(turns, footer: true)))
        turns[1].paragraphs[0] = "Hi there"
        XCTAssertEqual(feed(d, page(turns, footer: true))?.blocks.map(\.text), ["Hi there"])
    }
}

final class SelectionTriggerTests: XCTestCase {
    func testGestures() {
        let t = SelectionTrigger()
        XCTAssertEqual(t.gesture(down: .zero, up: CGPoint(x: 3, y: 2), clickCount: 1), .none)
        XCTAssertEqual(t.gesture(down: .zero, up: CGPoint(x: 40, y: 0), clickCount: 1), .drag)
        XCTAssertEqual(t.gesture(down: .zero, up: .zero, clickCount: 2), .multiClick)
    }

    func testAcceptFiltersBlockedAppsRepeatsAndNonText() {
        var t = SelectionTrigger()
        let now = Date()
        XCTAssertNil(t.accept("secret", bundleID: "com.1password.1password", now: now))
        XCTAssertNil(t.accept("  12345 ", bundleID: "com.apple.TextEdit", now: now))
        XCTAssertEqual(t.accept("  Hello world. ", bundleID: "com.apple.TextEdit", now: now), "Hello world.")
        XCTAssertNil(t.accept("Hello world.", bundleID: "com.apple.TextEdit", now: now.addingTimeInterval(1)))
        XCTAssertEqual(t.accept("Hello world.", bundleID: "com.apple.TextEdit", now: now.addingTimeInterval(5)), "Hello world.")
    }
}
