import Foundation
import LexiVoiceCore
import os

private let log = Logger(subsystem: "app.lexivoice", category: "server")

/// Launches and supervises the loopback-only Python TTS server.
@MainActor
final class ServerProcess: ObservableObject {
    enum Status: Equatable { case stopped, settingUp(String, Double?), starting, loadingModel, ready, failed(String) }

    @Published private(set) var status: Status = .stopped
    @Published private(set) var engines: [EngineInfo] = []
    private(set) var client: LocalServerSynthesizer?
    var onClientChange: ((LocalServerSynthesizer?) -> Void)?

    private var process: Process?
    private var restarts: [Date] = []
    private var stoppingOnPurpose = false
    var engine = "kokoro"
    var offline = true

    private let setup = ServerSetup()
    private var settingUp = false

    /// Progress of the optional Japanese narrator download (nil when not running).
    @Published private(set) var narratorInstall: (message: String, fraction: Double?)?
    /// Engine id of the optional Japanese narrator voices; listed by the server only once installed.
    static let japaneseNarratorEngine = "qwen3-ja"
    var japaneseNarratorInstalled: Bool { engines.contains { $0.id == Self.japaneseNarratorEngine } }

    /// Downloads the Japanese narrator voices, then restarts the server so it lists them.
    func installJapaneseNarrator() async throws {
        guard narratorInstall == nil else { return }
        let installer = ServerSetup()
        installer.onProgress = { [weak self] msg, frac in self?.narratorInstall = (msg, frac) }
        narratorInstall = ("Downloading Japanese narrator voices…", 0)
        defer { narratorInstall = nil }
        try await installer.installJapaneseNarrator(devRoot: Self.devRoot)
        restart()
    }

    var narratorInstallText: String? {
        guard let n = narratorInstall else { return nil }
        return n.fraction.map { String(format: "%@ — %d%%", n.message, Int($0 * 100)) } ?? n.message
    }

    /// A repository checkout to run from (development builds only). Installed apps use the bundled server.
    static var devRoot: URL? {
        if let env = ProcessInfo.processInfo.environment["LEXIVOICE_SERVER_ROOT"] { return URL(fileURLWithPath: env) }
        if let p = Bundle.main.object(forInfoDictionaryKey: "LexiVoiceServerRoot") as? String { return URL(fileURLWithPath: p) }
        return nil
    }

    static var logURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/LexiVoice")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("server.log")
    }

    func start() {
        guard process == nil, !settingUp else { return }
        settingUp = true
        setup.onProgress = { [weak self] msg, frac in
            guard let self, self.settingUp else { return }
            self.status = .settingUp(msg, frac)
        }
        Task {
            do {
                let root = try await setup.prepare(devRoot: Self.devRoot)
                settingUp = false
                launch(root: root)
            } catch {
                settingUp = false
                status = .failed(error.localizedDescription)
            }
        }
    }

    private func launch(root: URL) {
        let python = root.appendingPathComponent(".venv/bin/python")
        guard FileManager.default.isExecutableFile(atPath: python.path) else {
            status = .failed("Python environment missing at \(python.path).")
            return
        }
        status = .starting
        let token = UUID().uuidString + UUID().uuidString
        let p = Process()
        p.executableURL = python
        p.arguments = ["-m", "lexivoice_server", "--parent-pid", String(ProcessInfo.processInfo.processIdentifier), "--engine", engine]
        p.currentDirectoryURL = root
        var env = ServerSetup.runtimeEnvironment()
        env["LEXIVOICE_TOKEN"] = token
        if offline {
            env["HF_HUB_OFFLINE"] = "1"
            env["TRANSFORMERS_OFFLINE"] = "1"
        }
        p.environment = env

        // stderr -> log file (rotated at 5 MB). Never includes synthesized text.
        if let attrs = try? FileManager.default.attributesOfItem(atPath: Self.logURL.path), (attrs[.size] as? Int ?? 0) > 5_000_000 {
            try? FileManager.default.removeItem(at: Self.logURL)
        }
        FileManager.default.createFile(atPath: Self.logURL.path, contents: nil)
        if let h = FileHandle(forWritingAtPath: Self.logURL.path) { h.seekToEndOfFile(); p.standardError = h }

        let out = Pipe()
        p.standardOutput = out
        out.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let d = fh.availableData
            guard !d.isEmpty, let line = String(data: d, encoding: .utf8) else { return }
            if let r = line.range(of: #"LEXIVOICE_READY port=(\d+)"#, options: .regularExpression) {
                let port = line[r].split(separator: "=").last.map(String.init) ?? ""
                Task { @MainActor in self?.connected(port: port, token: token) }
            }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in self?.terminated(code: proc.terminationStatus) }
        }
        do {
            try p.run()
            process = p
            log.info("server launched pid \(p.processIdentifier)")
        } catch {
            status = .failed("Could not launch server: \(error.localizedDescription)")
        }
    }

    func stop() {
        stoppingOnPurpose = true
        process?.terminate()
        process = nil
        client = nil
        onClientChange?(nil)
        status = .stopped
    }

    func restart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.stoppingOnPurpose = false
            self?.start()
        }
    }

    private func connected(port: String, token: String) {
        guard let url = URL(string: "http://127.0.0.1:\(port)") else { return }
        let c = LocalServerSynthesizer(baseURL: url, token: token)
        client = c
        onClientChange?(c)
        status = .loadingModel
        Task { await pollHealth() }
    }

    private func pollHealth() async {
        for _ in 0..<240 { // up to ~2 min for first model load
            guard let c = client else { return }
            if let h = try? await c.health() {
                let st = h["default_status"] as? String ?? ""
                if st == "ready" {
                    status = .ready
                    engines = (try? await c.engines()) ?? []
                    return
                }
                if st == "error" {
                    status = .failed(h["default_error"] as? String ?? "model failed to load")
                    engines = (try? await c.engines()) ?? []
                    return
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    func refreshEngines() async {
        if let c = client { engines = (try? await c.engines()) ?? engines }
    }

    private func terminated(code: Int32) {
        process = nil
        client = nil
        onClientChange?(nil)
        if stoppingOnPurpose { stoppingOnPurpose = false; return }
        restarts = restarts.filter { Date().timeIntervalSince($0) < 300 } + [Date()]
        if restarts.count > 4 {
            status = .failed("TTS server keeps exiting (code \(code)). See ~/Library/Logs/LexiVoice/server.log. Using macOS voices.")
            return
        }
        status = .starting
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
    }

    var statusText: String {
        switch status {
        case .stopped: return "TTS server stopped"
        case .settingUp(let m, let f): return f.map { String(format: "%@ — %d%%", m, Int($0 * 100)) } ?? m
        case .starting: return "Starting TTS server…"
        case .loadingModel: return "Loading voice model…"
        case .ready: return "Local TTS ready"
        case .failed(let m): return m
        }
    }
}
