import AVFoundation
import Foundation

/// Abstract audio sink so the playback controller can be unit-tested without sound.
@MainActor
public protocol AudioOutput: AnyObject {
    var onFinish: (() -> Void)? { get set }
    var currentTime: TimeInterval { get }
    var isPlaying: Bool { get }
    func play(wav: Data) throws
    func pause()
    func resume()
    func stop()
}

@MainActor
public final class AVAudioOutput: NSObject, AudioOutput, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    public var onFinish: (() -> Void)?
    public var volume: Float = 1.0

    public override init() { super.init() }

    public var currentTime: TimeInterval { player?.currentTime ?? 0 }
    public var isPlaying: Bool { player?.isPlaying ?? false }

    public func play(wav: Data) throws {
        player?.delegate = nil
        player?.stop()
        let p = try AVAudioPlayer(data: wav)
        p.delegate = self
        p.volume = volume
        p.prepareToPlay()
        player = p
        if !p.play() { throw NSError(domain: "LexiVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: "Audio device refused to play"]) }
    }

    public func pause() { player?.pause() }
    public func resume() { player?.play() }
    public func stop() {
        player?.delegate = nil
        player?.stop()
        player = nil
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        MainActor.assumeIsolated {
            guard p === self.player else { return }
            self.onFinish?()
        }
    }

    nonisolated public func audioPlayerDecodeErrorDidOccur(_ p: AVAudioPlayer, error: Error?) {
        MainActor.assumeIsolated {
            guard p === self.player else { return }
            self.onFinish?()
        }
    }
}
