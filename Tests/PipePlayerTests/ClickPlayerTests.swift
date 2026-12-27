import Testing
import Foundation
import AVFoundation
@testable import PipePlayer

/// Whether an audio engine can run here: a build machine may have no output
/// at all, and then nothing is ever really played.
enum AudioOutput {
    static let isAvailable: Bool = {
        let engine = AVAudioEngine()
        _ = engine.mainMixerNode
        return (try? engine.start()) != nil && engine.isRunning
    }()
}

@MainActor
@Suite(.serialized)
struct ClickPlayerTests {

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clicks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let data = buffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    }

    private func peak(_ buffer: AVAudioPCMBuffer?) -> Float {
        buffer.map { samples($0).map(abs).max() ?? 0 } ?? 0
    }

    /// `silence` seconds of nothing, then a tenth of a second of 1 kHz.
    private func writeTone(to url: URL, silence: Double, level: Float, rate: Double = 48_000, channels: AVAudioChannelCount = 2) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let lead = Int(silence * rate), count = lead + Int(0.1 * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<Int(channels) {
            for i in 0..<count {
                let t = Double(i - lead) / rate
                buffer.floatChannelData![channel][i] = i < lead ? 0 : level * Float(cos(2 * .pi * 1000 * t))
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    /// Sign changes per second: twice the frequency, for a plain tone.
    private func crossings(_ buffer: AVAudioPCMBuffer) -> Double {
        let values = samples(buffer)
        let count = zip(values, values.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        return Double(count) / (Double(values.count) / buffer.format.sampleRate)
    }

    @Test func aMissingSampleIsReplacedByATick() throws {
        let empty = try folder(), corrupt = try folder()
        defer { for url in [empty, corrupt] { try? FileManager.default.removeItem(at: url) } }
        try Data("not audio".utf8).write(to: corrupt.appendingPathComponent("click.wav"))
        for source in [nil, empty, corrupt] {
            let sounds = ClickSamples.load(from: source)
            for sound in ClickSound.allCases {
                #expect(peak(sounds[sound]) > 0.1)
            }
        }
    }

    @Test func theSampleStartsWithItsSound() throws {
        let url = try folder()
        defer { try? FileManager.default.removeItem(at: url) }
        try writeTone(to: url.appendingPathComponent("click.wav"), silence: 0.1, level: 0.8)
        let sounds = ClickSamples.load(from: url)
        for sound in ClickSound.allCases {
            let buffer = try #require(sounds[sound])
            #expect(buffer.format == ClickSamples.format)
            #expect(abs(samples(buffer)[0]) > 0.01 * peak(buffer))
        }
        // A tenth of a second, at its own pitch — give or take a few extra
        // crossings where resampling rings at the tone's hard edges.
        let weak = try #require(sounds[.weak])
        #expect(abs(Double(weak.frameLength) / weak.format.sampleRate - 0.1) < 0.01)
        #expect(abs(crossings(weak) - 2000) < 200)
    }

    @Test func accentsArePitchedUpAndLouder() throws {
        let url = try folder()
        defer { try? FileManager.default.removeItem(at: url) }
        try writeTone(to: url.appendingPathComponent("click.wav"), silence: 0, level: 0.8)
        for source in [nil, url] {
            let sounds = ClickSamples.load(from: source)
            let strong = try #require(sounds[.strong]), medium = try #require(sounds[.medium])
            let weak = try #require(sounds[.weak]), subdivision = try #require(sounds[.subdivision])
            #expect(crossings(strong) > 1.2 * crossings(medium))
            #expect(crossings(medium) > 1.2 * crossings(weak))
            #expect(peak(strong) > peak(medium))
            #expect(peak(medium) > peak(weak))
            #expect(peak(weak) > peak(subdivision))
        }
    }

    /// The file the app ships is really used, not quietly replaced.
    @Test func theShippedSampleLoads() throws {
        let shipped = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Clicks")
        let weak = try #require(ClickSamples.load(from: shipped)[.weak])
        let tick = try #require(ClickSamples.load(from: nil)[.weak])
        #expect(samples(weak) != samples(tick))
        #expect(weak.frameLength < 1100) // 23 ms
    }

    @Test func playingWhileTheEngineIsStoppedDoesNothing() {
        let engine = AVAudioEngine()
        let player = ClickPlayer(engine: engine, samplesFolder: nil)
        player.play(.strong)
        #expect(player.playCount == 0)
        player.resume()
        player.play(.strong)
        #expect(player.playCount == 0)
    }

    @Test(.enabled(if: AudioOutput.isAvailable)) func clicksSurviveAnExport() async throws {
        let engine = PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()))
        let notes = [NoteEvent(pitch: .b, duration: 1, embellishment: nil)]
        engine.load(voices: [Voice(id: "m", name: "M", tune: Tune(
            title: "T", composer: nil, tempo: 240, timeSignature: "2/4", parts: [TunePart(measures: [Measure(notes: notes)])]))])
        engine.clickPlayer.play(.strong)
        let before = engine.clickPlayer.playCount
        #expect(before == 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            engine.exportAudio(to: url, format: .wav) { c.resume(with: $0) }
        }
        engine.clickPlayer.play(.strong)
        #expect(engine.clickPlayer.playCount == before + 1)
    }
}
