import Foundation

/// How to find AI responses inside an app or website. Matching uses the DOM class list that
/// WebKit and Chromium expose through the accessibility attribute `AXDOMClassList`.
/// Profiles are data so they can be updated without code changes when sites change their markup.
public struct SiteProfile: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Web hosts (suffix match) this profile applies to inside browsers.
    public var hosts: [String]
    /// Desktop apps that are dedicated AI clients (whole app is the site).
    public var bundleIDs: [String]
    /// An element whose class list contains any of these tokens/substrings is an assistant response.
    public var responseMarkers: [String]
    /// Elements (or ancestors) with these markers are never read (e.g. the user's own messages).
    public var excludeMarkers: [String]
    public var enabled: Bool = true
    /// A group whose direct child is a heading containing one of these strings is an assistant turn.
    /// Sites label each turn with a screen-reader-only heading ("ChatGPT said:", Korean "ChatGPT의 말:"),
    /// which survives redesigns that rename or hash the CSS classes.
    public var assistantHeadings: [String]?

    public init(id: String, name: String, hosts: [String], bundleIDs: [String], responseMarkers: [String], excludeMarkers: [String] = [],
                assistantHeadings: [String]? = nil, enabled: Bool = true) {
        self.id = id; self.name = name; self.hosts = hosts; self.bundleIDs = bundleIDs
        self.responseMarkers = responseMarkers; self.excludeMarkers = excludeMarkers
        self.assistantHeadings = assistantHeadings; self.enabled = enabled
    }

    public func matches(host: String) -> Bool {
        let h = host.lowercased()
        return hosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    public func isResponse(classList: [String]) -> Bool {
        guard !classList.isEmpty else { return false }
        if classList.contains(where: { c in excludeMarkers.contains { c.contains($0) } }) { return false }
        return classList.contains { c in responseMarkers.contains { m in c == m || c.contains(m) } }
    }

    public func isExcluded(classList: [String]) -> Bool {
        classList.contains { c in excludeMarkers.contains { c.contains($0) } }
    }
}

public enum SiteProfiles {
    /// Selectors cross-checked against vox-reader (MIT) `[data-message-author-role="assistant"] .markdown`,
    /// `.font-claude-response`, Gemini `model-response`/`.markdown`. Verify with Diagnostics → AX dump.
    public static let builtIn: [SiteProfile] = [
        SiteProfile(id: "chatgpt", name: "ChatGPT", hosts: ["chatgpt.com", "chat.openai.com"],
                    bundleIDs: ["com.openai.chat", "com.openai.codex"],
                    responseMarkers: ["markdown"], excludeMarkers: ["user-message", "whitespace-pre-wrap"],
                    assistantHeadings: ["ChatGPT"]),
        SiteProfile(id: "claude", name: "Claude", hosts: ["claude.ai"],
                    bundleIDs: ["com.anthropic.claudefordesktop"],
                    responseMarkers: ["font-claude-response", "font-claude-message"], excludeMarkers: ["font-user-message"]),
        SiteProfile(id: "gemini", name: "Gemini", hosts: ["gemini.google.com"], bundleIDs: [],
                    responseMarkers: ["model-response-text", "markdown"], excludeMarkers: ["user-query"]),
        SiteProfile(id: "perplexity", name: "Perplexity", hosts: ["perplexity.ai"], bundleIDs: ["ai.perplexity.mac"],
                    responseMarkers: ["prose"], excludeMarkers: []),
        SiteProfile(id: "deepseek", name: "DeepSeek", hosts: ["chat.deepseek.com"], bundleIDs: [],
                    responseMarkers: ["ds-markdown"], excludeMarkers: []),
        SiteProfile(id: "mistral", name: "Le Chat", hosts: ["chat.mistral.ai"], bundleIDs: [],
                    responseMarkers: ["markdown-container", "prose"], excludeMarkers: []),
        SiteProfile(id: "copilot", name: "Copilot", hosts: ["copilot.microsoft.com"], bundleIDs: [],
                    responseMarkers: ["ai-message"], excludeMarkers: ["user-message"]),
        SiteProfile(id: "local-test", name: "Local test page", hosts: ["localhost", "127.0.0.1"], bundleIDs: [],
                    responseMarkers: ["markdown"], excludeMarkers: ["user-message"], enabled: false),
    ]

    /// Browsers whose web content is inspected only on allow-listed hosts.
    public static let browsers: [String: String] = [
        "com.apple.Safari": "Safari",
        "com.apple.SafariTechnologyPreview": "Safari TP",
        "com.google.Chrome": "Chrome",
        "com.google.Chrome.canary": "Chrome Canary",
        "company.thebrowser.Browser": "Arc",
        "com.microsoft.edgemac": "Edge",
        "com.brave.Browser": "Brave",
        "org.chromium.Chromium": "Chromium",
    ]

    /// Electron/Chromium-based desktop apps need AXManualAccessibility to expose web content.
    public static let chromiumBased: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "company.thebrowser.Browser", "com.microsoft.edgemac",
        "com.brave.Browser", "org.chromium.Chromium", "com.anthropic.claudefordesktop", "com.openai.codex",
    ]
}
