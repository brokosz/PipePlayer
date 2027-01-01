import Testing
import AVFoundation
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

// Serialized rather than the default parallel execution: each test spins up
// a real AVAudioEngine, and the export tests wait on a real (if very short)
// scheduler run to complete — running those concurrently with each other
// hit a genuine hang, presumably CoreAudio/HAL contention across
// simultaneously-starting engine instances rather than anything in
// PlaybackEngine's own logic.
@Suite(.serialized)
@MainActor
struct PlaybackEngineTests {

    private func voice(timeSignature: String, tempo: Double, displayTempoScaleFactor: Double = 1.0) -> Voice {
        let tune = Tune(
            title: "T", composer: nil, tempo: tempo, timeSignature: timeSignature,
            parts: [TunePart(measures: [Measure(notes: [NoteEvent(pitch: .b, duration: 0.5, embellishment: nil)])])]
        )
        return Voice(id: "melody", name: "Melody", tune: tune, displayTempoScaleFactor: displayTempoScaleFactor)
    }

    @Test func displayTempoHalvesActualTempoUnderCutTime() {
        let engine = PlaybackEngine()
        engine.load(voices: [voice(timeSignature: "2/2", tempo: 160, displayTempoScaleFactor: 2.0)])
        #expect(engine.tempo == 160)
        #expect(engine.displayTempo == 80)
    }

    @Test func displayTempoMatchesActualTempoOutsideCutTime() {
        let engine = PlaybackEngine()
        engine.load(voices: [voice(timeSignature: "4/4", tempo: 90)])
        #expect(engine.tempo == 90)
        #expect(engine.displayTempo == 90)
    }

    @Test func settingDisplayTempoUnderCutTimeDoublesActualTempo() {
        let engine = PlaybackEngine()
        engine.load(voices: [voice(timeSignature: "2/2", tempo: 160, displayTempoScaleFactor: 2.0)])
        engine.displayTempo = 100
        #expect(engine.tempo == 200)
    }

    @Test func displayTempoDividesByFactorForCompoundMeter() {
        // A jig's actual playback tempo is quarter-note-equivalent (198),
        // scaled up 1.5x by BWWParser from the written dotted-quarter value
        // (132) — the display should undo exactly that, not a flat halving.
        let engine = PlaybackEngine()
        engine.load(voices: [voice(timeSignature: "6/8", tempo: 198, displayTempoScaleFactor: 1.5)])
        #expect(engine.displayTempo == 132)
    }

    @Test func instrumentProgramPersistsAcrossInstances() {
        let defaults = UserDefaults.standard
        let key = "PipePlayer.instrumentProgram"
        let original = defaults.object(forKey: key)
        defer {
            if let original { defaults.set(original, forKey: key) } else { defaults.removeObject(forKey: key) }
        }

        let first = PlaybackEngine()
        first.instrumentProgram = 42

        let second = PlaybackEngine()
        #expect(second.instrumentProgram == 42)
    }

    @Test func droneTogglesAcrossFullPlaybackLifecycleWithoutCrashing() {
        // No public seam to assert the actual startNote/stopNote(36, ...)
        // calls reached the sampler (would need a mockable instrument
        // abstraction, out of scope here) — this exercises play, toggling
        // mid-playback, seek, pause, stop, and a loop restart with the
        // drone on, confirming those code paths (play/pause/stop/seek/
        // handleFinished's loop branch) don't crash or leave state broken.
        let engine = PlaybackEngine()
        engine.load(voices: [voice(timeSignature: "4/4", tempo: 90)])
        engine.isDroneEnabled = true
        engine.play()
        #expect(engine.state == .playing)
        engine.isDroneEnabled = false
        engine.isDroneEnabled = true
        engine.seek(to: 0)
        engine.pause()
        #expect(engine.state == .paused)
        engine.play()
        engine.stop()
        #expect(engine.state == .stopped)
    }

    @Test func exportWritesANonEmptyAudioFile() async throws {
        let engine = PlaybackEngine()
        // Fast tempo — the fixture tune is a single half-beat note, so this
        // finishes (and the export completion fires) in well under a second
        // of real time, keeping the test itself fast despite export being a
        // real-time capture rather than an offline render.
        engine.load(voices: [voice(timeSignature: "2/4", tempo: 240)])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            engine.exportAudio(to: url, format: .wav) { result in
                continuation.resume(with: result)
            }
        }

        #expect(!engine.isExporting)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        #expect((size ?? 0) > 0)
    }

    @Test func exportFailsCleanlyWithNoTuneLoaded() {
        // No tune loaded means the completion fires synchronously (before
        // any scheduler/audio work starts), so this doesn't need to await
        // anything.
        let engine = PlaybackEngine()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        var capturedError: Error?
        engine.exportAudio(to: url, format: .wav) { result in
            if case .failure(let error) = result { capturedError = error }
        }
        #expect(capturedError != nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func exportRestoresLoopModeAfterFinishing() async throws {
        let engine = PlaybackEngine()
        engine.load(voices: [voice(timeSignature: "2/4", tempo: 240)])
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            engine.exportAudio(to: url, format: .wav) { result in
                continuation.resume(with: result)
            }
        }

        // Export forces exactly one pass regardless of the Loop toggle, but
        // shouldn't silently clear the user's actual Loop setting afterward.
        #expect(engine.loopMode == .part)
    }

    // MARK: - Part looping

    /// Two parts, two beats each: at tempo 60, part 1 is 0..<2, part 2 2..<4.
    private func twoPartVoice() -> Voice {
        func part(_ pitch: Pitch) -> TunePart {
            TunePart(measures: [Measure(notes: [
                NoteEvent(pitch: pitch, duration: 1, embellishment: nil),
                NoteEvent(pitch: pitch, duration: 1, embellishment: nil)
            ])])
        }
        let tune = Tune(title: "T", composer: nil, tempo: 60, timeSignature: "2/4", parts: [part(.b), part(.d)])
        return Voice(id: "melody", name: "Melody", tune: tune)
    }

    @Test func loopButtonCyclesThroughThreeModes() {
        let engine = PlaybackEngine()
        engine.load(voices: [twoPartVoice()])
        #expect(engine.loopMode == .off)
        engine.cycleLoopMode()
        #expect(engine.loopMode == .tune)
        #expect(engine.loopRange == nil)
        engine.cycleLoopMode()
        #expect(engine.loopMode == .part)
        engine.cycleLoopMode()
        #expect(engine.loopMode == .off)
        #expect(engine.loopedParts == nil)
    }

    @Test func partModeLoopsThePartAtThePlayhead() {
        let engine = PlaybackEngine()
        engine.load(voices: [twoPartVoice()])
        engine.seek(to: 3)
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        #expect(engine.loopedParts == 1...1)
        #expect(engine.loopRange == 2..<4)
    }

    @Test func seekingIntoAnotherPartMovesTheLoop() {
        let engine = PlaybackEngine()
        engine.load(voices: [twoPartVoice()])
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        #expect(engine.loopedParts == 0...0)
        engine.seek(to: 2.5)
        #expect(engine.loopedParts == 1...1)
    }

    @Test func tempoChangeRescalesTheLoop() {
        let engine = PlaybackEngine()
        engine.load(voices: [twoPartVoice()])
        engine.seek(to: 3)
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        engine.tempo = 120
        #expect(engine.loopedParts == 1...1)
        #expect(engine.loopRange == 1..<2)
    }

    @Test func loadingATuneClearsTheLoopedPart() {
        let engine = PlaybackEngine()
        engine.load(voices: [twoPartVoice()])
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        engine.load(voices: [twoPartVoice()])
        #expect(engine.loopedParts == 0...0)
        #expect(engine.loopMode == .part)
    }

    // MARK: - Segments (set lists)

    /// One part, four one-beat notes, at `tempo`.
    private func segment(_ pitch: Pitch, tempo: Double) -> PlaybackSegment {
        let tune = Tune(
            title: "\(pitch)", composer: nil, tempo: tempo, timeSignature: "4/4",
            parts: [TunePart(measures: [Measure(notes: Array(repeating: NoteEvent(pitch: pitch, duration: 1, embellishment: nil), count: 4))])]
        )
        return PlaybackSegment(voices: [Voice(id: "melody", name: "Melody", tune: tune)], tempo: tempo, displayTempoScaleFactor: 1)
    }

    private func twoTuneSet() -> PlaybackEngine {
        let engine = PlaybackEngine()
        engine.load(segments: [segment(.lowA, tempo: 60), segment(.d, tempo: 120)])
        return engine
    }

    @Test func segmentsPlayBackToBack() {
        let engine = twoTuneSet()
        #expect(engine.segmentStarts == [0, 4])
        #expect(engine.duration == 6)
    }

    @Test func theJoinHasNoGap() {
        let engine = twoTuneSet()
        let lastOffOfA = engine.events.last { $0.kind == .noteOff && $0.note == UInt8(Pitch.lowA.rawValue) }
        let firstOnOfB = engine.events.first { $0.kind == .noteOn && $0.note == UInt8(Pitch.d.rawValue) }
        #expect(lastOffOfA?.time == 4)
        #expect(firstOnOfB?.time == 4)
    }

    @Test func tempoFollowsThePlayhead() {
        let engine = twoTuneSet()
        engine.seek(to: 1)
        #expect(engine.tempo == 60)
        engine.seek(to: 5)
        #expect(engine.tempo == 120)
        #expect(engine.currentSegmentIndex == 1)
    }

    @Test func changingTempoOnlyMovesTheCurrentTune() {
        let engine = twoTuneSet()
        var reported: (Int, Double)?
        engine.onSegmentTempoChange = { reported = ($0, $1) }
        engine.seek(to: 5)
        engine.tempo = 60
        #expect(engine.segmentStarts == [0, 4])
        #expect(engine.currentTime == 6)
        #expect(engine.duration == 8)
        #expect(reported?.0 == 1)
        #expect(reported?.1 == 60)
    }

    @Test func partLoopWorksInTheSecondTune() {
        let engine = twoTuneSet()
        engine.seek(to: 5)
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        #expect(engine.loopRange == 4..<6)
    }

    /// MIDI Out hands the notes to another instrument, so the built-in one
    /// goes quiet rather than doubling it.
    @Test func midiOutSilencesTheBuiltInInstrument() {
        let engine = PlaybackEngine()
        #expect(engine.playsThroughInstrument)
        engine.isMIDIOutputEnabled = true
        #expect(!engine.playsThroughInstrument)
        engine.isMIDIOutputEnabled = false
        #expect(engine.playsThroughInstrument)
    }

    @Test func loopButtonInASetCyclesThroughFourModes() {
        let engine = twoTuneSet()
        engine.cycleLoopMode()
        #expect(engine.loopMode == .tune)
        engine.cycleLoopMode()
        #expect(engine.loopMode == .tuneInSet)
        engine.cycleLoopMode()
        #expect(engine.loopMode == .part)
        engine.cycleLoopMode()
        #expect(engine.loopMode == .off)
    }

    @Test func tuneInSetLoopsTheTuneAtThePlayhead() {
        let engine = twoTuneSet()
        engine.seek(to: 5)
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        #expect(engine.loopRange == 4..<6)
        // Clicking another tune in the list loops that one instead.
        engine.seek(to: 1)
        #expect(engine.loopRange == 0..<4)
    }

    @Test func tuneInSetFallsBackToTuneWhenOnlyOneTuneIsLeft() {
        let engine = twoTuneSet()
        engine.cycleLoopMode()
        engine.cycleLoopMode()
        engine.load(segments: [segment(.lowA, tempo: 60)])
        #expect(engine.loopMode == .tune)
        #expect(engine.loopRange == nil)
    }

    /// What Now Playing and export name — the tune at the playhead, so a
    /// set (which has no single `voices` list) still has one.
    @Test func currentTitleFollowsThePlayhead() {
        let engine = twoTuneSet()
        #expect(engine.currentTitle == "lowA")
        engine.seek(to: 5)
        #expect(engine.currentTitle == "d")
    }

    /// A focused tempo field commits only what the user typed — not a
    /// value left over from the previous tune in a set.
    @Test func tempoDraftCommitsOnlyEdits() {
        #expect(TempoDraft.valueToCommit(draft: "90", original: "90") == nil)
        #expect(TempoDraft.valueToCommit(draft: "84", original: "90") == 84)
        #expect(TempoDraft.valueToCommit(draft: "x", original: "90") == nil)
    }

    @Test func currentVoicesFollowThePlayhead() {
        let engine = twoTuneSet()
        #expect(engine.currentVoices.first?.tune.title == "lowA")
        engine.seek(to: 5)
        #expect(engine.currentVoices.first?.tune.title == "d")
    }

    @Test func singleTuneTimelineMatchesPlayOrder() {
        let engine = PlaybackEngine()
        let tune = segment(.lowA, tempo: 90).voices[0].tune
        engine.load(voices: [Voice(id: "melody", name: "Melody", tune: tune)])
        let expanded = EmbellishmentExpander.expand(tune: PerformanceStyle.apply(to: tune))
        #expect(engine.partTimeline == PlayOrder.timeline(of: expanded, tempo: 90))
        #expect(engine.segments.count == 1)
        #expect(engine.voices.count == 1)
    }

    @Test func scaledEventsLeavesNoteOnVelocityAtFullScale() {
        let events = [ScheduledMIDIEvent(time: 0, kind: .noteOn, note: 69, velocity: 100)]
        let result = PlaybackEngine.scaledEvents(events, velocityScale: 1.0)
        #expect(result == events)
    }

    @Test func scaledEventsAppliesHarmonyVoiceScaleToNoteOnOnly() {
        let events = [
            ScheduledMIDIEvent(time: 0, kind: .noteOn, note: 69, velocity: 100),
            ScheduledMIDIEvent(time: 1, kind: .noteOff, note: 69, velocity: 0)
        ]
        let result = PlaybackEngine.scaledEvents(events, velocityScale: PlaybackEngine.harmonyVoiceVelocityScale)
        #expect(result[0].velocity == 70) // 100 * 0.7
        #expect(result[1].velocity == 0)  // note-off untouched
    }

    // MARK: - Shared sound settings

    private static let systemDLS = "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"

    @Test func everyEngineFollowsTheSharedSource() {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let a = PlaybackEngine(settings: settings)
        let b = PlaybackEngine(settings: settings)
        #expect(a.appliedSource == .builtIn)
        settings.source = .soundFont(path: Self.systemDLS)
        #expect(a.appliedSource == .soundFont(path: Self.systemDLS))
        #expect(b.appliedSource == .soundFont(path: Self.systemDLS))
        settings.source = .builtIn
        #expect(a.appliedSource == .builtIn)
        #expect(b.appliedSource == .builtIn)
    }

    @Test func restoredPresetOutsideTheFontFallsBackToFirst() {
        #expect(PlaybackEngine.restoredProgram(99, presets: [5, 9]) == 5)
        #expect(PlaybackEngine.restoredProgram(9, presets: [5, 9]) == 9)
        // Built-in General MIDI has no preset list: any GM program stands.
        #expect(PlaybackEngine.restoredProgram(22, presets: []) == 22)
    }

    @Test func restoringAPresetDoesNotChangeLastPicked() {
        let engine = PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()))
        engine.instrumentProgram = 109
        engine.restoreInstrument(program: 22)
        #expect(engine.instrumentProgram == 22)
        #expect(UserDefaults.standard.integer(forKey: "PipePlayer.instrumentProgram") == 109)
    }

    @Test func levelsComeFromSettings() async throws {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        settings.harmonyLevel = 0.5
        let engine = PlaybackEngine(settings: settings)
        engine.load(voices: [Self.oneNote("melody", .highA), Self.oneNote("harm", .lowA)])
        let harmony = { engine.events.first { $0.kind == .noteOn && $0.note == Pitch.lowA.rawValue }?.velocity }
        #expect(harmony() == UInt8((Double(MIDIEventBuilder.defaultVelocity) * 0.5).rounded()))
        settings.harmonyLevel = 0.2
        try await eventually { harmony() == UInt8((Double(MIDIEventBuilder.defaultVelocity) * 0.2).rounded()) }
        #expect(harmony() == UInt8((Double(MIDIEventBuilder.defaultVelocity) * 0.2).rounded()))
        settings.volume = 0.3
        #expect(engine.volume == 0.3)
    }

    static func oneNote(_ id: String, _ pitch: Pitch) -> Voice {
        Voice(id: id, name: id, tune: Tune(title: "T", composer: nil, tempo: 90, timeSignature: "4/4",
            parts: [TunePart(measures: [Measure(notes: [NoteEvent(pitch: pitch, duration: 1, embellishment: nil)])])]))
    }

    /// An instrument plugin that's always installed (Apple's own).
    static func applePlugin() throws -> PluginID {
        let component = try #require(AudioUnitCatalog.availableInstruments().first { $0.manufacturerName.contains("Apple") })
        return PluginID(component)
    }

    /// Holds each plugin load until the test finishes it.
    final class HeldLoads: @unchecked Sendable {
        var completions: [(AVAudioUnit?, Error?) -> Void] = []
        func loader() -> PlaybackEngine.AudioUnitLoader {
            { [self] _, done in completions.append(done) }
        }
    }

    final class SpySampler: AVAudioUnitSampler, @unchecked Sendable {
        var stops = 0
        override func stopNote(_ note: UInt8, onChannel channel: UInt8) {
            stops += 1
            super.stopNote(note, onChannel: channel)
        }
    }

    final class DroneSpySampler: AVAudioUnitSampler, @unchecked Sendable {
        var droneStarts = 0
        override func startNote(_ note: UInt8, withVelocity velocity: UInt8, onChannel channel: UInt8) {
            if note == 36 { droneStarts += 1 }
            super.startNote(note, withVelocity: velocity, onChannel: channel)
        }
    }

    /// What a group of samplers was doing at once, across threads.
    final class SamplerTraffic: @unchecked Sendable {
        private let lock = NSLock()
        private var loading = 0, begun = 0, overlaps = 0, releases = 0, releasesMidLoad = 0
        var loadsBegun: Int { lock.withLock { begun } }
        var loadsInProgress: Int { lock.withLock { loading } }
        var overlappingLoads: Int { lock.withLock { overlaps } }
        var released: Int { lock.withLock { releases } }
        var releasedMidLoad: Int { lock.withLock { releasesMidLoad } }

        func load() {
            lock.withLock {
                if loading > 0 { overlaps += 1 }
                loading += 1
                begun += 1
            }
            Thread.sleep(forTimeInterval: 0.1)
            lock.withLock { loading -= 1 }
        }

        func release() {
            lock.withLock {
                releases += 1
                if loading > 0 { releasesMidLoad += 1 }
            }
        }
    }

    /// Loads nothing, slowly, so a collision is recorded instead of crashing.
    final class TrafficSpySampler: AVAudioUnitSampler, @unchecked Sendable {
        var traffic: SamplerTraffic?
        override func loadSoundBankInstrument(at url: URL, program: UInt8, bankMSB: UInt8, bankLSB: UInt8) throws {
            traffic?.load()
        }
        deinit { traffic?.release() }
    }

    private func trafficEngine(_ traffic: SamplerTraffic) -> PlaybackEngine {
        // Drained here, so the engine is left holding the only reference.
        autoreleasepool {
            let spy = TrafficSpySampler()
            spy.traffic = traffic
            let engine = PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()), sampler: spy)
            engine.load(voices: [voice(timeSignature: "2/4", tempo: 240)])
            return engine
        }
    }

    /// Exports from `engine`, running `body` on the main thread while the
    /// export is loading its instrument on its own.
    private func duringExportsLoad(of engine: PlaybackEngine, _ traffic: SamplerTraffic, _ body: () -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let before = traffic.loadsBegun
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            engine.exportAudio(to: url, format: .wav) { continuation.resume(with: $0) }
            let deadline = Date().addingTimeInterval(10)
            while traffic.loadsBegun == before, Date() < deadline { usleep(1000) }
            #expect(traffic.loadsInProgress == 1)
            body()
        }
    }

    // CoreAudio shares loaded banks between samplers without locking, so one
    // tab loading during another's export trapped inside CoreAudio.
    @Test func anotherTabsLoadWaitsForAnExportsLoad() async throws {
        let traffic = SamplerTraffic()
        let exporting = trafficEngine(traffic), other = trafficEngine(traffic)
        let before = traffic.loadsBegun
        try await duringExportsLoad(of: exporting, traffic) { other.restoreInstrument(program: 42) }
        #expect(traffic.loadsBegun == before + 2)
        #expect(traffic.overlappingLoads == 0)
    }

    // Freeing a sampler lets go of its bank, which a load may be reading.
    @Test func closingATabWaitsForAnExportsLoad() async throws {
        let traffic = SamplerTraffic()
        let exporting = trafficEngine(traffic)
        var closing: PlaybackEngine? = trafficEngine(traffic)
        try await duringExportsLoad(of: exporting, traffic) {
            #expect(closing != nil)
            closing = nil
            #expect(traffic.released == 1)
        }
        #expect(traffic.releasedMidLoad == 0)
    }

    // The real sampler: starting one engine while another stops trapped
    // inside CoreAudio too. A regression ends the whole test run (signal 5).
    @Test func exportsInTwoTabsAtOnceBothFinish() async {
        for _ in 0..<20 {
            let engines = [PlaybackEngine(), PlaybackEngine()]
            var results: [Result<Void, Error>] = []
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                for engine in engines {
                    engine.load(voices: [voice(timeSignature: "2/4", tempo: 240)])
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
                    engine.exportAudio(to: url, format: .wav) { result in
                        try? FileManager.default.removeItem(at: url)
                        results.append(result)
                        if results.count == engines.count { continuation.resume() }
                    }
                }
            }
            #expect(results.allSatisfy { (try? $0.get()) != nil })
        }
    }

    // The sampler drops note-ons sent in the first render cycle or so after
    // loadSoundBankInstrument reloads it. Melody notes recover on the next
    // note; the held drone stayed silent (switching SoundFont mid-tune
    // restarts it straight after the load, and the self-heal tick only
    // checks the note count, which said it was on).
    @Test func droneIsResentOnceANewSoundFontHasSettled() async throws {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let spy = DroneSpySampler()
        let engine = PlaybackEngine(settings: settings, sampler: spy, coordinator: PlaybackCoordinator())
        engine.load(voices: [voice(timeSignature: "4/4", tempo: 30)])
        engine.isDroneEnabled = true
        engine.play()
        defer { engine.stop() }
        settings.source = .soundFont(path: Self.systemDLS)
        let immediate = spy.droneStarts
        try await eventually { spy.droneStarts > immediate }
        #expect(spy.droneStarts > immediate)
    }

    @Test func staleAudioUnitLoadIsDropped() async throws {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let engine = PlaybackEngine(settings: settings)
        let held = HeldLoads()
        engine.audioUnitLoader = held.loader()
        settings.source = .plugin(try Self.applePlugin())
        settings.source = .builtIn
        try #require(held.completions.count == 1)
        held.completions[0](AVAudioUnitSampler(), nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.appliedSource == .builtIn)
        #expect(engine.hostedComponent == nil)
        #expect(!engine.isLoadingAudioUnit)
    }

    @Test func failedPluginLoadFallsBackWithAReason() async throws {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let engine = PlaybackEngine(settings: settings)
        let held = HeldLoads()
        engine.audioUnitLoader = held.loader()
        let plugin = try Self.applePlugin()
        settings.source = .plugin(plugin)
        try #require(held.completions.count == 1)
        held.completions[0](nil, NSError(domain: "test", code: 1))
        try await eventually { settings.problem != nil }
        #expect(engine.appliedSource == .builtIn)
        #expect(!engine.isLoadingAudioUnit)
        #expect(settings.problem?.contains(plugin.name) == true)
    }

    @Test func samplerNotesAreSilencedWhileAPluginIsHosted() async throws {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let spy = SpySampler()
        let engine = PlaybackEngine(settings: settings, sampler: spy)
        let held = HeldLoads()
        engine.audioUnitLoader = held.loader()
        settings.source = .plugin(try Self.applePlugin())
        try #require(held.completions.count == 1)
        held.completions[0](AVAudioUnitSampler(), nil)
        try await eventually { engine.hostedComponent != nil }
        try #require(engine.hostedComponent != nil)
        spy.stops = 0
        engine.stop()
        // A note left on the sampler during the swap would otherwise ring forever.
        #expect(spy.stops > 0)
    }

    @Test func volumeReachesPlugins() {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let engine = PlaybackEngine(settings: settings)
        settings.volume = 0.3
        #expect(abs(engine.outputVolume - 0.3) < 0.0001)
    }

    @Test func reselectingTheSameSourceDoesNotReload() {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let engine = PlaybackEngine(settings: settings)
        settings.source = .soundFont(path: Self.systemDLS)
        let applied = engine.sourceApplications
        settings.source = .soundFont(path: Self.systemDLS)
        #expect(engine.sourceApplications == applied)
    }

    @Test func draggingALevelRebuildsOnceItSettles() async throws {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let engine = PlaybackEngine(settings: settings)
        engine.load(voices: [Self.oneNote("melody", .highA), Self.oneNote("harm", .lowA)])
        let before = engine.eventRebuilds
        for level in stride(from: 0.1, through: 0.6, by: 0.1) { settings.harmonyLevel = level }
        #expect(engine.eventRebuilds == before)
        try await eventually { engine.eventRebuilds > before }
        // Long enough for a second one to show.
        try await Task.sleep(for: .milliseconds(300))
        #expect(engine.eventRebuilds == before + 1)
    }

    @Test func sourceChangeDuringExportWaitsForTheExport() async throws {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let engine = PlaybackEngine(settings: settings)
        engine.load(voices: [voice(timeSignature: "2/4", tempo: 240)])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            engine.exportAudio(to: url, format: .wav) { continuation.resume(with: $0) }
            settings.source = .soundFont(path: Self.systemDLS)
            #expect(engine.appliedSource == .builtIn)
        }
        try await eventually { engine.appliedSource == .soundFont(path: Self.systemDLS) }
        #expect(engine.appliedSource == .soundFont(path: Self.systemDLS))
    }

    @Test func changingSourceWhilePlayingRestartsFromThePlayhead() {
        let settings = SoundSettings(defaults: SoundSettingsTests.scratch())
        let engine = PlaybackEngine(settings: settings)
        engine.load(voices: [twoPartVoice()])
        engine.play()
        engine.seek(to: 1)
        settings.source = .soundFont(path: Self.systemDLS)
        #expect(engine.state == .playing)
        #expect(abs(engine.currentTime - 1) < 0.2)
        engine.stop()
    }

    @Test func primaryVoicePlaysAtFullVelocityRegardlessOfVoiceCount() {
        // Primary (voices[0]) always plays at its own full velocity, no
        // matter how many voices are loaded — an earlier version also
        // scaled the melody down by 1/sqrt(activeVoiceCount) to keep the
        // combined ensemble level in check, but that meant the melody was
        // never actually at full volume in a multi-voice tune (down ~42%
        // with 3 voices) — reported as "overall volume is down a lot" even
        // with every volume control maxed. Harmony voices stay tempered by
        // harmonyVoiceVelocityScale alone; the combined level genuinely
        // being louder with more parts playing is expected, not a bug.
        // Distinct pitches per voice let the resulting merged event list be
        // matched back to which voice each note-on actually came from.
        func singleNoteVoice(id: String, pitch: Pitch) -> Voice {
            let tune = Tune(
                title: "T", composer: nil, tempo: 90, timeSignature: "4/4",
                parts: [TunePart(measures: [Measure(notes: [NoteEvent(pitch: pitch, duration: 1, embellishment: nil)])])]
            )
            return Voice(id: id, name: id, tune: tune)
        }
        let primary = singleNoteVoice(id: "melody", pitch: .highA)
        let harm1 = singleNoteVoice(id: "harm1", pitch: .lowA)
        let harm2 = singleNoteVoice(id: "harm2", pitch: .lowG)

        let engine = PlaybackEngine()
        engine.load(voices: [primary, harm1, harm2])

        let noteOns = engine.events.filter { $0.kind == .noteOn }
        let melodyVelocity = noteOns.first { $0.note == Pitch.highA.rawValue }?.velocity
        let harm1Velocity = noteOns.first { $0.note == Pitch.lowA.rawValue }?.velocity
        let harm2Velocity = noteOns.first { $0.note == Pitch.lowG.rawValue }?.velocity

        #expect(melodyVelocity == MIDIEventBuilder.defaultVelocity)
        #expect(harm1Velocity == 70)
        #expect(harm2Velocity == 70)
    }

    @Test func voicesGetDistinctMIDIChannelsSoUnisonsDontDuckTheMelody() {
        // Regression: with a single shared reference-count keyed only by
        // pitch, a harmony voice claiming a pitch first (its note-on
        // processed before the melody's own note-on for that same pitch)
        // would suppress the melody's note-on entirely — "already
        // sounding" — leaving the shared pitch audible at the harmony's
        // lower velocity for the whole overlap. Real harmony arrangements
        // unison often, since the chanter only has 9 notes. Each voice must
        // get its own MIDI channel so this can't happen — verified here by
        // having melody and harmony share the exact same pitch.
        func singleNoteVoice(id: String) -> Voice {
            let tune = Tune(
                title: "T", composer: nil, tempo: 90, timeSignature: "4/4",
                parts: [TunePart(measures: [Measure(notes: [NoteEvent(pitch: .lowA, duration: 1, embellishment: nil)])])]
            )
            return Voice(id: id, name: id, tune: tune)
        }
        let engine = PlaybackEngine()
        engine.load(voices: [singleNoteVoice(id: "melody"), singleNoteVoice(id: "harm1")])

        let noteOns = engine.events.filter { $0.kind == .noteOn && $0.note == Pitch.lowA.rawValue }
        #expect(noteOns.count == 2) // both voices' note-ons survive, none suppressed
        #expect(Set(noteOns.map(\.channel)).count == 2) // on distinct channels
        #expect(noteOns.contains { $0.velocity == MIDIEventBuilder.defaultVelocity }) // melody unaffected
        #expect(noteOns.contains { $0.velocity == 70 }) // harmony still scaled down
    }

    @Test func mutingHarmonyVoicesLeavesMelodyVelocityUnchanged() {
        func singleNoteVoice(id: String, pitch: Pitch) -> Voice {
            let tune = Tune(
                title: "T", composer: nil, tempo: 90, timeSignature: "4/4",
                parts: [TunePart(measures: [Measure(notes: [NoteEvent(pitch: pitch, duration: 1, embellishment: nil)])])]
            )
            return Voice(id: id, name: id, tune: tune)
        }
        let primary = singleNoteVoice(id: "melody", pitch: .highA)
        let harm1 = singleNoteVoice(id: "harm1", pitch: .lowA)
        let harm2 = singleNoteVoice(id: "harm2", pitch: .lowG)

        let engine = PlaybackEngine()
        engine.load(voices: [primary, harm1, harm2])
        engine.setVoiceMuted(id: "harm1", muted: true)
        engine.setVoiceMuted(id: "harm2", muted: true)

        let melodyVelocity = engine.events.first { $0.kind == .noteOn && $0.note == Pitch.highA.rawValue }?.velocity
        #expect(melodyVelocity == MIDIEventBuilder.defaultVelocity)
    }
}
