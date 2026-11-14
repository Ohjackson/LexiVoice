import CoreGraphics
import Foundation

/// Decides whether a finished mouse gesture selected text that should be read aloud
/// ("read on drag"): a drag, or a double/triple click (word / paragraph selection).
public struct SelectionTrigger {
    public var minDragDistance: CGFloat = 8
    /// The same text selected again within this window is not re-read (e.g. a click inside the selection).
    public var repeatWindow: TimeInterval = 2.5
    /// Apps whose selections are never read (password managers, keychain).
    public var blockedBundleIDs: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.apple.keychainaccess", "com.apple.Passwords",
        "com.bitwarden.desktop", "app.lexivoice.LexiVoice",
    ]

    private var lastText = ""
    private var lastAt = Date.distantPast

    public init() {}

    public enum Gesture: Equatable { case drag, multiClick, none }

    public func gesture(down: CGPoint, up: CGPoint, clickCount: Int) -> Gesture {
        if clickCount >= 2 { return .multiClick }
        return hypot(up.x - down.x, up.y - down.y) >= minDragDistance ? .drag : .none
    }

    /// Returns the cleaned text to read, or nil if this selection should be ignored.
    public mutating func accept(_ raw: String, bundleID: String, now: Date = Date()) -> String? {
        if blockedBundleIDs.contains(bundleID) { return nil }
        let text = raw.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.rangeOfCharacter(from: .letters) != nil else { return nil }
        if text == lastText && now.timeIntervalSince(lastAt) < repeatWindow { return nil }
        lastText = text
        lastAt = now
        return text
    }
}
