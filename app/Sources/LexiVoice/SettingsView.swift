import AppKit
import LexiVoiceCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var server: ServerProcess
    @ObservedObject var capture: CaptureService
    var shortcuts: [(String, String)]

    var body: some View {
        TabView {
            Form {
                Toggle("LexiVoice on (menu bar switch, ⌃⌥A)", isOn: $settings.enabled)
                Toggle("Automatically read new AI responses", isOn: $settings.autoPlay)
                Toggle("Read text I select with the mouse (drag, double or triple click)", isOn: $settings.readOnDrag)
                LabeledContent("Spoken languages") {
                    HStack {
                        ForEach(SpeechLanguage.allCases, id: \.self) { lang in
                            Toggle(lang.displayName, isOn: Binding(get: { settings.spokenLanguages.contains(lang) },
                                                                    set: { _ in settings.toggle(lang) }))
                        }
                    }
                }
                .help("Each sentence is read with the voice of its language. Other languages are shown but stay silent.")
                Picker("Japanese voice", selection: Binding(get: { settings.japaneseVoice.storageKey },
                                                            set: { k in
                                                                if let v = VoiceSelection(storageKey: k, language: .japanese) { model.setJapaneseVoice(v) }
                                                            })) {
                    ForEach(model.japaneseVoices, id: \.voice.id) { e, v in
                        Text(v.name).tag("\(e.id)/\(v.id)")
                    }
                    if !model.japaneseVoices.contains(where: { "\($0.engine.id)/\($0.voice.id)" == settings.japaneseVoice.storageKey }) {
                        Text(settings.japaneseVoice.voice + " (not available)").tag(settings.japaneseVoice.storageKey)
                    }
                }
                Toggle("Show the player when auto-reading starts", isOn: $settings.showPanelOnAutoPlay)
                Toggle("Clicking a sentence plays only that sentence", isOn: $settings.stopAfterReplay)
                HStack {
                    Text("Speed")
                    Slider(value: $settings.speed, in: 0.5...2.0, step: 0.05)
                    Text(String(format: "%.2f×", settings.speed)).monospacedDigit().frame(width: 48)
                }
                Picker("Code blocks", selection: $settings.codePolicy) {
                    Text("Show, don't read").tag(SegmenterOptions.CodePolicy.placeholder)
                    Text("Hide").tag(SegmenterOptions.CodePolicy.skip)
                    Text("Read line by line").tag(SegmenterOptions.CodePolicy.read)
                }
                Picker("Tables", selection: $settings.tablePolicy) {
                    Text("Read row by row").tag(SegmenterOptions.TablePolicy.readRows)
                    Text("Show placeholder").tag(SegmenterOptions.TablePolicy.placeholder)
                }
                Toggle("Say “Code block” / “Table” for skipped parts", isOn: $settings.announcePlaceholders)
            }
            .formStyle(.grouped)
            .tabItem { Label("Playback", systemImage: "play.circle") }

            Form {
                Section("Permission") {
                    HStack {
                        Image(systemName: capture.trusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(capture.trusted ? .green : .orange)
                        Text(capture.trusted ? "Accessibility access granted" : "Accessibility access not granted")
                        Spacer()
                        if !capture.trusted { Button("Open System Settings…") { AXPermission.request(); AXPermission.openSettings() } }
                    }
                    Text(capture.statusLine).font(.caption).foregroundStyle(.secondary)
                }
                Section("AI sites and apps (only these are ever read)") {
                    ForEach(SiteProfiles.builtIn.filter { $0.id != "local-test" }) { p in
                        Toggle(isOn: Binding(get: { !settings.disabledProfiles.contains(p.id) },
                                             set: { on in if on { settings.disabledProfiles.remove(p.id) } else { settings.disabledProfiles.insert(p.id) } })) {
                            VStack(alignment: .leading) {
                                Text(p.name)
                                Text((p.hosts + p.bundleIDs).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Toggle("Local test page (localhost) – for development", isOn: $settings.enableLocalTestProfile)
                }
                Section("Browsers") {
                    ForEach(SiteProfiles.browsers.sorted(by: { $0.value < $1.value }), id: \.key) { bid, name in
                        Toggle(name, isOn: Binding(get: { !settings.disabledApps.contains(bid) },
                                                   set: { on in if on { settings.disabledApps.remove(bid) } else { settings.disabledApps.insert(bid) } }))
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Sources", systemImage: "app.connected.to.app.below.fill") }

            Form {
                Section("Local speech engine") {
                    LabeledContent("Status", value: server.statusText)
                    ForEach(server.engines) { e in
                        LabeledContent(e.label, value: e.status + (e.error.isEmpty ? "" : " – \(e.error)"))
                            .help(e.license)
                    }
                    Toggle("Offline mode (never download models at runtime)", isOn: $settings.offlineMode)
                    if let t = server.narratorInstallText {
                        LabeledContent("Japanese narrator voices", value: t)
                    } else if server.status == .ready, !server.japaneseNarratorInstalled {
                        LabeledContent("Japanese narrator voices") {
                            Button("Install… (about 3 GB)") { model.installJapaneseNarrator() }
                        }
                    }
                    HStack {
                        Button("Restart engine") { server.offline = settings.offlineMode; server.restart() }
                        Button("Open server log") { NSWorkspace.shared.open(ServerProcess.logURL) }
                    }
                }
                Section("Diagnostics") {
                    LabeledContent("Last AX scan", value: String(format: "%.1f ms", capture.lastScanMs))
                    Button("Dump structure of frontmost AI app (no text)") {
                        model.dumpFrontmostStructure()
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Engine", systemImage: "waveform") }

            Form {
                ForEach(shortcuts, id: \.0) { s in LabeledContent(s.0, value: s.1) }
                Text("In the player: click a sentence to replay it, select a word and press ⌘S to save it, Space to play/pause.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .frame(width: 520, height: 460)
    }
}

extension AppModel {
    func dumpFrontmostStructure() {
        guard let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? capture.profiles.first?.bundleIDs.first else { return }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LexiVoice/diagnostics")
        DispatchQueue.global().async {
            let url = CaptureService.dumpStructure(bundleID: bid, includeText: false, to: dir)
            DispatchQueue.main.async {
                if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { self.flash("Could not read \(bid)") }
            }
        }
    }
}
