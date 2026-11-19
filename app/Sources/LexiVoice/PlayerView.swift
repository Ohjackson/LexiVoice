import AppKit
import LexiVoiceCore
import SwiftUI

/// Panel-level state shared with the hotkey handler (current transcript selection).
@MainActor
final class PanelState: ObservableObject {
    @Published var selection = ""
    @Published var selectionContext = ""
    @AppStorage("fontSize") var fontSize: Double = 15
}

struct PlayerView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: PlaybackController
    @ObservedObject var server: ServerProcess
    @ObservedObject var settings: AppSettings
    @ObservedObject var capture: CaptureService
    @ObservedObject var panel: PanelState
    var openVocabulary: () -> Void
    var openSettings: () -> Void

    @State private var noteDraft = ""
    @State private var pendingSave: (String, String)?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if player.sentences.isEmpty {
                emptyState
            } else {
                TranscriptView(player: player, fontSize: panel.fontSize,
                               onSelection: { t, c in panel.selection = t; panel.selectionContext = c },
                               onSave: { t, c, withNote in
                                   if withNote { pendingSave = (t, c); noteDraft = "" } else { model.saveWord(t, context: c, source: player.source) }
                               })
            }
            Divider()
            footer
        }
        .frame(minWidth: 380, minHeight: 260)
        .sheet(isPresented: Binding(get: { pendingSave != nil }, set: { if !$0 { pendingSave = nil } })) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Save “\(pendingSave?.0 ?? "")”").font(.headline)
                TextField("Note (meaning, translation, example…)", text: $noteDraft, axis: .vertical).lineLimit(3...6)
                HStack {
                    Spacer()
                    Button("Cancel") { pendingSave = nil }
                    Button("Save") {
                        if let p = pendingSave { model.saveWord(p.0, context: p.1, source: player.source, notes: noteDraft) }
                        pendingSave = nil
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding().frame(width: 360)
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 8, height: 8).help(server.statusText)
                Text(sourceLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Toggle("On", isOn: $settings.enabled).toggleStyle(.switch).controlSize(.mini)
                    .help("Turn LexiVoice on or off (⌃⌥A). While off, nothing is captured or read.")
                Toggle("Auto", isOn: $settings.autoPlay).toggleStyle(.switch).controlSize(.mini)
                    .disabled(!settings.enabled)
                    .help("Automatically read new AI responses")
            }
            HStack(spacing: 4) {
                iconButton("backward.end.fill", "Previous sentence (⌃⌥←)") { player.previous() }
                iconButton(player.state == .playing ? "pause.fill" : "play.fill", "Play / Pause (⌃⌥Space)") { player.togglePlayPause() }
                    .font(.title3)
                iconButton("forward.end.fill", "Next sentence (⌃⌥→)") { player.next() }
                iconButton("repeat.1", "Repeat sentence (⌃⌥R)") { player.repeatCurrent() }
                iconButton("stop.fill", "Stop (⌃⌥.)") { player.stop() }
                Divider().frame(height: 16)
                Menu {
                    ForEach([0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.35, 1.5], id: \.self) { s in
                        Button(String(format: "%.2g×", s) + (s == settings.speed ? "  ✓" : "")) { settings.speed = s }
                    }
                } label: { Text(String(format: "%.2g×", settings.speed)).monospacedDigit() }
                .menuStyle(.borderlessButton).fixedSize().help("Speaking speed")
                voiceMenu
                Spacer()
                iconButton("book", "Vocabulary") { openVocabulary() }
                iconButton("gearshape", "Settings") { openSettings() }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var voiceMenu: some View {
        Menu {
            ForEach(server.engines.filter { $0.id != "kokoro-onnx" && $0.voices.contains { $0.language != .japanese } }) { e in
                Section(e.label + (e.status == "error" ? " — unavailable" : "")) {
                    ForEach(e.voices.filter { $0.language != .japanese }) { v in
                        Button("\(v.name) · \(v.accent) \(v.gender == "male" ? "♂" : v.gender == "female" ? "♀" : "")" + (isCurrent(e.id, v.id) ? "  ✓" : "")) {
                            model.setVoice(VoiceSelection(engine: e.id, voice: v.id))
                        }
                    }
                }
            }
            if !model.japaneseVoices.isEmpty {
                Section("Japanese voice") {
                    ForEach(model.japaneseVoices, id: \.voice.id) { e, v in
                        let sel = VoiceSelection(engine: e.id, voice: v.id, language: .japanese)
                        Button(v.name + (settings.japaneseVoice == sel ? "  ✓" : "")) { model.setJapaneseVoice(sel) }
                    }
                }
            }
            Section("macOS voices (always offline)") {
                ForEach(model.systemVoices.prefix(12)) { v in
                    Button("\(v.name) · \(v.accent) · \(v.note)" + (isCurrent("system", v.id) ? "  ✓" : "")) {
                        model.setVoice(VoiceSelection(engine: "system", voice: v.id))
                    }
                }
            }
        } label: {
            Label(voiceLabel, systemImage: "person.wave.2").labelStyle(.titleAndIcon).lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize().help("Voice and accent")
    }

    private func isCurrent(_ engine: String, _ voice: String) -> Bool { settings.engine == engine && settings.voice == voice }

    private var voiceLabel: String {
        if settings.engine == "system" { return model.systemVoices.first { $0.id == settings.voice }?.name ?? "macOS" }
        return server.engines.first { $0.id == settings.engine }?.voices.first { $0.id == settings.voice }?.name ?? settings.voice
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let t = model.toast ?? player.lastMessage {
                Text(t).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            } else if !capture.trusted {
                Button("Grant Accessibility access to auto-read AI apps…") { AXPermission.request(); AXPermission.openSettings() }
                    .buttonStyle(.link).font(.caption)
            } else {
                Text(stateText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button {
                model.saveWord(panel.selection, context: panel.selectionContext, source: player.source)
            } label: { Label("Save word", systemImage: "bookmark") }
                .disabled(panel.selection.isEmpty)
                .help("Save the selected word or phrase with its sentence (⌘S or ⌃⌥S)")
            Stepper("", value: $panel.fontSize, in: 11...28, step: 1).labelsHidden().help("Text size")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: settings.enabled ? "waveform" : "speaker.slash").font(.largeTitle).foregroundStyle(.secondary)
            Text(settings.enabled ? "Waiting for an AI response" : "LexiVoice is off").font(.headline)
            Text(!settings.enabled ? "Turn on the switch at the top right (or press ⌃⌥A) to read selections and AI responses."
                 : capture.trusted ? capture.statusLine : "Accessibility access is required to detect responses in ChatGPT, Claude and browsers.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Read Clipboard") { model.readClipboard() }
                Button("Read Demo Text") {
                    player.loadText(Self.demo, source: TextSource(app: "Demo"), options: settings.segmenterOptions)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding()
    }

    static let demo = """
    Learning a language takes patience. Listen carefully to each sentence, then repeat it aloud.
    Click any sentence to hear it again, or select an unfamiliar word and press ⌘S to save it.
    """

    private func iconButton(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(width: 22, height: 20) }
            .buttonStyle(.borderless).help(help)
    }

    private var statusColor: Color {
        switch server.status {
        case .settingUp: return .blue
        case .ready: return settings.engine == "system" ? .blue : .green
        case .starting, .loadingModel: return .yellow
        case .failed: return .orange
        case .stopped: return .gray
        }
    }

    private var sourceLabel: String {
        guard let s = player.source else { return "LexiVoice" }
        return s.title.isEmpty ? s.app : "\(s.app) · \(s.title)"
    }

    private var stateText: String {
        let n = player.sentences.count
        let pos = player.currentIndex.map { "\($0 + 1)/\(n)" } ?? "\(n) sentences"
        switch player.state {
        case .idle: return pos
        case .loading: return "Synthesizing… \(pos)"
        case .playing: return "Playing \(pos)"
        case .paused: return "Paused \(pos)"
        case .waiting: return "Waiting for more text… \(pos)"
        }
    }
}
