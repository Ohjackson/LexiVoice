import Foundation

/// A point-in-time capture of the latest AI response in one window.
public struct ResponseSnapshot: Sendable {
    /// Identifies the window/tab being watched (e.g. "pid:1234/win:Claude").
    public var sourceKey: String
    /// Index of the latest assistant response in the conversation (count - 1).
    public var responseIndex: Int
    public var blocks: [TextBlock]
    public var source: TextSource
    /// Optional hint from the capture layer that generation is still running (e.g. a Stop button exists).
    public var isStreamingHint: Bool?
    /// The capture layer saw this response's text growing (growth-based detection), so it is live.
    public var observedGrowing: Bool

    public init(sourceKey: String, responseIndex: Int, blocks: [TextBlock], source: TextSource, isStreamingHint: Bool? = nil,
                observedGrowing: Bool = false) {
        self.observedGrowing = observedGrowing
        self.sourceKey = sourceKey
        self.responseIndex = responseIndex
        self.blocks = blocks
        self.source = source
        self.isStreamingHint = isStreamingHint
    }
}

public enum TrackerEvent: Equatable, Sendable {
    /// A different response is now the latest. `live` = it is being generated now (eligible for auto-play).
    case newResponse(id: UUID, source: TextSource, sentences: [Sentence], live: Bool)
    /// A previously non-live response started growing (we were attached mid-stream).
    case becameLive(id: UUID)
    case appended(id: UUID, sentences: [Sentence])
    /// Sentences from `from` onwards changed (edit / regenerate / re-render). `sentences` is the full new list.
    case revised(id: UUID, from: Int, sentences: [Sentence])
    case finished(id: UUID)
}

/// Turns a stream of snapshots into de-duplicated, ordered sentence events.
/// Pure logic; time is injected for deterministic tests.
public final class ResponseTracker {
    public struct Config: Sendable {
        public var finalizeAfter: TimeInterval = 1.4
        public var options = SegmenterOptions()
        public init() {}
    }

    struct Current {
        var id = UUID()
        var sourceKey: String
        var responseIndex: Int
        var source: TextSource
        var textLength: Int
        var sentences: [Sentence]
        var live: Bool
        var final: Bool
        var lastChange: Date
    }

    public var config: Config
    private var current: Current?
    private var lastBlocks: [TextBlock] = []
    /// Last response count seen per source, to recognise "a new message just appeared".
    private var lastIndexBySource: [String: (index: Int, title: String, url: String)] = [:]
    /// Text length last seen per source, to tell whether another window's response is growing.
    private var lastLengthBySource: [String: Int] = [:]

    public init(config: Config = .init()) { self.config = config }

    public var currentID: UUID? { current?.id }
    public var currentSentences: [Sentence] { current?.sentences ?? [] }
    public var isLive: Bool { current?.live ?? false }

    public func reset() {
        current = nil
        lastBlocks = []
        lastIndexBySource.removeAll()
        lastLengthBySource.removeAll()
    }

    private static func length(_ blocks: [TextBlock]) -> Int { blocks.reduce(0) { $0 + $1.text.count } }

    public func ingest(_ snap: ResponseSnapshot, now: Date = Date()) -> [TrackerEvent] {
        var events: [TrackerEvent] = []
        let len = Self.length(snap.blocks)
        let prevSeen = lastIndexBySource[snap.sourceKey]
        let prevLength = lastLengthBySource[snap.sourceKey]
        lastIndexBySource[snap.sourceKey] = (snap.responseIndex, snap.source.title, snap.source.url)
        lastLengthBySource[snap.sourceKey] = len

        // Several windows are scanned in turn (the front app every 0.35 s, other visible ones every ~1.4 s).
        // Another window takes over only when something new happens there: a message that just appeared,
        // or its latest response growing. Otherwise the response being read keeps going.
        var takeOverLive = false
        if let c = current, c.sourceKey != snap.sourceKey {
            let newMessage = prevSeen.map { snap.responseIndex == $0.index + 1 } ?? false
            let sameResponse = prevSeen?.index == snap.responseIndex
            let growing = sameResponse && (prevLength.map { len > $0 } ?? false)
            guard newMessage || growing else { return events }
            takeOverLive = true
        }

        let isDifferentResponse: Bool = {
            guard let c = current else { return true }
            return c.sourceKey != snap.sourceKey || c.responseIndex != snap.responseIndex
        }()

        if isDifferentResponse {
            // A brand-new message in the same conversation (count grew by one, same window title/url) is live.
            // Anything else (first attach, conversation switch, other window) starts as history and only becomes
            // live if we then observe it growing.
            var live = snap.observedGrowing || takeOverLive
            if let p = prevSeen, snap.responseIndex == p.index + 1, p.url == snap.source.url || snap.source.url.isEmpty {
                live = true
            }
            let seg = SentenceSegmenter.segment(snap.blocks, isFinal: false, options: config.options)
            current = Current(sourceKey: snap.sourceKey, responseIndex: snap.responseIndex, source: snap.source,
                              textLength: len, sentences: seg.sentences, live: live, final: false, lastChange: now)
            lastBlocks = snap.blocks
            events.append(.newResponse(id: current!.id, source: snap.source, sentences: seg.sentences, live: live))
            return events
        }

        guard var c = current else { return events }
        c.source = snap.source

        if snap.blocks == lastBlocks {
            // No change: finalize after a quiet period (or immediately if capture says streaming stopped).
            let quiet = now.timeIntervalSince(c.lastChange) >= config.finalizeAfter
            if !c.final && (quiet || snap.isStreamingHint == false) && !(snap.isStreamingHint ?? false) {
                let seg = SentenceSegmenter.segment(snap.blocks, isFinal: true, options: config.options)
                let extra = Array(seg.sentences.dropFirst(c.sentences.count))
                if seg.sentences.count >= c.sentences.count && zip(seg.sentences, c.sentences).allSatisfy({ $0.display == $1.display }) {
                    if !extra.isEmpty { events.append(.appended(id: c.id, sentences: extra)) }
                } else {
                    events.append(.revised(id: c.id, from: firstDivergence(c.sentences, seg.sentences), sentences: seg.sentences))
                }
                c.sentences = seg.sentences
                c.final = true
                events.append(.finished(id: c.id))
            }
            current = c
            return events
        }

        // Text changed.
        let grew = len > c.textLength
        lastBlocks = snap.blocks
        c.lastChange = now
        let seg = SentenceSegmenter.segment(snap.blocks, isFinal: false, options: config.options)
        let d = firstDivergence(c.sentences, seg.sentences)

        if c.final {
            // Content changed after we considered it done (e.g. user edited & regenerated in place).
            c.final = false
        }
        if !c.live && grew {
            c.live = true
            events.append(.becameLive(id: c.id))
        }

        if d >= c.sentences.count {
            let extra = Array(seg.sentences.dropFirst(c.sentences.count))
            if !extra.isEmpty { events.append(.appended(id: c.id, sentences: extra)) }
            c.sentences = seg.sentences
        } else if d >= seg.sentences.count {
            // New list is a strict prefix of the old one (transient re-render / truncation): keep what we have.
        } else {
            events.append(.revised(id: c.id, from: d, sentences: seg.sentences))
            c.sentences = seg.sentences
        }
        c.textLength = len
        current = c
        return events
    }

    func firstDivergence(_ a: [Sentence], _ b: [Sentence]) -> Int {
        var i = 0
        while i < a.count, i < b.count, a[i].display == b[i].display { i += 1 }
        return i
    }
}
