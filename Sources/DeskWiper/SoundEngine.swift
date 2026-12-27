import Foundation
import AVFoundation

final class SoundEngine {
    private let engine = AVAudioEngine()
    private let whooshPlayer = AVAudioPlayerNode()
    private let sprayPlayer = AVAudioPlayerNode()
    private let popPlayer = AVAudioPlayerNode()

    private var format: AVAudioFormat!
    private var whooshBuffer: AVAudioPCMBuffer?
    private var sprayBuffer: AVAudioPCMBuffer?
    private var popBuffer: AVAudioPCMBuffer?
    private var isSetup = false

    var isEnabled: Bool = true
    var volume: Float = 0.7 {
        didSet {
            engine.mainMixerNode.outputVolume = max(0, min(1, volume))
        }
    }

    private func setupIfNeeded() {
        guard !isSetup else { return }
        format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)
        guard let format = format else { return }

        engine.attach(whooshPlayer)
        engine.attach(sprayPlayer)
        engine.attach(popPlayer)

        engine.connect(whooshPlayer, to: engine.mainMixerNode, format: format)
        engine.connect(sprayPlayer, to: engine.mainMixerNode, format: format)
        engine.connect(popPlayer, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume

        whooshBuffer = synthesizeWhoosh(format: format)
        sprayBuffer = synthesizeSpray(format: format)
        popBuffer = synthesizePop(format: format)

        isSetup = true
    }

    private func ensureRunning() -> Bool {
        guard isEnabled else { return false }
        setupIfNeeded()
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                return false
            }
        }
        return true
    }

    func playWiperWhoosh() {
        guard ensureRunning(), let buf = whooshBuffer else { return }
        whooshPlayer.stop()
        whooshPlayer.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        whooshPlayer.play()
    }

    func playSpray() {
        guard ensureRunning(), let buf = sprayBuffer else { return }
        sprayPlayer.stop()
        sprayPlayer.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        sprayPlayer.play()
    }

    func playIconPop() {
        guard ensureRunning(), let buf = popBuffer else { return }
        popPlayer.stop()
        popPlayer.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        popPlayer.play()
    }

    // MARK: - Procedural Audio Buffers

    /// Soft bandpass-swept rubber-on-glass whoosh
    private func synthesizeWhoosh(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.48
        let count = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = count

        var lp: Float = 0
        var bp: Float = 0
        for i in 0..<Int(count) {
            let t = Float(i) / Float(count)
            let env = sin(t * .pi)
            let white = Float.random(in: -1...1)
            // Sweep center frequency 260 Hz -> 680 Hz -> 220 Hz
            let freq: Float = 240 + 440 * sin(t * .pi)
            let f = min(0.45, 2.0 * sin(.pi * freq / Float(sampleRate)))
            let q: Float = 0.35
            lp += f * bp
            let hp = white - lp - q * bp
            bp += f * hp
            data[i] = bp * env * 0.22
        }
        return buffer
    }

    /// Crisp high-frequency windshield washer fluid mist spray
    private func synthesizeSpray(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.55
        let count = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = count

        var prevWhite: Float = 0
        for i in 0..<Int(count) {
            let t = Float(i) / Float(count)
            let attack = min(1.0, t * 10.0)
            let release = min(1.0, (1.0 - t) * 5.0)
            let env = attack * release
            let white = Float.random(in: -1...1)
            let highPassed = white - 0.85 * prevWhite
            prevWhite = white
            data[i] = highPassed * env * 0.14
        }
        return buffer
    }

    /// Subtle bubble pop when an icon is nudged by the blade
    private func synthesizePop(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.065
        let count = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = count

        var phase: Float = 0
        for i in 0..<Int(count) {
            let t = Float(i) / Float(count)
            let freq: Float = 540 - 300 * t
            phase += 2.0 * .pi * freq / Float(sampleRate)
            let env = (1.0 - t) * (1.0 - t)
            data[i] = sin(phase) * env * 0.10
        }
        return buffer
    }
}
