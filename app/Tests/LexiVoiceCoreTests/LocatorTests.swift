import CoreGraphics
import XCTest
@testable import LexiVoiceCore

struct FakeNode: AXNodeLike {
    var role: String
    var subrole: String = ""
    var classList: [String] = []
    var stringValue: String = ""
    var url: String = ""
    var frame: CGRect? = nil
    var children: [FakeNode] = []
}

func text(_ s: String, y: CGFloat) -> FakeNode { FakeNode(role: "AXStaticText", stringValue: s, frame: CGRect(x: 0, y: y, width: 300, height: 18)) }
func group(_ cls: [String] = [], _ kids: [FakeNode]) -> FakeNode { FakeNode(role: "AXGroup", classList: cls, children: kids) }

final class LocatorTests: XCTestCase {
    let chatgpt = SiteProfiles.builtIn.first { $0.id == "chatgpt" }!
    let claude = SiteProfiles.builtIn.first { $0.id == "claude" }!

    func conversation() -> FakeNode {
        let user1 = group(["whitespace-pre-wrap"], [text("My secret question about markdown", y: 0)])
        let a1 = group(["markdown", "prose"], [group([], [text("First answer.", y: 20)])])
        let user2 = group(["whitespace-pre-wrap"], [text("Second private question", y: 40)])
        let a2 = group(["markdown", "prose"], [
            FakeNode(role: "AXHeading", children: [text("Overview", y: 60)]),
            group([], [text("Use the ", y: 80), FakeNode(role: "AXLink", children: [text("docs", y: 80)]), text(" today. It helps.", y: 80)]),
            FakeNode(role: "AXList", children: [
                FakeNode(role: "AXGroup", subrole: "AXListItem", children: [text("Step one", y: 100)]),
                FakeNode(role: "AXGroup", subrole: "AXListItem", children: [text("Step two", y: 120)]),
            ]),
            group(["overflow-y-auto"], [FakeNode(role: "AXButton", children: [text("Copy code", y: 140)]),
                                        group(["hljs", "language-python"], [text("print(1)\nprint(2)", y: 160)])]),
            FakeNode(role: "AXTable", children: [
                FakeNode(role: "AXRow", children: [FakeNode(role: "AXCell", children: [text("Name", y: 200)]), FakeNode(role: "AXCell", children: [text("Age", y: 200)])]),
                FakeNode(role: "AXRow", children: [FakeNode(role: "AXCell", children: [text("Ann", y: 220)]), FakeNode(role: "AXCell", children: [text("30", y: 220)])]),
            ]),
            group([], [text("Done.", y: 240)]),
        ])
        let web = FakeNode(role: "AXWebArea", url: "https://chatgpt.com/c/abc", children: [group([], [user1, a1, user2, a2])])
        return FakeNode(role: "AXWindow", children: [group([], [web])])
    }

    func testFindsWebAreaAndOnlyAssistantResponses() {
        let win = conversation()
        let web = ResponseLocator.findWebArea(in: win)
        XCTAssertEqual(web?.url, "https://chatgpt.com/c/abc")
        let rs = ResponseLocator.responses(in: web!, profile: chatgpt)
        XCTAssertEqual(rs.count, 2)
        // user messages never contribute text
        let all = rs.flatMap { ResponseLocator.blocks(from: $0) }.map(\.text).joined(separator: " ")
        XCTAssertFalse(all.contains("secret"))
        XCTAssertFalse(all.contains("private"))
    }

    func testBlocksStructure() {
        let web = ResponseLocator.findWebArea(in: conversation())!
        let last = ResponseLocator.responses(in: web, profile: chatgpt).last!
        let b = ResponseLocator.blocks(from: last)
        XCTAssertEqual(b.map(\.kind), [.heading, .paragraph, .listItem, .listItem, .code, .table, .paragraph])
        XCTAssertEqual(b[1].text, "Use the docs today. It helps.")
        XCTAssertEqual(b[4].text, "print(1)\nprint(2)")
        XCTAssertEqual(b[5].text, "| Name | Age |\n| Ann | 30 |")
        let sents = SentenceSegmenter.segment(b, isFinal: true).sentences.map(\.display)
        XCTAssertEqual(sents, ["Overview", "Use the docs today.", "It helps.", "Step one", "Step two", "[code block]", "Name, Age", "Ann, 30", "Done."])
    }

    /// ChatGPT 2026 markup: hashed class names, each turn labelled by a hidden "You said:" / "ChatGPT said:" heading.
    func testChatGPTTurnsByHiddenHeading() {
        func srHeading(_ s: String) -> FakeNode { FakeNode(role: "AXHeading", classList: ["sr-only", "m-0"], children: [text(s, y: 0)]) }
        let user = group(["BQZwFn7g"], [srHeading("You said:"), group(["text-size-chat", "whitespace-pre-wrap"], [text("My private question", y: 10)]),
                                        FakeNode(role: "AXButton", children: [text("Edit", y: 12)])])
        let answer = group(["BQZwFn7g"], [srHeading("ChatGPT said:"),
                                          group(["kDAqPLZc", "dOmvsSM7"], [text("First sentence here.", y: 20)]),
                                          group(["kDAqPLZc", "dOmvsSM7"], [text("Second one.", y: 40)]),
                                          group([], [FakeNode(role: "AXButton", children: [text("Copy", y: 60)])])])
        let user2 = group(["BQZwFn7g"], [srHeading("나의 말:"), group(["whitespace-pre-wrap"], [text("질문", y: 80)])])
        let answer2 = group(["BQZwFn7g"], [srHeading("ChatGPT의 말:"), group(["kDAqPLZc"], [text("Korean UI answer.", y: 100)])])
        let web = FakeNode(role: "AXWebArea", url: "https://chatgpt.com/c/x",
                           children: [group(["thread-scroll-container"], [user, answer, user2, answer2])])
        let rs = ResponseLocator.responses(in: web, profile: chatgpt)
        XCTAssertEqual(rs.count, 2)
        XCTAssertEqual(ResponseLocator.blocks(from: rs[0]).map(\.text), ["First sentence here.", "Second one."])
        XCTAssertEqual(ResponseLocator.blocks(from: rs[1]).map(\.text), ["Korean UI answer."])
        let all = rs.flatMap { ResponseLocator.blocks(from: $0) }.map(\.text).joined(separator: " ")
        XCTAssertFalse(all.contains("private"))
        XCTAssertFalse(all.contains("said"))
    }

    func testClaudeExclusion() {
        let user = group(["font-user-message"], [text("hidden", y: 0)])
        let resp = group(["font-claude-response"], [group([], [text("Visible answer.", y: 20)])])
        let web = FakeNode(role: "AXWebArea", url: "https://claude.ai/chat/1", children: [user, resp])
        let rs = ResponseLocator.responses(in: web, profile: claude)
        XCTAssertEqual(rs.count, 1)
        XCTAssertEqual(ResponseLocator.blocks(from: rs[0]).map(\.text), ["Visible answer."])
    }

    func testHostMatching() {
        XCTAssertTrue(chatgpt.matches(host: "chatgpt.com"))
        XCTAssertTrue(claude.matches(host: "claude.ai"))
        XCTAssertFalse(claude.matches(host: "notclaude.ai"))
        XCTAssertFalse(chatgpt.matches(host: "mail.google.com"))
    }
}

final class WebAreaSelectionTests: XCTestCase {
    func testSkipsEmptyOverlayWebArea() {
        let overlay = FakeNode(role: "AXWebArea", url: "overlay", children: [FakeNode(role: "AXGroup", subrole: "AXEmptyGroup")])
        let real = FakeNode(role: "AXWebArea", url: "real", children: [group([], [text("Hi", y: 0)])])
        let win = FakeNode(role: "AXWindow", children: [group([], [FakeNode(role: "AXScrollArea", children: [overlay])]),
                                                        group([], [group([], [FakeNode(role: "AXScrollArea", children: [real])])])])
        XCTAssertEqual(ResponseLocator.findWebArea(in: win)?.url, "real")
        XCTAssertEqual(ResponseLocator.findWebArea(in: FakeNode(role: "AXWindow", children: [overlay]))?.url, "overlay")
    }
}
