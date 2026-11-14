import AppKit
import LexiVoiceCore

/// `--self-test`: drives the real app (real TTS server, real audio device, real vocabulary DB)
/// through the learning flow and logs results to the debug log, then quits.
@MainActor
enum SelfTest {
    static func run(_ d: AppDelegate) {
        Task { @MainActor in
            let log = d.debugLog
            let m = d.model, p = m.player
            @MainActor func say(_ s: String) { log?.write("SELFTEST \(s)") }
            @MainActor func wait(_ cond: () -> Bool, _ timeout: Double) async -> Bool {
                let end = Date().addingTimeInterval(timeout)
                while !cond() && Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
                return cond()
            }
            say("waiting for server")
            say("server ready=\(await wait({ m.server.status == .ready }, 1800))")   // first launch downloads the voice
            if !CommandLine.arguments.contains("--headless") { d.showPanel(activate: false) }
            let t0 = Date()
            p.loadText("LexiVoice self test. The quick brown fox jumps over the lazy dog. Dr. Smith lives on Elm St., near the old library.",
                       source: TextSource(app: "SelfTest"), options: m.settings.segmenterOptions)
            let started = await wait({ p.state == .playing }, 30)
            say("first audio started=\(started) latency_ms=\(Int(Date().timeIntervalSince(t0) * 1000))")
            let wordsSeen = await wait({ (p.currentWordIndex ?? 0) >= 1 }, 10)
            say("word highlight advancing=\(wordsSeen) words=\(p.currentWords.count)")
            let reachedSecond = await wait({ p.currentIndex == 1 && p.state == .playing }, 20)
            say("auto-advanced to sentence 2=\(reachedSecond)")
            p.pause(); say("pause state=\(p.state.rawValue)")
            try? await Task.sleep(nanoseconds: 500_000_000)
            p.resume(); say("resume state=\(p.state.rawValue)")
            p.replay(0)
            let replayed = await wait({ p.currentIndex == 0 && p.state == .playing }, 10)
            say("click-replay sentence 1 playing=\(replayed)")
            let stopped = await wait({ p.state == .paused }, 15)
            say("replay stopped after one sentence=\(stopped) index=\(p.currentIndex ?? -1)")
            // rapid clicking
            p.replay(2); p.replay(1); p.replay(2)
            let rapid = await wait({ p.currentIndex == 2 && p.state == .playing }, 10)
            say("rapid clicks settled on last=\(rapid)")
            p.stop()
            let before = (try? m.vocab?.count()) ?? -1
            m.saveWord("lazy", context: p.sentences[1].display, source: p.source, notes: "self-test")
            let after = (try? m.vocab?.count()) ?? -1
            let hit = (try? m.vocab?.all(search: "self-test").first)
            say("vocab saved count \(before)->\(after) term=\(hit?.term ?? "nil") context=\(hit?.context ?? "")")
            // Remove the self-test entry so the user's vocabulary stays clean.
            if let id = hit?.id { try? m.vocab?.delete(ids: [id]) }
            say("vocab cleaned count=\((try? m.vocab?.count()) ?? -1)")
            say("done")
            try? await Task.sleep(nanoseconds: 300_000_000)
            NSApp.terminate(nil)
        }
    }
}
