import AVFoundation
import Foundation
import Testing
@testable import PipePlayerCore

/// How the engine behaves on iOS: silent and stopped until Play. Tests that
/// need sound are skipped where there's no output to play through.
@Suite(.serialized)
@MainActor
struct StartsAudioOnPlayTests {
    private nonisolated static let hasOutput: Bool = {
        let engine = AVAudioEngine()
        let format = engine.outputNode.outputFormat(forBus: 0)
        return format.sampleRate > 0 && format.channelCount > 0
    }()

    private static let font = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/SoundFonts/FreesoundGHB.sf2")

    private static func settings() -> SoundSettings {
        SoundSettings(
            defaults: UserDefaults(suiteName: "StartsAudioOnPlay-\(UUID().uuidString)")!,
            installedPlugins: { [] }, bundledSoundFont: { font }, installSoundFont: { $0 }
        )
    }

    private func loadedEngine(_ settings: SoundSettings = settings()) -> PlaybackEngine {
        let tune = Tune(
            title: "T", composer: nil, tempo: 60, timeSignature: "4/4",
            parts: [TunePart(measures: [Measure(notes: (0..<64).map { NoteEvent(pitch: $0 % 2 == 0 ? .b : .e, duration: 0.25, embellishment: nil) })])]
        )
        let engine = PlaybackEngine(settings: settings, startsAudioOnPlay: true, coordinator: PlaybackCoordinator())
        engine.load(voices: [Voice(id: "melody", name: "Melody", tune: tune, displayTempoScaleFactor: 1)])
        return engine
    }

    /// The loudest sample heard over `seconds`.
    private func peak(of engine: PlaybackEngine, seconds: Double) async throws -> Float {
        final class Box: @unchecked Sendable { let lock = NSLock(); var value: Float = 0 }
        let box = Box()
        let mixer = engine.engine.mainMixerNode
        let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let loudest = (0..<Int(buffer.frameLength)).map { abs(data[0][$0]) }.max() ?? 0
            box.lock.withLock { box.value = max(box.value, loudest) }
        }
        mixer.installTap(onBus: 0, bufferSize: 4096, format: nil, block: tap)
        try await Task.sleep(for: .seconds(seconds))
        mixer.removeTap(onBus: 0)
        return box.lock.withLock { box.value }
    }

    @Test func nothingRunsUntilPlay() {
        #expect(!loadedEngine().isAudioRunning)
    }

    @Test(.enabled(if: hasOutput)) func playIsHeardThenAudioStopsOnceQuiet() async throws {
        let engine = loadedEngine()
        engine.play()
        #expect(engine.isAudioRunning)
        #expect(try await peak(of: engine, seconds: 0.6) > 0.01)
        engine.pause()
        try await Task.sleep(for: .seconds(1.8))
        #expect(!engine.isAudioRunning)
        engine.play()
        #expect(try await peak(of: engine, seconds: 0.6) > 0.01)
        engine.stop()
    }

    @Test(.enabled(if: hasOutput)) func isHeardAfterChangingSoundFont() async throws {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sf2")
        try FileManager.default.copyItem(at: Self.font, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        let settings = Self.settings()
        let engine = loadedEngine(settings)
        settings.source = .soundFont(path: copy.path)
        #expect(!engine.isAudioRunning)
        engine.play()
        #expect(try await peak(of: engine, seconds: 0.6) > 0.01)
        settings.source = .soundFont(path: Self.font.path)
        #expect(engine.state == .playing)
        #expect(try await peak(of: engine, seconds: 0.6) > 0.01)
        engine.stop()
    }

    @Test(.enabled(if: hasOutput)) func isHeardAfterAnExport() async throws {
        let engine = loadedEngine()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let failed: Bool = await withCheckedContinuation { done in
            engine.exportAudio(to: url, format: .wav) { result in
                if case .failure = result { done.resume(returning: true) } else { done.resume(returning: false) }
            }
        }
        #expect(!failed)
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData)
        #expect((0..<Int(buffer.frameLength)).contains { abs(data[0][$0]) > 0.01 })
        engine.play()
        #expect(try await peak(of: engine, seconds: 0.6) > 0.01)
        engine.stop()
    }

    @Test func playDoesNothingWhenAudioCantStart() {
        let engine = loadedEngine()
        var problem: String?
        engine.onAudioProblem = { problem = $0 }
        engine.willStartAudio = { throw CancellationError() }
        engine.play()
        #expect(engine.state == .stopped)
        #expect(problem != nil)
    }
}
