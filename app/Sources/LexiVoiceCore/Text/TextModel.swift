import Foundation

/// Structural kind of a block of response text. Produced by AX capture or by the markdown parser.
public enum BlockKind: String, Codable, Sendable {
    case paragraph, heading, listItem, quote, code, table
}

public struct TextBlock: Equatable, Sendable {
    public var kind: BlockKind
    public var text: String
    public init(_ kind: BlockKind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

/// One unit of playback.
public struct Sentence: Identifiable, Equatable, Sendable {
    /// Position in the response (0-based). Stable while earlier text is unchanged.
    public let id: Int
    /// Text shown in the transcript.
    public let display: String
    /// Text sent to the TTS engine (normalised; may differ from display).
    public let spoken: String
    /// True for placeholders such as "[code block]" that are shown but not necessarily read.
    public let isPlaceholder: Bool
    public let blockKind: BlockKind
    /// Index of the source block; the transcript starts a new paragraph when it changes.
    public let blockIndex: Int
    /// Language the sentence is spoken in (picks the voice). Nil when it is not a spoken language.
    public let language: SpeechLanguage?

    public init(id: Int, display: String, spoken: String, isPlaceholder: Bool = false, blockKind: BlockKind = .paragraph, blockIndex: Int = 0,
                language: SpeechLanguage? = .english) {
        self.id = id
        self.language = language
        self.blockIndex = blockIndex
        self.display = display
        self.spoken = spoken
        self.isPlaceholder = isPlaceholder
        self.blockKind = blockKind
    }
}

/// Where a piece of text came from. Never contains page content beyond titles/URLs of AI sites.
public struct TextSource: Equatable, Sendable, Codable {
    public var app: String        // e.g. "Claude", "Safari"
    public var bundleID: String
    public var title: String      // window / tab title
    public var url: String        // web URL when known (only for allow-listed AI sites)
    public init(app: String, bundleID: String = "", title: String = "", url: String = "") {
        self.app = app
        self.bundleID = bundleID
        self.title = title
        self.url = url
    }
    public static let manual = TextSource(app: "LexiVoice", bundleID: "", title: "Manual", url: "")
}
