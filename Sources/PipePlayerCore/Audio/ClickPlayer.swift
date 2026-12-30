import Foundation
@preconcurrency import AVFoundation

/// The metronome's sounds, all made from one source: the app's bundled sample
/// (`Resources/Clicks/click.wav`), or a tone made here — chosen as "beep", or
/// standing in when the sample isn't there (`swift run`, tests) or can't be
/// read.
package enum ClickSamples {
    /// Every sound is converted to this, so one player node can play them all.
    package static let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    /// How far each sound is pitched from a normal beat, and how loud it is.
    /// Pitched apart as well as louder, so an accent still reads on laptop
    /// speakers under the pipes.
    private static func voicing(of sound: ClickSound) -> (pitch: Double, level: Float) {
        switch sound {
        case .strong: return (1.6, 1)
        case .medium: return (1.26, 0.9)
        case .weak: return (1, 0.8)
        case .subdivision: return (0.79, 0.5)
        }
    }

    /// Everything below this is taken out of the sample, which is mostly a
    /// low thump: that's where the drums are, and it was lost under them.
    private static let sampleCutoff = 1770.0

    package static func load(_ voice: ClickVoice, from folder: URL?) -> [ClickSound: AVAudioPCMBuffer] {
        let recorded = voice == .click ? folder.flatMap { sample(at: $0.appendingPathComponent("click.wav")) } : nil
        // Half an octave up from the recording, for the same reason. (A
        // whole one was too high.)
        let click = recorded.map { trimmed(ringing(highPassed(pitched($0, by: 2.0.squareRoot())))) } ?? tone()
        var sounds: [ClickSound: AVAudioPCMBuffer] = [:]
        for sound in ClickSound.allCases {
            let (pitch, level) = voicing(of: sound)
            let samples = pitched(click, by: pitch)
            let peak = samples.map(abs).max() ?? 1
            sounds[sound] = buffer(samples.map { $0 / peak * level })
        }
        return sounds
    }

    private static func tone() -> [Float] {
        let count = Int(0.03 * format.sampleRate)
        return (0..<count).map { i in
            let t = Double(i) / format.sampleRate
            // Silent by the end, so it can't finish on a pop.
            let fade = exp(-t * 150) * (1 - Double(i) / Double(count))
            return Float(fade * cos(2 * .pi * 2200 * t))
        }
    }

    /// Two passes of a second-order high-pass (24 dB an octave).
    private static func highPassed(_ samples: [Float]) -> [Float] {
        let w = 2 * Double.pi * sampleCutoff / format.sampleRate
        let alpha = sin(w) / 2.0.squareRoot()
        let a0 = 1 + alpha
        let b0 = (1 + cos(w)) / 2 / a0, b1 = -(1 + cos(w)) / a0
        let a1 = -2 * cos(w) / a0, a2 = (1 - alpha) / a0
        func pass(_ input: [Double]) -> [Double] {
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            return input.map { x in
                let y = b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2
                (x2, x1, y2, y1) = (x1, x, y1, y)
                return y
            }
        }
        return pass(pass(samples.map(Double.init))).map(Float.init)
    }

    /// Struck like a woodblock: the sample is over in a millisecond, too
    /// short to hear under drums however bright it is.
    private static func ringing(_ samples: [Float]) -> [Float] {
        let frequency = 1840.0, decay = 0.0055
        let radius = exp(-1 / (decay * format.sampleRate))
        let turn = 2 * cos(2 * .pi * frequency / format.sampleRate) * radius
        let tail = Int(3 * decay * format.sampleRate)
        var y1 = 0.0, y2 = 0.0
        return (0..<samples.count + tail).map { i in
            let y = (i < samples.count ? Double(samples[i]) : 0) + turn * y1 - radius * radius * y2
            (y2, y1) = (y1, y)
            // Silent by the end, so it can't finish on a pop.
            return Float(y * min(1, Double(samples.count + tail - i) / Double(tail)))
        }
    }

    /// Without any near-silence at the front, which would make it late.
    private static func trimmed(_ samples: [Float]) -> [Float] {
        let peak = samples.map(abs).max() ?? 0
        guard peak > 0, let start = samples.firstIndex(where: { abs($0) > 0.01 * peak }) else { return samples }
        return Array(samples[start...])
    }

    /// Played `ratio` times as fast, so that much higher and shorter.
    private static func pitched(_ samples: [Float], by ratio: Double) -> [Float] {
        guard ratio != 1, let last = samples.last else { return samples }
        return (0..<Int(Double(samples.count) / ratio)).map { i in
            let position = Double(i) * ratio
            let index = Int(position)
            let next = index + 1 < samples.count ? samples[index + 1] : last
            return samples[index] + (next - samples[index]) * Float(position - Double(index))
        }
    }

    private static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (i, sample) in samples.enumerated() { data[0][i] = sample }
        return buffer
    }

    private static func samples(of buffer: AVAudioPCMBuffer) -> [Float] {
        guard let data = buffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    }

    /// Nil when the file can't be read, or there's nothing in it.
    private static func sample(at url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil,
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return nil }
        converter.downmix = true
        converter.primeMethod = .none
        let ratio = format.sampleRate / file.processingFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        // Called synchronously, on this thread, until it says it's done.
        nonisolated(unsafe) var isRead = false
        nonisolated(unsafe) let input = source
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            status.pointee = isRead ? .endOfStream : .haveData
            defer { isRead = true }
            return isRead ? nil : input
        }
        guard error == nil else { return nil }
        let samples = trimmed(samples(of: converted))
        return samples.contains { $0 != 0 } ? samples : nil
    }
}

/// Plays the metronome through its own node, beside whatever instrument is
/// loaded: a SoundFont or plugin may have no click in it, and MIDI Out
/// shouldn't get one.
///
/// `@unchecked Sendable`: `play` comes from the scheduler's thread, the rest
/// from the engine's owner. Everything mutable is behind `lock`.
package final class ClickPlayer: @unchecked Sendable {
    private let engine: AVAudioEngine
    private let node = AVAudioPlayerNode()
    private let sounds: [ClickVoice: [ClickSound: AVAudioPCMBuffer]]
    private let lock = NSLock()
    private var isSuspended = false
    private var played = 0
    private var currentVoice = ClickVoice.click

    package init(engine: AVAudioEngine, samplesFolder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Clicks")) {
        self.engine = engine
        sounds = Dictionary(uniqueKeysWithValues: ClickVoice.allCases.map {
            ($0, ClickSamples.load($0, from: samplesFolder))
        })
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: ClickSamples.format)
    }

    package var volume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    package var voice: ClickVoice {
        get { lock.withLock { currentVoice } }
        set { lock.withLock { currentVoice = newValue } }
    }

    /// How many clicks have been played, for tests.
    package var playCount: Int { lock.withLock { played } }

    package func play(_ sound: ClickSound) {
        lock.lock()
        defer { lock.unlock() }
        // Starting a node whose engine isn't running is an exception, not an
        // error, so this has to be certain.
        guard !isSuspended, engine.isRunning, let buffer = sounds[currentVoice]?[sound] else { return }
        if !node.isPlaying { node.play() }
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        played += 1
    }

    /// Call before pausing or stopping the audio engine: a click already on
    /// its way from the scheduler's thread is dropped rather than racing it.
    package func suspend() {
        lock.lock()
        defer { lock.unlock() }
        isSuspended = true
        node.stop()
    }

    /// Call once the audio engine is back. The next click starts the node.
    package func resume() {
        lock.lock()
        defer { lock.unlock() }
        isSuspended = false
    }
}
