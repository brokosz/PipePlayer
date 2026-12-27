import Foundation
@preconcurrency import AVFoundation

/// The metronome's sounds, all made from one click: the app's bundled sample
/// (`Resources/Clicks/click.wav`), or a tick made here when that isn't there
/// (`swift run`, tests) or can't be read.
enum ClickSamples {
    /// Every sound is converted to this, so one player node can play them all.
    static let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    /// How far each sound is pitched from the click as recorded, and how loud
    /// it is. Pitched apart as well as louder, so an accent still reads on
    /// laptop speakers under the pipes.
    private static func voicing(of sound: ClickSound) -> (pitch: Double, level: Float) {
        switch sound {
        case .strong: return (2, 1)
        case .medium: return (1.5, 0.8)
        case .weak: return (1, 0.65)
        case .subdivision: return (1, 0.3)
        }
    }

    static func load(from folder: URL?) -> [ClickSound: AVAudioPCMBuffer] {
        let click = folder.flatMap { sample(at: $0.appendingPathComponent("click.wav")) } ?? tick()
        let peak = click.map(abs).max() ?? 1
        var sounds: [ClickSound: AVAudioPCMBuffer] = [:]
        for sound in ClickSound.allCases {
            let (pitch, level) = voicing(of: sound)
            sounds[sound] = buffer(pitched(click, by: pitch).map { $0 / peak * level })
        }
        return sounds
    }

    private static func tick() -> [Float] {
        let count = Int(0.03 * format.sampleRate)
        return (0..<count).map { i in
            let t = Double(i) / format.sampleRate
            // Silent by the end, so it can't finish on a pop.
            let fade = exp(-t * 150) * (1 - Double(i) / Double(count))
            return Float(fade * cos(2 * .pi * 1000 * t))
        }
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

    /// Reads a file, starting where its sound does: silence at the front
    /// would make every click late.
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
        let samples = samples(of: converted)
        guard let peak = samples.map(abs).max(), peak > 0,
              let start = samples.firstIndex(where: { abs($0) > 0.01 * peak }) else { return nil }
        return Array(samples[start...])
    }
}

/// Plays the metronome through its own node, beside whatever instrument is
/// loaded: a SoundFont or plugin may have no click in it, and MIDI Out
/// shouldn't get one.
///
/// `@unchecked Sendable`: `play` comes from the scheduler's thread, the rest
/// from the engine's owner. Everything mutable is behind `lock`.
final class ClickPlayer: @unchecked Sendable {
    private let engine: AVAudioEngine
    private let node = AVAudioPlayerNode()
    private let sounds: [ClickSound: AVAudioPCMBuffer]
    private let lock = NSLock()
    private var isSuspended = false
    private var played = 0

    init(engine: AVAudioEngine, samplesFolder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Clicks")) {
        self.engine = engine
        sounds = ClickSamples.load(from: samplesFolder)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: ClickSamples.format)
    }

    var volume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    /// How many clicks have been played, for tests.
    var playCount: Int { lock.withLock { played } }

    func play(_ sound: ClickSound) {
        lock.lock()
        defer { lock.unlock() }
        // Starting a node whose engine isn't running is an exception, not an
        // error, so this has to be certain.
        guard !isSuspended, engine.isRunning, let buffer = sounds[sound] else { return }
        if !node.isPlaying { node.play() }
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        played += 1
    }

    /// Call before pausing or stopping the audio engine: a click already on
    /// its way from the scheduler's thread is dropped rather than racing it.
    func suspend() {
        lock.lock()
        defer { lock.unlock() }
        isSuspended = true
        node.stop()
    }

    /// Call once the audio engine is back. The next click starts the node.
    func resume() {
        lock.lock()
        defer { lock.unlock() }
        isSuspended = false
    }
}
