import Foundation
import LexiVoiceCore

/// User preferences persisted in UserDefaults (separate from the vocabulary database).
@MainActor
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    /// Master switch shown in the menu bar. Off = nothing is captured or read.
    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "enabled") } }
    @Published var autoPlay: Bool { didSet { d.set(autoPlay, forKey: "autoPlay") } }
    /// Read the text the user selects with the mouse in any app.
    @Published var readOnDrag: Bool { didSet { d.set(readOnDrag, forKey: "readOnDrag") } }
    /// Languages that are spoken; sentences in other languages are shown but stay silent.
    @Published var spokenLanguages: Set<SpeechLanguage> {
        didSet { d.set(SpeechLanguage.storageList(spokenLanguages), forKey: "spokenLanguages") }
    }
    @Published var speed: Double { didSet { d.set(speed, forKey: "speed") } }
    /// The English voice.
    @Published var engine: String { didSet { d.set(engine, forKey: "engine") } }
    @Published var voice: String { didSet { d.set(voice, forKey: "voice") } }
    /// The Japanese voice.
    @Published var japaneseVoice: VoiceSelection { didSet { d.set(japaneseVoice.storageKey, forKey: "japaneseVoice") } }
    @Published var stopAfterReplay: Bool { didSet { d.set(stopAfterReplay, forKey: "stopAfterReplay") } }
    @Published var codePolicy: SegmenterOptions.CodePolicy { didSet { d.set(codePolicy.rawValue, forKey: "codePolicy") } }
    @Published var tablePolicy: SegmenterOptions.TablePolicy { didSet { d.set(tablePolicy.rawValue, forKey: "tablePolicy") } }
    @Published var announcePlaceholders: Bool { didSet { d.set(announcePlaceholders, forKey: "announcePlaceholders") } }
    @Published var showPanelOnAutoPlay: Bool { didSet { d.set(showPanelOnAutoPlay, forKey: "showPanelOnAutoPlay") } }
    @Published var offlineMode: Bool { didSet { d.set(offlineMode, forKey: "offlineMode") } }
    @Published var disabledProfiles: Set<String> { didSet { d.set(Array(disabledProfiles), forKey: "disabledProfiles") } }
    @Published var disabledApps: Set<String> { didSet { d.set(Array(disabledApps), forKey: "disabledApps") } }
    @Published var enableLocalTestProfile: Bool { didSet { d.set(enableLocalTestProfile, forKey: "enableLocalTestProfile") } }

    init() {
        d.register(defaults: [
            "enabled": true, "readOnDrag": true, "autoPlay": true, "speed": 1.0, "engine": "kokoro", "voice": "af_heart",
            "japaneseVoice": VoiceSelection.defaultJapanese.storageKey, "stopAfterReplay": true,
            "codePolicy": SegmenterOptions.CodePolicy.placeholder.rawValue,
            "tablePolicy": SegmenterOptions.TablePolicy.readRows.rawValue,
            "announcePlaceholders": false, "showPanelOnAutoPlay": true, "offlineMode": true, "enableLocalTestProfile": false,
        ])
        enabled = d.bool(forKey: "enabled")
        readOnDrag = d.bool(forKey: "readOnDrag")
        spokenLanguages = Self.loadSpokenLanguages(d)
        autoPlay = d.bool(forKey: "autoPlay")
        speed = d.double(forKey: "speed")
        engine = d.string(forKey: "engine") ?? "kokoro"
        voice = d.string(forKey: "voice") ?? "af_heart"
        japaneseVoice = VoiceSelection(storageKey: d.string(forKey: "japaneseVoice") ?? "", language: .japanese) ?? .defaultJapanese
        stopAfterReplay = d.bool(forKey: "stopAfterReplay")
        codePolicy = .init(rawValue: d.string(forKey: "codePolicy") ?? "") ?? .placeholder
        tablePolicy = .init(rawValue: d.string(forKey: "tablePolicy") ?? "") ?? .readRows
        announcePlaceholders = d.bool(forKey: "announcePlaceholders")
        showPanelOnAutoPlay = d.bool(forKey: "showPanelOnAutoPlay")
        offlineMode = d.bool(forKey: "offlineMode")
        disabledProfiles = Set(d.stringArray(forKey: "disabledProfiles") ?? [])
        disabledApps = Set(d.stringArray(forKey: "disabledApps") ?? [])
        enableLocalTestProfile = d.bool(forKey: "enableLocalTestProfile")
    }

    /// Reads `spokenLanguages`, migrating the old `englishOnly` switch once:
    /// on → English only; off ("all languages") → English and Japanese. New users get both.
    static func loadSpokenLanguages(_ d: UserDefaults) -> Set<SpeechLanguage> {
        let saved = d.stringArray(forKey: "spokenLanguages")
        let legacy = d.object(forKey: "englishOnly") == nil ? nil : d.bool(forKey: "englishOnly")
        let langs = SpeechLanguage.resolveSpoken(saved: saved, legacyEnglishOnly: legacy)
        if saved == nil {
            d.set(SpeechLanguage.storageList(langs), forKey: "spokenLanguages")
            d.removeObject(forKey: "englishOnly")
        }
        return langs
    }

    var englishVoice: VoiceSelection { VoiceSelection(engine: engine, voice: voice) }

    func toggle(_ lang: SpeechLanguage) {
        if spokenLanguages.contains(lang) { spokenLanguages.remove(lang) } else { spokenLanguages.insert(lang) }
    }

    var segmenterOptions: SegmenterOptions {
        var o = SegmenterOptions()
        o.code = codePolicy
        o.table = tablePolicy
        o.spokenLanguages = spokenLanguages
        return o
    }

    var profiles: [SiteProfile] {
        SiteProfiles.builtIn.map { p in
            var p = p
            if p.id == "local-test" { p.enabled = enableLocalTestProfile } else { p.enabled = !disabledProfiles.contains(p.id) }
            return p
        }
    }
}
