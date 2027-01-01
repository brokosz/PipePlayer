import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
@Suite(.serialized)
struct MetronomeEngineTests {

    private let metronome = MetronomeSettings(defaults: SoundSettingsTests.scratch())

    private func makeEngine() -> PlaybackEngine {
        PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()), metronome: metronome, coordinator: PlaybackCoordinator())
    }

    private func voice(_ meter: String, _ bars: [[Double]], id: String = "m") -> Voice {
        let measures = bars.map { lengths in
            Measure(notes: lengths.map { NoteEvent(pitch: .b, duration: $0, embellishment: nil) }, meter: Meter(meter))
        }
        return Voice(id: id, name: id, tune: Tune(title: "T", composer: nil, tempo: 60, timeSignature: meter,
                                                  parts: [TunePart(measures: measures)]))
    }

    private func segment(_ meter: String, _ bars: [[Double]], tempo: Double = 60, id: String = "m") -> PlaybackSegment {
        PlaybackSegment(voices: [voice(meter, bars, id: id)], tempo: tempo, displayTempoScaleFactor: 1)
    }

    private func times(_ engine: PlaybackEngine, beat: Int) -> [Double] {
        engine.clicks.filter { $0.click.place == .beat && $0.click.beat == beat }.map { ($0.time * 1e6).rounded() / 1e6 }
    }

    // MARK: - Following the tune

    @Test func clicksFollowASet() {
        let engine = makeEngine()
        engine.load(segments: [segment("2/4", [[2]], id: "a"), segment("6/8", [[3]], tempo: 90, id: "b")])
        #expect(times(engine, beat: 1) == [0, 2])
        #expect(times(engine, beat: 2) == [1, 3])
        #expect(engine.currentMeter == Meter("2/4"))
        engine.seek(to: 2.5)
        #expect(engine.currentMeter == Meter("6/8"))
    }

    @Test func tempoChangeMovesTheClicks() {
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2]])])
        engine.tempo = 120
        #expect(times(engine, beat: 2) == [0.5])
    }

    @Test func mutingTheMelodyKeepsTheClicks() {
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2]], id: "a"), voice("2/4", [[1, 1]], id: "b")])
        let before = engine.clicks
        engine.setVoiceMuted(id: "a", muted: true)
        #expect(!before.isEmpty)
        #expect(engine.clicks == before)
    }

    @Test func nothingLoadedHasNoMeter() {
        let engine = makeEngine()
        #expect(engine.currentMeter == nil)
        #expect(engine.clicks.isEmpty)
    }

    // MARK: - Keeping to itself

    private func isClick(_ event: ScheduledMIDIEvent) -> Bool {
        if case .click = event.kind { return true }
        return false
    }

    @Test func eventsAndExportHaveNoClicks() {
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2], [2]])])
        let plain = engine.exportTimeline()
        engine.isMetronomeOn = true
        metronome.countIn = .twoBars
        #expect(!engine.clicks.isEmpty)
        #expect(!engine.events.contains(where: isClick))
        #expect(engine.exportTimeline() == plain)
        #expect(engine.duration == 4)
    }

    @Test func settingsDoNotDisturbTheNotes() {
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2], [2]])])
        engine.seek(to: 1)
        engine.play()
        defer { engine.stop() }
        let rebuilds = engine.eventRebuilds
        engine.isMetronomeOn = true
        metronome.pattern.subdivision = .triplets
        metronome.volume = 0.2
        #expect(engine.eventRebuilds == rebuilds)
        #expect(engine.playbackAnchorOffset == 1)
        #expect(abs(engine.clickPlayer.volume - 0.2) < 1e-6)
    }

    /// Clicks heard in half a second of a fast tune.
    private func clicksHeard(_ setUp: (PlaybackEngine) -> Void) async throws -> Int {
        let engine = makeEngine()
        var segment = segment("2/4", Array(repeating: [2], count: 40))
        segment.tempo = 600
        engine.load(segments: [segment])
        setUp(engine)
        engine.play()
        try await Task.sleep(for: .milliseconds(500))
        engine.stop()
        return engine.clickPlayer.playCount
    }

    @Test(.enabled(if: AudioOutput.isAvailable)) func clicksPlayOnlyWhenOn() async throws {
        #expect(try await clicksHeard { _ in } == 0)
        #expect(try await clicksHeard { $0.isMetronomeOn = true } > 1)
        #expect(try await clicksHeard { $0.isMetronomeOn = true; $0.isMIDIOutputEnabled = true } > 1)
    }

    @Test(.enabled(if: AudioOutput.isAvailable)) func countInPlaysWithTheMetronomeOff() async throws {
        metronome.countIn = .oneBar
        // One bar of 2/4: two clicks, then the tune with none.
        #expect(try await clicksHeard { _ in } == 2)
    }

    @Test func theMainVolumeLeavesTheClickAlone() {
        let engine = makeEngine()
        metronome.volume = 0.9
        engine.volume = 0
        #expect(engine.outputVolume == 0)
        #expect(engine.masterVolume == 1)
        #expect(abs(engine.clickPlayer.volume - 0.9) < 1e-6)
    }

    @Test func choosingASoundReachesThePlayer() {
        let engine = makeEngine()
        #expect(engine.clickPlayer.voice == .click)
        metronome.voice = .beep
        #expect(engine.clickPlayer.voice == .beep)
    }

    // MARK: - Loops

    @Test func wholeTuneLoopWrapsInTheScheduler() {
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2], [2]])])
        engine.cycleLoopMode()
        #expect(engine.loopMode == .tune)
        engine.play()
        defer { engine.stop() }
        #expect(engine.activeLoop == 0..<4)
        #expect(engine.loopRange == nil)
    }

    @Test func wholeTuneLoopComesRoundAgain() async throws {
        let engine = makeEngine()
        var short = segment("2/4", [[2]])
        short.tempo = 600 // 0.2 seconds
        engine.load(segments: [short])
        engine.cycleLoopMode()
        engine.play()
        try await Task.sleep(for: .milliseconds(500))
        #expect(engine.state == .playing)
        #expect(engine.currentTime < 0.2)
        engine.stop()
    }

    @Test func leadInBeforeAWholeTuneLoop() async throws {
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2], [2]])])
        engine.cycleLoopMode()
        engine.isLeadInEnabled = true
        engine.play()
        #expect(engine.playbackAnchorOffset == -2)
        // The clock waits at 0, however long the lead-in has run.
        try await Task.sleep(for: .milliseconds(150))
        #expect(engine.currentTime == 0)
        engine.stop()
    }

    // MARK: - Count-in

    @Test func countInLengths() {
        func length(_ countIn: CountIn, _ meter: String, _ bars: [[Double]], tempo: Double = 60) -> Double {
            metronome.countIn = countIn
            let engine = makeEngine()
            engine.load(segments: [segment(meter, bars, tempo: tempo)])
            return engine.countInDuration
        }
        #expect(length(.off, "4/4", [[4]]) == 0)
        #expect(length(.oneBar, "4/4", [[4]]) == 4)
        #expect(length(.twoBars, "4/4", [[4]]) == 8)
        #expect(abs(length(.twoBars, "6/8", [[3]], tempo: 90) - 4) < 1e-9)
        #expect(length(.oneBar, "4/4", [[1], [4]]) == 3)
    }

    @Test func countInAndLeadInOverlap() {
        let engine = makeEngine()
        engine.load(voices: [voice("4/4", [[4]])])
        engine.isLeadInEnabled = true
        engine.play()
        #expect(engine.playbackAnchorOffset == -2)
        engine.stop()
        metronome.countIn = .oneBar
        engine.play()
        #expect(engine.playbackAnchorOffset == -4)
        engine.stop()
    }

    @Test func noCountInMidTuneOrInAPartLoop() {
        metronome.countIn = .oneBar
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2], [2]])])
        engine.seek(to: 1)
        engine.play()
        #expect(engine.playbackAnchorOffset == 1)
        engine.stop()
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        #expect(engine.loopMode == .part)
        engine.play()
        #expect(engine.playbackAnchorOffset == 0)
        engine.stop()
    }

    @Test func pausingDuringTheCountInStartsItAgain() async throws {
        metronome.countIn = .oneBar
        let engine = makeEngine()
        engine.load(voices: [voice("4/4", [[4]])])
        engine.play()
        try await Task.sleep(for: .milliseconds(100))
        engine.pause()
        #expect(engine.currentTime == 0)
        engine.play()
        #expect(engine.playbackAnchorOffset == -4)
        engine.stop()
    }

    @Test func changesDuringTheCountInCountAgain() {
        metronome.countIn = .oneBar
        let engine = makeEngine()
        engine.load(voices: [voice("4/4", [[4], [4]], id: "a"), voice("4/4", [[4], [4]], id: "b")])
        engine.play()
        defer { engine.stop() }
        engine.tempo = 120
        #expect(engine.playbackAnchorOffset == -2)
        engine.setVoiceMuted(id: "b", muted: true)
        #expect(engine.playbackAnchorOffset == -2)
        for _ in 0..<3 { // the whole tune, one part, off
            engine.cycleLoopMode()
            #expect(engine.playbackAnchorOffset == -2)
        }
    }

    @Test func changesAfterTheCountInDoNot() async throws {
        metronome.countIn = .oneBar
        let engine = makeEngine()
        var short = segment("2/4", Array(repeating: [2], count: 40))
        short.tempo = 1200 // a tenth of a second to the bar
        engine.load(segments: [short])
        engine.play()
        defer { engine.stop() }
        try await eventually { engine.currentTime > 0 }
        engine.tempo = 600
        #expect(engine.playbackAnchorOffset > 0)
    }

    @Test func everyVoiceMutedStillPlaysTheClick() {
        let engine = makeEngine()
        engine.load(voices: [voice("2/4", [[2], [2]], id: "a"), voice("2/4", [[2], [2]], id: "b")])
        engine.setVoiceMuted(id: "a", muted: true)
        engine.setVoiceMuted(id: "b", muted: true)
        engine.isMetronomeOn = true
        engine.play()
        #expect(engine.state == .playing)
        engine.pause()
        engine.play()
        #expect(engine.state == .playing)
        engine.stop()
    }
}
