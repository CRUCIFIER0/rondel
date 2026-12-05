import AVFoundation

/// Short synthesized sounds played as the pointer moves between ring slices.
/// Pre-rendered buffers on an AVAudioEngine keep latency in the low milliseconds, so quick
/// sweeps across slices sound crisp (NSSound is too slow and can't overlap itself).
final class HoverSound {
    static let shared = HoverSound()

    enum Style: String, CaseIterable {
        case tick, soft, glass, wood, bubble

        var title: String {
            switch self {
            case .tick:   "Tick — crisp, high"
            case .soft:   "Soft — gentle, muted"
            case .glass:  "Glass — bright chime"
            case .wood:   "Wood — low knock"
            case .bubble: "Bubble — rising pop"
            }
        }
    }

    enum Volume: String, CaseIterable {
        case quiet, medium, loud
        var title: String { rawValue.capitalized }
        var gain: Float {
            switch self { case .quiet: 0.35; case .medium: 0.7; case .loud: 1.2 }
        }
    }

    // MARK: Settings

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "hoverSoundsEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hoverSoundsEnabled") }
    }
    var style: Style {
        get { Style(rawValue: UserDefaults.standard.string(forKey: "hoverSoundStyle") ?? "") ?? .wood }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "hoverSoundStyle"); buffers = [:] }
    }
    var volume: Volume {
        get { Volume(rawValue: UserDefaults.standard.string(forKey: "hoverSoundVolume") ?? "") ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "hoverSoundVolume"); buffers = [:] }
    }

    // MARK: Engine

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private var buffers: [String: AVAudioPCMBuffer] = [:]   // keyed by style, volume and "enabled slice?"
    private var stopWork: DispatchWorkItem?

    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    /// Spin the engine up when the ring opens, so the first sound isn't delayed.
    func warmUp() {
        guard isEnabled else { return }
        stopWork?.cancel()
        if !engine.isRunning { try? engine.start() }
        if !player.isPlaying { player.play() }
    }

    /// Release the audio hardware a little after the ring closes.
    func coolDown() {
        stopWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.player.stop()
            self?.engine.stop()
        }
        stopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// `enabled: false` plays a lower, quieter version for greyed-out slices.
    func play(enabled: Bool) {
        guard isEnabled else { return }
        warmUp()
        let key = "\(style.rawValue)-\(volume.rawValue)-\(enabled)"
        let buffer = buffers[key] ?? render(style, volume: volume, muted: !enabled)
        buffers[key] = buffer
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
    }

    /// Plays the current style once (used when changing settings).
    func preview() {
        let wasEnabled = isEnabled
        isEnabled = true
        play(enabled: true)
        isEnabled = wasEnabled
        coolDown()
    }

    // MARK: Synthesis

    private func render(_ style: Style, volume: Volume, muted: Bool) -> AVAudioPCMBuffer {
        let pitch = muted ? 0.55 : 1.0          // greyed-out slices: lower…
        let gain = volume.gain * (muted ? 0.45 : 1) // …and quieter
        switch style {
        case .tick:
            return tone(partials: [(2600 * pitch, 1), (5230 * pitch, 0.35)], duration: 0.022, decay: 0.0045, gain: 0.22 * gain)
        case .soft:
            return tone(partials: [(1250 * pitch, 1), (2500 * pitch, 0.12)], duration: 0.045, decay: 0.011, attack: 0.004,
                        gain: 0.17 * gain)
        case .glass:
            return tone(partials: [(3150 * pitch, 1), (4725 * pitch, 0.45), (6930 * pitch, 0.25)], duration: 0.09,
                        decay: 0.024, gain: 0.11 * gain)
        case .wood:
            return tone(partials: [(520 * pitch, 1), (1380 * pitch, 0.4)], duration: 0.04, decay: 0.008, noise: 0.25,
                        gain: 0.30 * gain)
        case .bubble:
            return tone(partials: [(700 * pitch, 1)], duration: 0.05, decay: 0.014, sweep: 1.9, gain: 0.22 * gain)
        }
    }

    /// Sum of sine partials with a short attack and exponential decay.
    /// `sweep` bends the pitch upward over the sound; `noise` mixes in a filtered click for wooden textures.
    private func tone(partials: [(Double, Double)], duration: Double, decay: Double, attack: Double = 0.0012,
                      sweep: Double = 1, noise: Double = 0, gain: Float) -> AVAudioPCMBuffer {
        let rate = format.sampleRate
        let frames = AVAudioFrameCount(rate * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let data = buffer.floatChannelData![0]
        var phases = [Double](repeating: 0, count: partials.count)
        var lowpassed = 0.0
        var rng = SystemRandomNumberGenerator()
        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            let progress = t / duration
            let bend = 1 + (sweep - 1) * progress
            var sample = 0.0
            for (k, (freq, amp)) in partials.enumerated() {
                phases[k] += 2 * .pi * freq * bend / rate
                sample += sin(phases[k]) * amp
            }
            if noise > 0 {
                let white = Double.random(in: -1...1, using: &rng)
                lowpassed += (white - lowpassed) * 0.35
                sample += lowpassed * noise * exp(-t / 0.003)
            }
            let env = min(1, t / attack) * exp(-t / decay)
            let tail = min(1, (duration - t) / 0.003)          // fade the last 3 ms to avoid a click
            data[i] = Float(sample * env * tail) * gain
        }
        return buffer
    }
}
