import CryptoKit
import Foundation
import os

private let log = Logger(subsystem: "app.lexivoice", category: "setup")

/// First-launch setup for the self-contained app.
///
/// The app bundle carries the speech server's source and the `uv` binary. On first launch (and after
/// an update that changes the server) it installs a private Python environment and downloads the voice
/// models into ~/Library/Application Support/LexiVoice. This needs the internet once; afterwards the app
/// runs offline. Nothing outside that folder is touched (uv's own settings, Homebrew and system Python are
/// ignored), so deleting the folder removes everything.
@MainActor
final class ServerSetup {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LexiVoice")
    static let serverDir = support.appendingPathComponent("server")
    static let hfHome = support.appendingPathComponent("huggingface")
    static let modelsDir = support.appendingPathComponent("models")
    static let uvCache = support.appendingPathComponent("uv-cache")
    static let pythonDir = support.appendingPathComponent("python")
    static let envStamp = support.appendingPathComponent(".setup-env")
    static let modelStamp = support.appendingPathComponent(".setup-models")
    static let modelVersion = "kokoro-mlx-v1"

    static var logURL: URL { ServerProcess.logURL.deletingLastPathComponent().appendingPathComponent("setup.log") }
    static var bundledServer: URL? {
        guard let r = Bundle.main.resourceURL?.appendingPathComponent("server"),
              FileManager.default.fileExists(atPath: r.appendingPathComponent("pyproject.toml").path) else { return nil }
        return r
    }
    static var bundledUV: URL? {
        guard let u = Bundle.main.resourceURL?.appendingPathComponent("bin/uv"), FileManager.default.isExecutableFile(atPath: u.path) else { return nil }
        return u
    }

    /// Environment shared by setup and the running server: models live in the app's own folder.
    static func runtimeEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["HF_HOME"] = hfHome.path
        env["LEXIVOICE_MODELS"] = modelsDir.path
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        env["TOKENIZERS_PARALLELISM"] = "false"
        return env
    }

    var onProgress: (String, Double?) -> Void = { _, _ in }

    /// Returns the server directory to run from. `devRoot` is a repository checkout (development builds):
    /// its Python environment is used as is and only the models are downloaded if missing.
    func prepare(devRoot: URL?) async throws -> URL {
        try FileManager.default.createDirectory(at: Self.support, withIntermediateDirectories: true)
        let root: URL
        if let devRoot {
            root = devRoot
        } else {
            guard let src = Self.bundledServer, let uv = Self.bundledUV else {
                throw Failure(message: "This build has no bundled speech server.")
            }
            root = Self.serverDir
            let want = try Self.fingerprint(src)
            let python = root.appendingPathComponent(".venv/bin/python")
            if (try? String(contentsOf: Self.envStamp, encoding: .utf8)) != want || !FileManager.default.isExecutableFile(atPath: python.path) {
                onProgress("Copying the speech server…", nil)
                try Self.copyServer(from: src, to: root)
                onProgress("Downloading Python and speech packages (one time, about 600 MB)…", nil)
                var env = Self.runtimeEnvironment()
                env["UV_CACHE_DIR"] = Self.uvCache.path
                env["UV_PYTHON_INSTALL_DIR"] = Self.pythonDir.path
                env["UV_NO_CONFIG"] = "1"
                env["UV_PYTHON_PREFERENCE"] = "only-managed"
                env["UV_NO_PROGRESS"] = "1"
                try await run(uv, ["sync", "--frozen", "--no-dev"], env: env, cwd: root) { [weak self] line in
                    if line.contains("Downloading") || line.contains("Installed") || line.contains("Prepared") {
                        self?.onProgress("Installing speech packages: " + line.trimmingCharacters(in: .whitespaces), nil)
                    }
                }
                try want.write(to: Self.envStamp, atomically: true, encoding: .utf8)
            }
        }
        if (try? String(contentsOf: Self.modelStamp, encoding: .utf8)) != Self.modelVersion {
            onProgress("Downloading voices…", 0)
            let python = root.appendingPathComponent(".venv/bin/python")
            try await run(python, [root.appendingPathComponent("scripts/prefetch_models.py").path],
                          env: Self.runtimeEnvironment(), cwd: root) { [weak self] line in
                // "PROGRESS 3/13 Voice af_nicole"
                let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count >= 2, parts[0] == "PROGRESS" else { return }
                let nums = parts[1].split(separator: "/").compactMap { Double($0) }
                guard nums.count == 2, nums[1] > 0 else { return }
                let label = parts.count > 2 ? parts[2] : ""
                self?.onProgress("Downloading voices (\(Int(nums[0]))/\(Int(nums[1]))) \(label)", nums[0] / nums[1])
            }
            try Self.modelVersion.write(to: Self.modelStamp, atomically: true, encoding: .utf8)
        }
        onProgress("Setup complete", 1)
        return root
    }

    /// Changes whenever any bundled server file (code or lock file) or the app version changes,
    /// so an app update re-copies and re-syncs, and an identical one does nothing.
    static func fingerprint(_ src: URL) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data((Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0").utf8))
        let files = (FileManager.default.enumerator(atPath: src.path)?.allObjects as? [String] ?? []).sorted()
        for rel in files {
            let url = src.appendingPathComponent(rel)
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let d = try? Data(contentsOf: url) else { continue }
            hasher.update(data: Data(rel.utf8))
            hasher.update(data: d)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Replaces the server source in `dst`, keeping its Python environment (.venv).
    static func copyServer(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        for item in (try? fm.contentsOfDirectory(atPath: dst.path)) ?? [] where item != ".venv" {
            try fm.removeItem(at: dst.appendingPathComponent(item))
        }
        for item in try fm.contentsOfDirectory(atPath: src.path) {
            try fm.copyItem(at: src.appendingPathComponent(item), to: dst.appendingPathComponent(item))
        }
    }

    /// Runs a command, writing its output to setup.log and passing each line to `onLine`.
    private func run(_ exe: URL, _ args: [String], env: [String: String], cwd: URL,
                     onLine: @escaping @MainActor (String) -> Void) async throws {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        p.environment = env
        p.currentDirectoryURL = cwd
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        // Appends, so the log keeps the last setup even after later launches that skip setup.
        if !FileManager.default.fileExists(atPath: Self.logURL.path) {
            try? FileManager.default.createDirectory(at: Self.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: Self.logURL.path, contents: nil)
        }
        let logHandle = FileHandle(forWritingAtPath: Self.logURL.path)
        logHandle?.seekToEndOfFile()
        logHandle?.write(Data("\n[\(Date())] $ \(exe.lastPathComponent) \(args.joined(separator: " "))\n".utf8))
        var tail: [String] = []
        let lines = AsyncStream<String> { cont in
            let buffer = LineBuffer()
            pipe.fileHandleForReading.readabilityHandler = { fh in
                let d = fh.availableData
                if d.isEmpty { fh.readabilityHandler = nil; cont.finish(); return }
                logHandle?.write(d)
                for line in buffer.append(d) { cont.yield(line) }
            }
        }
        let done = AsyncStream<Int32> { cont in
            p.terminationHandler = { cont.yield($0.terminationStatus); cont.finish() }
        }
        do { try p.run() } catch { throw Failure(message: "Could not start \(exe.lastPathComponent): \(error.localizedDescription)") }
        for await line in lines {
            onLine(line)
            tail.append(line)
            if tail.count > 6 { tail.removeFirst() }
        }
        var code: Int32 = -1
        for await c in done { code = c }
        try? logHandle?.close()
        if code != 0 {
            log.error("setup step failed: \(exe.lastPathComponent, privacy: .public) code \(code)")
            let hint = tail.joined(separator: " ").lowercased().contains("network") || tail.joined().contains("connect")
                ? " Setup needs an internet connection the first time." : ""
            throw Failure(message: "Setup failed (\(exe.lastPathComponent) exited \(code)).\(hint) See ~/Library/Logs/LexiVoice/setup.log.")
        }
    }
}

/// Splits a byte stream into lines (\n or \r, so progress bars count too). Used from one reader thread.
private final class LineBuffer: @unchecked Sendable {
    private var text = ""
    func append(_ d: Data) -> [String] {
        text += String(decoding: d, as: UTF8.self)
        var out: [String] = []
        while let r = text.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
            let line = String(text[..<r])
            text.removeSubrange(...r)
            if !line.isEmpty { out.append(line) }
        }
        return out
    }
}
