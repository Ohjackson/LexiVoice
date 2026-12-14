import AppKit
import CoreServices
import SafariServices

/// The Mac side of the Safari extension. The page script sends one message per menu click:
///
///   {action: "save",   word, sentence, url, title}  → opens vocaday://add-word?… (Pickle saves it in the background)
///   {action: "speak",  word}                        → opens lexivoice://speak?text=…
///   {action: "define", word}                        → returns the macOS dictionary entry
///   {action: "status"}                              → whether an app (Pickle) takes vocaday:// links
///
/// Every reply is `{ok: Bool, error?: String, definition?: String, canSave?: Bool}`.
/// Saving needs Pickle, so the menu and the card hide "save" when no app handles `vocaday://`.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        Self.handle(message) { reply in
            let response = NSExtensionItem()
            response.userInfo = [SFExtensionMessageKey: reply]
            context.completeRequest(returningItems: [response], completionHandler: nil)
        }
    }

    static func handle(_ message: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        func text(_ key: String) -> String {
            (message[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text("action") == "status" { return reply(["ok": true, "canSave": canSave]) }
        let word = text("word")
        guard !word.isEmpty else { return reply(["ok": false, "error": "단어를 먼저 선택하세요."]) }

        switch text("action") {
        case "define":
            if let definition = definition(of: word) {
                reply(["ok": true, "definition": definition, "canSave": canSave])
            } else {
                reply(["ok": false, "error": "사전에 없는 단어예요.", "canSave": canSave])
            }
        case "save":
            let url = makeURL("vocaday://add-word", [
                "word": word, "sentence": text("sentence"), "url": text("url"), "title": text("title"),
            ])
            open(url, appName: "Pickle", reply: reply)
        case "speak":
            open(makeURL("lexivoice://speak", ["text": word]), appName: "LexiVoice", reply: reply)
        default:
            reply(["ok": false, "error": "알 수 없는 요청이에요."])
        }
    }

    /// True when an app is registered for `vocaday://` links (Pickle).
    static var canSave: Bool {
        URL(string: "vocaday://add-word").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil
    }

    private static func makeURL(_ base: String, _ query: [String: String]) -> URL? {
        guard var components = URLComponents(string: base) else { return nil }
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // `+` is legal in a query but reads as a space in some parsers.
        let encoded = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components.percentEncodedQuery = encoded
        return components.url
    }

    /// Opens the app in the background so the page keeps focus.
    private static func open(_ url: URL?, appName: String, reply: @escaping ([String: Any]) -> Void) {
        guard let url else { return reply(["ok": false, "error": "요청을 만들지 못했어요."]) }
        guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            return reply(["ok": false, "error": "\(appName) 앱이 설치돼 있지 않아요."])
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(url, configuration: configuration) { _, error in
            if let error {
                reply(["ok": false, "error": "\(appName)을(를) 열지 못했어요. \(error.localizedDescription)"])
            } else {
                reply(["ok": true])
            }
        }
    }

    /// The entry from the first dictionary enabled in the Dictionary app, without the etymology.
    static func definition(of word: String) -> String? {
        let ns = word as NSString
        guard let raw = DCSCopyTextDefinition(nil, ns, CFRange(location: 0, length: ns.length))?
            .takeRetainedValue() as String? else { return nil }
        var entry = raw
        for marker in [" ORIGIN ", " DERIVATIVES ", " PHRASES ", " PHRASAL VERBS "] {
            if let range = entry.range(of: marker) { entry = String(entry[..<range.lowerBound]) }
        }
        entry = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        return entry.isEmpty ? nil : entry
    }
}
