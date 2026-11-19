import AppKit
import LexiVoiceCore
import SwiftUI

/// "How to Use LexiVoice": shown once on first launch and from the menu bar menu afterwards.
/// Covers the Accessibility grant, a test sentence, the four ways to use the app and the shortcuts.
struct GuideView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var server: ServerProcess
    @ObservedObject var capture: CaptureService
    var shortcuts: [(String, String)]
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    setupSection
                    stepsSection
                    shortcutSection
                }
                .padding(24)
            }
            Divider()
            HStack {
                Text("Open this guide again from the menu bar: How to Use LexiVoice…")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .frame(width: 540, height: 660)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to LexiVoice").font(.title2.bold())
                Text("Hear English and Japanese text read aloud, sentence by sentence, each with a voice of its language, while you read AI answers. Everything runs on this Mac.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: setup

    private var setupSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                row(ok: capture.trusted,
                    title: capture.trusted ? "Accessibility access is on" : "Allow Accessibility access",
                    detail: capture.trusted
                        ? "LexiVoice reads text from other apps through macOS Accessibility. It only reads what you select and new AI answers, and nothing leaves your Mac."
                        : "System Settings › Privacy & Security › Accessibility is open. Turn on the switch next to LexiVoice; this check turns green by itself. LexiVoice only reads what you select and new AI answers, and nothing leaves your Mac.") {
                    if !capture.trusted {
                        Button("Open Settings Again") { AXPermission.request(); AXPermission.openSettings() }
                    }
                }
                Divider()
                row(ok: server.status == .ready, title: voiceTitle, detail: server.statusText) {
                    Button("Play Test Sentence") {
                        model.player.loadText("Hello! LexiVoice is ready. Select any English text and I will read it to you.",
                                              source: TextSource(app: "LexiVoice"), options: model.settings.segmenterOptions)
                    }
                    .disabled(server.status != .ready)
                }
            }
            .padding(6)
        } label: { Label("Before you start", systemImage: "checklist") }
    }

    private var voiceTitle: String {
        switch server.status {
        case .ready: return "The voice is ready"
        case .settingUp: return "Setting up the voice (first launch only)"
        case .failed: return "The voice could not start"
        default: return "Starting the voice…"
        }
    }

    private func row<Accessory: View>(ok: Bool, title: String, detail: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? .green : .orange).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory()
        }
    }

    // MARK: how to use

    private static let steps: [(icon: String, title: String, detail: String)] = [
        ("power.circle", "Turn it on or off",
         "Click the waveform icon in the menu bar, or press ⌃⌥A. While it is off, nothing is captured or read."),
        ("text.cursor", "Select text to hear it",
         "Drag over English or Japanese text in any app, or double- or triple-click. Reading starts from what you selected. Text in other languages stays silent (choose languages under Spoken Languages in the menu)."),
        ("sparkles", "AI answers read themselves",
         "New answers in ChatGPT, Claude and browsers are read automatically while their window is visible. Turn this off with Auto-read AI Responses in the menu."),
        ("book.closed", "Study with the player",
         "Press ⌘; (or ⌃⌥P) to show or hide the player. Click a sentence to hear it again. Select a word and press ⌘S to save it with its sentence to Vocabulary."),
    ]

    private var stepsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: s.icon).font(.title3).foregroundStyle(.tint).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(i + 1). \(s.title)").font(.headline)
                            Text(s.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(6)
        } label: { Label("How to use", systemImage: "hand.point.up.left") }
    }

    // MARK: shortcuts

    private var shortcutSection: some View {
        GroupBox {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, s in
                    GridRow {
                        Text(s.1).font(.body.monospaced()).gridColumnAlignment(.trailing)
                        Text(s.0)
                    }
                }
                GridRow {
                    Text("⌘S").font(.body.monospaced()).gridColumnAlignment(.trailing)
                    Text("Save the selected word (in the player)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        } label: { Label("Shortcuts (work in every app)", systemImage: "keyboard") }
    }
}
