import AVFoundation
import Foundation

public struct WordTiming: Equatable, Sendable, Codable {
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval
    public init(text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text; self.start = start; self.end = end
    }
}

public struct SynthesizedAudio: Sendable {
    public var wav: Data
    public var words: [WordTiming]
    public var timingsExact: Bool
    public var engine: String
    public var voice: String
    public var synthMs: Int
    public var cached: Bool
}

public struct VoiceSelection: Codable, Hashable, Sendable {
    public var engine: String
    public var voice: String
    /// Language the voice speaks. Non-English voices never fall back to an English voice.
    public var language: SpeechLanguage
    public init(engine: String, voice: String, language: SpeechLanguage = .english) {
        self.engine = engine; self.voice = voice; self.language = language
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = try c.decode(String.self, forKey: .engine)
        voice = try c.decode(String.self, forKey: .voice)
        language = try c.decodeIfPresent(SpeechLanguage.self, forKey: .language) ?? .english
    }
    public static let `default` = VoiceSelection(engine: "kokoro", voice: "af_heart")
    public static let defaultJapanese = VoiceSelection(engine: "kokoro", voice: "jf_alpha", language: .japanese)
    public static let system = VoiceSelection(engine: "system", voice: "en-US")

    /// "engine/voice", the form stored in settings.
    public var storageKey: String { "\(engine)/\(voice)" }
    public init?(storageKey: String, language: SpeechLanguage) {
        let parts = storageKey.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self.init(engine: parts[0], voice: parts[1], language: language)
    }
}

public struct VoiceInfo: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var accent: String
    public var gender: String
    public var note: String
    /// Language code from the server ("en", "ja"). Older servers send none: English.
    public var lang: String

    public init(id: String, name: String, accent: String, gender: String, note: String, lang: String = "en") {
        self.id = id; self.name = name; self.accent = accent; self.gender = gender; self.note = note; self.lang = lang
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        accent = try c.decodeIfPresent(String.self, forKey: .accent) ?? ""
        gender = try c.decodeIfPresent(String.self, forKey: .gender) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? "en"
    }
    public var language: SpeechLanguage? { SpeechLanguage(rawValue: lang) }
}

public struct EngineInfo: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var license: String
    public var status: String
    public var error: String
    public var default_voice: String
    public var voices: [VoiceInfo]
}

public enum SynthesisError: Error, LocalizedError, Equatable {
    case serverUnavailable(String)
    case engineFailed(String)
    case badRequest(String)
    case cancelled
    public var errorDescription: String? {
        switch self {
        case .serverUnavailable(let m): return "Local TTS server unavailable: \(m)"
        case .engineFailed(let m): return "TTS engine error: \(m)"
        case .badRequest(let m): return "TTS request rejected: \(m)"
        case .cancelled: return "Cancelled"
        }
    }
}

public protocol SpeechSynthesizing: Sendable {
    func synthesize(_ text: String, voice: VoiceSelection, speed: Double) async throws -> SynthesizedAudio
}

// MARK: - Local server (Kokoro / Pocket / Qwen3 via the Python sidecar)

public final class LocalServerSynthesizer: SpeechSynthesizing, @unchecked Sendable {
    public let baseURL: URL
    private let token: String
    private let session: URLSession

    public init(baseURL: URL, token: String, timeout: TimeInterval = 60) {
        self.baseURL = baseURL
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]          // never route loopback through a proxy
        cfg.timeoutIntervalForRequest = timeout
        cfg.httpMaximumConnectionsPerHost = 2
        cfg.urlCache = nil
        session = URLSession(configuration: cfg)
    }

    private func request(_ path: String, method: String = "GET", body: Data? = nil) -> URLRequest {
        var r = URLRequest(url: baseURL.appendingPathComponent(path))
        r.httpMethod = method
        r.setValue(token, forHTTPHeaderField: "X-LexiVoice-Token")
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (d, resp) = try await session.data(for: r)
            guard let h = resp as? HTTPURLResponse else { throw SynthesisError.serverUnavailable("no HTTP response") }
            return (d, h)
        } catch is CancellationError {
            throw SynthesisError.cancelled
        } catch let e as URLError where e.code == .cancelled {
            throw SynthesisError.cancelled
        } catch let e as SynthesisError {
            throw e
        } catch {
            throw SynthesisError.serverUnavailable(error.localizedDescription)
        }
    }

    private static func errorMessage(_ d: Data) -> String {
        (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["error"] as? String ?? String(decoding: d.prefix(300), as: UTF8.self)
    }

    public func health() async throws -> [String: Any] {
        let (d, h) = try await send(request("health"))
        guard h.statusCode == 200 else { throw SynthesisError.serverUnavailable("HTTP \(h.statusCode)") }
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }

    public func engines() async throws -> [EngineInfo] {
        struct R: Decodable { var engines: [EngineInfo] }
        let (d, h) = try await send(request("engines"))
        guard h.statusCode == 200 else { throw SynthesisError.serverUnavailable("HTTP \(h.statusCode)") }
        return try JSONDecoder().decode(R.self, from: d).engines
    }

    public func synthesize(_ text: String, voice: VoiceSelection, speed: Double) async throws -> SynthesizedAudio {
        let body = try JSONSerialization.data(withJSONObject: ["text": text, "engine": voice.engine, "voice": voice.voice, "speed": speed])
        let (d, h) = try await send(request("synthesize", method: "POST", body: body))
        switch h.statusCode {
        case 200: break
        case 400: throw SynthesisError.badRequest(Self.errorMessage(d))
        case 503: throw SynthesisError.engineFailed(Self.errorMessage(d))
        default: throw SynthesisError.serverUnavailable("HTTP \(h.statusCode): \(Self.errorMessage(d))")
        }
        var words: [WordTiming] = []
        if let b64 = h.value(forHTTPHeaderField: "X-Words"), let raw = Data(base64Encoded: b64),
           let arr = try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]] {
            words = arr.compactMap { w in
                guard let t = w["t"] as? String, let s = (w["s"] as? NSNumber)?.doubleValue, let e = (w["e"] as? NSNumber)?.doubleValue else { return nil }
                return WordTiming(text: t, start: s, end: e)
            }
        }
        return SynthesizedAudio(wav: d, words: words,
                                timingsExact: h.value(forHTTPHeaderField: "X-Timings-Exact") == "1",
                                engine: h.value(forHTTPHeaderField: "X-Engine") ?? voice.engine,
                                voice: h.value(forHTTPHeaderField: "X-Voice") ?? voice.voice,
                                synthMs: Int(h.value(forHTTPHeaderField: "X-Synth-Ms") ?? "") ?? 0,
                                cached: h.value(forHTTPHeaderField: "X-Cached") == "1")
    }
}

// MARK: - macOS built-in voices (always available offline; used as fallback)

public final class SystemSpeechSynthesizer: SpeechSynthesizing, @unchecked Sendable {
    public init() {}

    public static func englishVoices() -> [VoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
            .map { VoiceInfo(id: $0.identifier, name: $0.name, accent: $0.language, gender: $0.gender == .male ? "male" : ($0.gender == .female ? "female" : "unknown"),
                             note: $0.quality == .premium ? "premium" : ($0.quality == .enhanced ? "enhanced" : "default")) }
    }

    public func synthesize(_ text: String, voice: VoiceSelection, speed: Double) async throws -> SynthesizedAudio {
        let t0 = Date()
        let utt = AVSpeechUtterance(string: text)
        utt.voice = AVSpeechSynthesisVoice(identifier: voice.voice) ?? AVSpeechSynthesisVoice(language: voice.voice.hasPrefix("en-") ? voice.voice : "en-US")
        utt.rate = Float(min(max(Double(AVSpeechUtteranceDefaultSpeechRate) * speed, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lexivoice-sys-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }

        let synth = AVSpeechSynthesizer()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var file: AVAudioFile?
            var done = false
            synth.write(utt) { buffer in
                guard !done else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    done = true
                    cont.resume()
                    return
                }
                do {
                    if file == nil { file = try AVAudioFile(forWriting: url, settings: pcm.format.settings) }
                    try file?.write(from: pcm)
                } catch {
                    done = true
                    cont.resume(throwing: error)
                }
            }
        }
        let player = try AVAudioPlayer(contentsOf: url)
        let data = try Data(contentsOf: url)
        return SynthesizedAudio(wav: data, words: estimateWordTimings(text, duration: player.duration), timingsExact: false,
                                engine: "system", voice: voice.voice, synthMs: Int(Date().timeIntervalSince(t0) * 1000), cached: false)
    }
}

/// Character-weighted estimate for engines without alignment (mirrors the server's estimator).
public func estimateWordTimings(_ text: String, duration: TimeInterval) -> [WordTiming] {
    let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    guard !words.isEmpty, duration > 0 else { return [] }
    let pad = duration * 0.04, span = max(0, duration - 2 * pad)
    let weights = words.map { Double($0.count) + 1.5 }
    let total = weights.reduce(0, +)
    var t = pad
    return zip(words, weights).map { w, wt in
        let d = span * wt / total
        defer { t += d }
        return WordTiming(text: w, start: t, end: t + d)
    }
}

// MARK: - Fallback chain

/// Tries the preferred engine; if the local server is down or the engine fails to load,
/// falls back to Kokoro-ONNX (CPU) and finally to macOS system voices so speech never silently stops.
public final class FallbackSynthesizer: SpeechSynthesizing, @unchecked Sendable {
    public var server: LocalServerSynthesizer?
    public let system = SystemSpeechSynthesizer()
    public var onFallback: (@Sendable (String) -> Void)?
    public var systemVoiceID: String = "en-US"

    public init(server: LocalServerSynthesizer?) { self.server = server }

    public func synthesize(_ text: String, voice: VoiceSelection, speed: Double) async throws -> SynthesizedAudio {
        if voice.engine == "system" { return try await system.synthesize(text, voice: voice, speed: speed) }
        if voice.language != .english {
            // The fallbacks are English voices: never read another language with them.
            guard let server else { throw SynthesisError.serverUnavailable("Local TTS server not running") }
            return try await server.synthesize(text, voice: voice, speed: speed)
        }
        if let server {
            do {
                return try await server.synthesize(text, voice: voice, speed: speed)
            } catch SynthesisError.engineFailed(let m) where voice.engine != "kokoro-onnx" {
                onFallback?("\(voice.engine) failed (\(m)); using Kokoro ONNX (CPU).")
                do {
                    return try await server.synthesize(text, voice: VoiceSelection(engine: "kokoro-onnx", voice: voice.engine.hasPrefix("kokoro") ? voice.voice : "af_heart"), speed: speed)
                } catch SynthesisError.cancelled { throw SynthesisError.cancelled } catch {}
            } catch SynthesisError.cancelled {
                throw SynthesisError.cancelled
            } catch SynthesisError.badRequest(let m) {
                throw SynthesisError.badRequest(m)
            } catch {
                onFallback?("Local TTS unavailable (\(error.localizedDescription)); using macOS voice.")
            }
        } else {
            onFallback?("Local TTS server not running; using macOS voice.")
        }
        return try await system.synthesize(text, voice: VoiceSelection(engine: "system", voice: systemVoiceID), speed: speed)
    }
}
