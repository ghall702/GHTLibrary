import AVFoundation
import Foundation

/// George's recorded paper-turn sound (`page-turn-v2.mp3`, bundled).
///
/// Decoded once and reused. Every turn plays on its own short-lived voice, so
/// quick turns overlap rather than cutting each other off. Each voice is
/// released when it finishes. If anything fails the app simply stays silent.
///
/// Not main-actor isolated on purpose: AVFoundation calls the completion
/// handler on its own thread. Call `play()` from the main thread.
final class PageTurnSound: @unchecked Sendable {
    static let shared = PageTurnSound()

    /// Same key and values as the website: "on" (default) or "off".
    static let preferenceKey = "ghl-sound"

    static var isEnabled: Bool {
        UserDefaults.standard.string(forKey: preferenceKey) != "off"
    }

    private var engine: AVAudioEngine?
    private var buffer: AVAudioPCMBuffer?
    private var failed = false
    private let gain: Float = 0.9

    private init() {}

    /// Loads and decodes the recording ahead of the first turn.
    func preload() {
        _ = loadBuffer()
    }

    func play() {
        guard Self.isEnabled, let buffer = loadBuffer() else { return }
        guard let engine = runningEngine(format: buffer.format) else { return }

        let voice = AVAudioPlayerNode()
        engine.attach(voice)
        engine.connect(voice, to: engine.mainMixerNode, format: buffer.format)
        voice.volume = gain
        voice.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { _ in
            DispatchQueue.main.async {
                voice.stop()
                engine.detach(voice)
            }
        }
        voice.play()
    }

    private func loadBuffer() -> AVAudioPCMBuffer? {
        if let buffer { return buffer }
        guard !failed else { return nil }
        guard let url = Bundle.main.url(forResource: "page-turn-v2", withExtension: "mp3") else {
            failed = true
            return nil
        }
        do {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0,
                  let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                             frameCapacity: AVAudioFrameCount(file.length)) else {
                failed = true
                return nil
            }
            try file.read(into: pcm)
            buffer = pcm
            return pcm
        } catch {
            failed = true
            return nil
        }
    }

    private func runningEngine(format: AVAudioFormat) -> AVAudioEngine? {
        let engine = self.engine ?? AVAudioEngine()
        if self.engine == nil {
            _ = engine.mainMixerNode
            engine.prepare()
            self.engine = engine
        }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                return nil
            }
        }
        return engine
    }
}
