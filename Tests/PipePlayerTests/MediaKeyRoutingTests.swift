import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

// Serialized: real AVAudioEngines, same as PlaybackEngineTests.
@Suite(.serialized)
@MainActor
struct MediaKeyRoutingTests {
    private func loadedEngine() -> PlaybackEngine {
        let tune = Tune(
            title: "T", composer: nil, tempo: 60, timeSignature: "4/4",
            parts: [TunePart(measures: [Measure(notes: Array(repeating: NoteEvent(pitch: .b, duration: 4, embellishment: nil), count: 8))])]
        )
        let engine = PlaybackEngine()
        engine.load(voices: [Voice(id: "melody", name: "Melody", tune: tune, displayTempoScaleFactor: 1)])
        return engine
    }

    @Test func playPauseStopsThePlayingTabNotTheFirst() {
        let router = NowPlayingController.shared
        let first = loadedEngine()
        let second = loadedEngine()
        router.register(first)
        router.register(second)
        defer { first.stop(); second.stop(); router.unregister(first); router.unregister(second) }

        second.play()
        #expect(router.target === second)
        _ = router.togglePlayPause()
        #expect(second.state == .paused)
        #expect(first.state != .playing)

        // Pressed again, the same tab resumes.
        _ = router.togglePlayPause()
        #expect(second.state == .playing)
        #expect(first.state != .playing)
    }

    @Test func aClosedTabIsNoLongerTheTarget() {
        let router = NowPlayingController.shared
        let first = loadedEngine()
        let second = loadedEngine()
        router.register(first)
        router.register(second)
        defer { first.stop(); second.stop(); router.unregister(first) }

        second.play()
        second.stop()
        #expect(router.target === second)
        router.unregister(second)
        // Not "is first": the router is app-wide, and suites running
        // alongside have tabs in it too.
        #expect(router.target != nil)
        #expect(router.target !== second)
    }
}
