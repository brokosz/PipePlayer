import Foundation
@preconcurrency import AVFoundation
import Combine
import AudioToolbox

package enum PlaybackState: Equatable {
    case stopped, playing, paused
}

/// The loop button's three states — like Music's repeat / repeat-one.
package enum LoopMode: Equatable {
    /// `tune` loops everything loaded — the whole set, in a set.
    /// `tuneInSet` loops just the set's tune at the playhead.
    case off, tune, tuneInSet, part
}

/// AVFoundation/AudioToolbox completion handlers hand back plain classes
/// (`AVAudioUnit`, `AVAudioUnitComponent`) and closures that predate Swift
/// concurrency and aren't marked `Sendable`. This is the standard escape
/// hatch for moving a value we know is safe to move (it's only ever touched
/// on one thread at a time, just not provably so to the compiler) across
/// the `DispatchQueue.main.async` isolation boundary.
private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// A value shared between the main thread and the scheduler's.
private final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value
    init(_ value: Value) { storage = value }
    var value: Value { lock.withLock { storage } }
    func update(_ change: (inout Value) -> Void) { lock.withLock { change(&storage) } }
}

/// One tune as loaded for playback: its voices and the tempo it plays at.
/// A set is several of these, back to back.
package struct PlaybackSegment: Equatable {
    package var voices: [Voice]
    package var tempo: Double
    package var displayTempoScaleFactor: Double
}

/// Owns the audio graph (a bagpipe-timbre `AVAudioUnitSampler`) and the
/// transport state (play/pause/stop/seek/tempo/volume/loop) that the UI binds
/// to. Both local audio and MIDI-out are driven from the same
/// `PlaybackScheduler` so they stay in sync; MIDI-out can be toggled
/// independently of whether local audio is audible.
///
/// `@unchecked Sendable`: `PlaybackScheduler`'s note callbacks fire on its own
/// background queue, while transport actions (play/pause/seek/...) come from
/// SwiftUI on the main thread. The compiler can't verify that's race-free,
/// but it is by construction: the background callbacks only ever touch
/// `sampler`/`midiOutput` (plain imperative calls, not actor-isolated state)
/// and any `@Published` UI-state write originating off the main thread is
/// explicitly marshaled back via `DispatchQueue.main.async` (see
/// `handleFinished`, `tickUIProgress`'s timer, which is itself main-run-loop
/// only). Hopping every single note event onto MainActor instead would add
/// scheduling jitter to fast ornament grace notes, which matters more here
/// than satisfying the checker syntactically.
package final class PlaybackEngine: ObservableObject, @unchecked Sendable {
    @Published package private(set) var state: PlaybackState = .stopped
    @Published package private(set) var currentTime: TimeInterval = 0
    @Published package private(set) var duration: TimeInterval = 0
    /// True for exactly one real-time playthrough while `exportAudio` is
    /// recording — the UI disables transport controls during this, since
    /// seeking/pausing/muting mid-export would corrupt the recorded file.
    @Published package private(set) var isExporting = false
    @Published package private(set) var exportProgress: Double = 0
    /// What's loaded, as a list of tunes played back to back — one for a
    /// single tune, several for a set. Each keeps its own voices and tempo;
    /// events and the part timeline are built per tune and laid end to end,
    /// so the scheduler plays a set as one gap-free run.
    @Published package private(set) var segments: [PlaybackSegment] = []
    /// When each segment starts, in seconds.
    package private(set) var segmentStarts: [TimeInterval] = []
    /// Where each segment's melody ends — the next one's start, or the end
    /// of the last tune.
    private var segmentEnds: [TimeInterval] = []
    /// Told the segment index and new tempo whenever `tempo` is changed —
    /// how a set remembers each tune's tempo.
    package var onSegmentTempoChange: ((Int, Double) -> Void)?
    /// Tempo kept for when nothing is loaded.
    private var unloadedTempo: Double = 90

    /// The segment the playhead is in (the last one once past the end).
    package var currentSegmentIndex: Int {
        segmentStarts.lastIndex { $0 <= currentTime } ?? 0
    }

    /// The tune at the playhead's title — for Now Playing and export names,
    /// since a set has no single `voices` list.
    package var currentTitle: String? {
        segments.isEmpty ? nil : segments[currentSegmentIndex].voices.first?.tune.title
    }

    /// The voices of the tune at the playhead — what the mute row shows.
    package var currentVoices: [Voice] {
        segments.isEmpty ? [] : segments[currentSegmentIndex].voices
    }

    /// The tune at the playhead's composer.
    package var currentComposer: String? {
        segments.isEmpty ? nil : segments[currentSegmentIndex].voices.first?.tune.composer
    }

    /// The tempo of the tune at the playhead. Changing it keeps the
    /// playhead at the same place in that tune's music, not the same number
    /// of seconds in — otherwise speeding up jumps forward, and a part loop
    /// can land outside its own part. Earlier tunes in a set don't move.
    package var tempo: Double {
        get { segments.isEmpty ? unloadedTempo : segments[currentSegmentIndex].tempo }
        set {
            guard !segments.isEmpty else {
                objectWillChange.send()
                unloadedTempo = newValue
                return
            }
            let index = currentSegmentIndex
            let oldValue = segments[index].tempo
            guard newValue != oldValue else { return }
            objectWillChange.send()
            let start = segmentStarts.indices.contains(index) ? segmentStarts[index] : 0
            if oldValue > 0, newValue > 0 {
                currentTime = start + (currentTime - start) * oldValue / newValue
            }
            segments[index].tempo = newValue
            rebuildEvents(preservingPosition: true)
            onSegmentTempoChange?(index, newValue)
        }
    }
    /// `tempo` ÷ this factor is what the UI shows/edits — undoes whatever
    /// meter-based scaling the source format's parser already baked into
    /// `tempo` at load time (see `Voice.displayTempoScaleFactor`), so the
    /// tempo field shows the number a player actually wrote/expects (e.g.
    /// 132 for a jig) while `tempo` itself keeps driving playback at the
    /// real speed (e.g. 198).
    private var displayTempoScaleFactor: Double {
        segments.isEmpty ? 1.0 : segments[currentSegmentIndex].displayTempoScaleFactor
    }
    /// Applied at the main mixer, so it reaches a hosted plugin and
    /// export as well as the built-in sampler.
    @Published package var volume: Float = 0.8 {
        didSet { instrumentMixer.outputVolume = volume }
    }
    package var outputVolume: Float { instrumentMixer.outputVolume }
    /// Everything together, the metronome included: always full.
    package var masterVolume: Float { engine.mainMixerNode.outputVolume }
    @Published package private(set) var loopMode: LoopMode = .off
    /// The parts being looped in `.part` mode, as positions in
    /// `partTimeline` — usually one; shift-clicking a part stretches it to
    /// a run (`extendPartLoop`). Moves with the playhead when you click or
    /// scrub outside it.
    @Published package private(set) var loopedParts: ClosedRange<Int>?
    /// The end of `loopedParts` a shift-click stretches from: the part
    /// looped before the first shift-click, like Finder's selection anchor.
    private var loopAnchor: Int?
    /// MIDI Out sends the notes to another instrument instead of the
    /// built-in one. Switching mid-tune restarts from the playhead so
    /// nothing is left hanging on the side that just went quiet.
    @Published package var isMIDIOutputEnabled = false {
        didSet {
            guard isMIDIOutputEnabled != oldValue else { return }
            restartSchedulerIfPlaying()
        }
    }
    /// Whether live playback sounds the built-in instrument (or plugin).
    package var playsThroughInstrument: Bool { !isMIDIOutputEnabled }
    @Published package var instrumentProgram = GeneralMIDI.defaultProgram {
        didSet {
            loadInstrument(program: instrumentProgram)
            // "Last picked" seeds new tabs; a restored tab isn't a pick.
            if !isRestoringInstrument {
                UserDefaults.standard.set(instrumentProgram, forKey: Self.instrumentProgramDefaultsKey)
            }
        }
    }
    /// When set, this file is used instead of the system DLS bank — lets the
    /// user pick their own .sf2/.dls soundfont (e.g. a dedicated bagpipe
    /// soundfont) instead of Apple's built-in General MIDI bank.
    @Published package private(set) var customSoundFontURL: URL?
    /// The custom file's own preset names (e.g. "Great Highland Bagpipe",
    /// "Scottish Smallpipes"), read from its `phdr` chunk — empty for a .dls
    /// file or anything that isn't a well-formed .sf2. The instrument picker
    /// shows these instead of the full 128-entry GM list whenever they're
    /// available, since a dedicated soundfont's own program layout is what
    /// actually matters to the user, not General MIDI's.
    @Published package private(set) var customSoundFontPresets: [SoundFontPreset] = []
    /// When set, this hosted third-party Audio Unit instrument (MainStage,
    /// Kontakt, etc.) receives notes instead of the built-in sampler.
    @Published package private(set) var hostedComponent: AVAudioUnitComponent?
    @Published package private(set) var isLoadingAudioUnit = false
    /// All simultaneous voices in the currently-loaded tune (just one,
    /// "Melody", for ABC/BWW/BMW; possibly several for a MusicXML harmony
    /// arrangement). Exposed so the UI can offer one mute checkbox per voice.
    @Published package private(set) var voices: [Voice] = []
    @Published package private(set) var mutedVoiceIDs: Set<String> = []
    /// A continuous drone note (MIDI 36/C1 — reserved by PipeDrones.sf2's
    /// GHB/Smallpipes presets specifically for this, outside the 67-81
    /// melody range) sounded for as long as playback runs. Meaningful only
    /// with a soundfont that maps something to that note; harmless
    /// (silent or an unrelated low note) otherwise.
    @Published package var isDroneEnabled = false {
        didSet {
            guard state == .playing else { return }
            if isDroneEnabled { startDrone() } else { stopDrone() }
        }
    }

    /// Two beats of E (counting any pickup) before the tune or set starts,
    /// with the drones going — the strike-in. Only when playing from the
    /// very start, not before each tune of a set, and not when a loop comes
    /// round again. Exports too.
    @Published package var isLeadInEnabled = false

    /// How long the lead-in lasts at the current tempo; 0 when the first
    /// tune's pickup already fills two beats.
    package var leadInDuration: TimeInterval {
        guard let first = segments.first, let tune = first.voices.first?.tune else { return 0 }
        return Self.leadInDuration(for: tune, tempo: first.tempo)
    }

    /// The metronome, for this tab. What it clicks is app-wide
    /// (`MetronomeSettings`).
    @Published package var isMetronomeOn = false {
        didSet { metronomeState.update { $0.isOn = isMetronomeOn } }
    }

    /// How long the count-in lasts at the current tempo: its bars, the last
    /// one shortened by any pickup. Heard whether or not the metronome is on.
    package var countInDuration: TimeInterval {
        guard countIn != .off, let first = segments.first, let tune = first.voices.first?.tune else { return 0 }
        let quarters = Double(countIn.rawValue) * ClickGrid.firstMeter(of: tune).barLength - ClickGrid.pickup(of: tune)
        return max(0, quarters) * 60 / max(first.tempo, 1)
    }

    /// Two of the tune's beats (a dotted quarter in 6/8, a quarter in 2/4),
    /// less the first bar when it's a pickup — shorter than a full bar. The
    /// beat is the meter's, like the metronome's, whatever note the file
    /// states its tempo in. `tempo` is in quarter notes per minute, as the
    /// events are built.
    package static func leadInDuration(for tune: Tune, tempo: Double) -> TimeInterval {
        let quarters = 2 * ClickGrid.firstMeter(of: tune).beatLength - ClickGrid.pickup(of: tune)
        return max(0, quarters) * 60 / max(tempo, 1)
    }

    /// The lead-in's E, timed to end as the tune starts at 0. It lets
    /// go a hair early so it can't cut off a first note that's E too.
    package static func leadInEvents(duration: TimeInterval) -> [ScheduledMIDIEvent] {
        guard duration > 0 else { return [] }
        let note = UInt8(Pitch.e.rawValue)
        return [
            ScheduledMIDIEvent(time: -duration, kind: .noteOn, note: note, velocity: MIDIEventBuilder.defaultVelocity, channel: 0),
            ScheduledMIDIEvent(time: -0.001, kind: .noteOff, note: note, velocity: 0, channel: 0)
        ]
    }
    private static let droneMIDINote: UInt8 = 36
    // 70% of the melody's default velocity — the drone sounds continuously
    // underneath the whole tune, so it needs to sit back in the mix rather
    // than match the chanter's own loudness. Was 50% (half), but that read
    // as too quiet against a real chanter/drone soundfont.
    /// From Settings' drone level.
    private var droneVelocity: UInt8 = UInt8(Double(MIDIEventBuilder.defaultVelocity) * 0.7)

    let engine = AVAudioEngine() // not private: tests listen to it
    /// iOS: audio runs only while something plays, so opening the app
    /// doesn't cut off other apps' sound or drain the battery. The Mac's
    /// runs all the time, ready for the first note.
    private let startsAudioOnPlay: Bool
    private let coordinator: PlaybackCoordinator
    /// Called before audio starts on Play; throws when it can't (in a call).
    package var willStartAudio: (() throws -> Void)?
    /// Told why Play did nothing.
    package var onAudioProblem: ((String) -> Void)?
    /// Set for the engine's whole life; optional only so `deinit` can free
    /// it under `samplerLock`.
    private var sampler: AVAudioUnitSampler!
    /// Held while any engine starts, stops, loads a sound bank or frees its
    /// sampler. CoreAudio shares state between every sampler in the process
    /// without locking it, so two of those at once (an export runs on its
    /// own thread while other tabs use the main one) trap or crash inside
    /// CoreAudio. Rendering and notes don't need it.
    private static let samplerLock = NSLock()
    private var hostedInstrument: AVAudioUnitMIDIInstrument?
    /// The instrument goes through its own mixer, so the volume slider turns
    /// down the tune and leaves the metronome where it is.
    private let instrumentMixer = AVAudioMixerNode()
    package let clickPlayer: ClickPlayer
    private let midiOutput = MIDIOutputManager()
    private let scheduler = PlaybackScheduler()

    package private(set) var events: [ScheduledMIDIEvent] = []
    /// Everywhere the metronome could click, across everything loaded.
    /// Kept apart from `events`, which is what's exported and sent to MIDI.
    package private(set) var clicks: [TimedClick] = []
    private var meterSpans: [MeterSpan] = []

    /// The time signature at the playhead; nil when the file states none.
    package var currentMeter: Meter? {
        meterSpans.last { $0.start <= currentTime + PlaybackScheduler.edgeTolerance }?.meter
    }

    /// What the scheduler's thread needs to know to play a click. Read as
    /// each one comes up, so a change is heard at once and the notes carry on.
    private struct MetronomeState {
        var isOn = false
        var pattern = ClickPattern()
    }
    private let metronomeState = Locked(MetronomeState())
    private var countIn = CountIn.off
    private var uiTickTimer: Timer?
    private var playbackAnchorWallClock: Date?
    /// Where playback started from — negative during a lead-in.
    package private(set) var playbackAnchorOffset: TimeInterval = 0
    /// The range the running scheduler is wrapping in, if any — the UI
    /// clock has to wrap the same way.
    package private(set) var activeLoop: Range<TimeInterval>?
    private var exportCancelRequested = false
    private lazy var dlsSoundBankPath: String? = {
        let candidatePaths = [
            "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls",
            "/System/Library/Sounds/gs_instruments.dls"
        ]
        return candidatePaths.first(where: { FileManager.default.fileExists(atPath: $0) })
    }()

    package var isMIDIOutputAvailable: Bool { midiOutput.isAvailable }

    // Persisted immediately on every change (not just at close/quit) — the
    // same pattern AppState already uses for the recent-files list, and more
    // robust than only saving at specific lifecycle moments (survives a
    // crash or force-quit too).
    private static let instrumentProgramDefaultsKey = "PipePlayer.instrumentProgram"
    /// The app-wide sound setup this engine follows (Settings).
    private let settings: SoundSettings
    private var settingsObservations: Set<AnyCancellable> = []
    /// The source this engine is actually playing through. A plugin shows
    /// up here once it has loaded and been attached.
    @Published package private(set) var appliedSource: SoundSource = .builtIn

    /// Loads a plugin; replaced in tests to control when a load finishes.
    ///
    /// Out of process, in macOS's own plugin host: a plugin that crashes
    /// takes down that host, not PipePlayer, and the load comes back as an
    /// error. In process, Arturia's Analog Lab V 5.12 segfaults inside its
    /// own init and killed the app the moment Settings → Plugin picked it.
    /// No in-process fallback on error, since that's the crash path.
    package typealias AudioUnitLoader = (AVAudioUnitComponent, @escaping (AVAudioUnit?, Error?) -> Void) -> Void
    package var audioUnitLoader: AudioUnitLoader = { component, done in
        AVAudioUnit.instantiate(with: component.audioComponentDescription, options: .loadOutOfProcess) { done($0, $1) }
    }
    /// Bumped on every source change, so a plugin that finishes loading
    /// after the user has moved on is dropped instead of attached.
    private var sourceGeneration = 0
    /// A source chosen mid-export, applied once the export finishes.
    private var pendingSource: SoundSource?
    /// For tests: how many times a source was applied / events rebuilt.
    package private(set) var sourceApplications = 0
    package private(set) var eventRebuilds = 0

    @MainActor
    package init(
        settings: SoundSettings = .shared,
        metronome: MetronomeSettings = .shared,
        sampler: AVAudioUnitSampler = AVAudioUnitSampler(),
        startsAudioOnPlay: Bool = PlaybackEngine.startsAudioOnPlayByDefault,
        coordinator: PlaybackCoordinator = .shared
    ) {
        self.settings = settings
        self.startsAudioOnPlay = startsAudioOnPlay
        self.coordinator = coordinator
        self.sampler = sampler
        engine.attach(sampler)
        engine.attach(instrumentMixer)
        engine.connect(instrumentMixer, to: engine.mainMixerNode, format: nil)
        engine.connect(sampler, to: instrumentMixer, format: nil)
        clickPlayer = ClickPlayer(engine: engine)
        do {
            // Prepared, the sampler keeps the SoundFont loaded below when
            // the engine does start.
            try Self.samplerLock.withLock {
                if startsAudioOnPlay { engine.prepare() } else { try engine.start() }
            }
        } catch {
            print("PipePlayer: audio engine failed to start (\(error)). Local audio will be silent; MIDI-out still works.")
        }
        apply(settings.source, isInitial: true)
        volume = Float(settings.volume)
        droneVelocity = Self.velocity(atLevel: settings.droneLevel)
        harmonyLevel = settings.harmonyLevel

        // These fire on subscribe, so they set the initial values too.
        metronome.$pattern.sink { [weak self] pattern in self?.metronomeState.update { $0.pattern = pattern } }
            .store(in: &settingsObservations)
        metronome.$countIn.sink { [weak self] in self?.countIn = $0 }
            .store(in: &settingsObservations)
        metronome.$voice.sink { [weak self] in self?.clickPlayer.voice = $0 }
            .store(in: &settingsObservations)
        metronome.$volume.sink { [weak self] in self?.clickPlayer.volume = Float($0) }
            .store(in: &settingsObservations)

        // Each publisher fires on subscribe too; dropFirst leaves the
        // initial values to the lines above.
        // Re-picking the same source mustn't reload every tab (and throw
        // away what was set in a plugin's window).
        settings.$source.dropFirst().removeDuplicates().sink { [weak self] in self?.apply($0, isInitial: false) }
            .store(in: &settingsObservations)
        settings.$volume.dropFirst().sink { [weak self] in self?.volume = Float($0) }
            .store(in: &settingsObservations)
        // Levels apply once a slider settles: re-triggering notes on every
        // tick of a drag stutters.
        settings.$droneLevel.dropFirst().debounce(for: .milliseconds(150), scheduler: DispatchQueue.main).sink { [weak self] level in
            guard let self else { return }
            self.droneVelocity = Self.velocity(atLevel: level)
            if self.isDroneEnabled && self.state == .playing { self.stopDrone(); self.startDrone() }
        }.store(in: &settingsObservations)
        settings.$harmonyLevel.dropFirst().debounce(for: .milliseconds(150), scheduler: DispatchQueue.main).sink { [weak self] level in
            guard let self else { return }
            self.harmonyLevel = level
            self.rebuildEvents(preservingPosition: true)
        }.store(in: &settingsObservations)
    }

    deinit {
        Self.samplerLock.withLock {
            // Drained before the lock goes, so nothing frees the sampler later.
            autoreleasepool {
                engine.stop()
                engine.detach(sampler)
                sampler = nil
            }
        }
    }

    #if os(iOS)
    package static let startsAudioOnPlayByDefault = true
    #else
    package static let startsAudioOnPlayByDefault = false
    #endif

    package var isAudioRunning: Bool { engine.isRunning }

    /// False when audio can't start now. Always true on the Mac, where it
    /// started with the tab.
    private func startAudioIfNeeded() -> Bool {
        guard startsAudioOnPlay else { return true }
        do {
            try willStartAudio?()
            if !engine.isRunning { try Self.samplerLock.withLock { try engine.start() } }
            return true
        } catch {
            onAudioProblem?("Couldn't start the sound. Another app, or a call, may be using it.")
            return false
        }
    }

    /// Lets the last notes ring out, then stops the audio unless something
    /// is playing again.
    private func stopAudioOnceQuiet() {
        guard startsAudioOnPlay else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.state != .playing, !self.isExporting, self.engine.isRunning else { return }
            self.clickPlayer.suspend()
            self.engine.pause()
            self.clickPlayer.resume()
        }
    }

    /// Carries on from the same place after the system stopped the audio
    /// engine, as it does when the output changes. One that's still running
    /// is left alone.
    package func restartAudio() {
        guard state == .playing, !engine.isRunning else { return }
        do {
            try willStartAudio?()
            try Self.samplerLock.withLock { try engine.start() }
            restartSchedulerIfPlaying()
        } catch {
            pause()
            onAudioProblem?("Couldn't start the sound. Another app, or a call, may be using it.")
        }
    }

    private var isRestoringInstrument = false

    /// Puts back a restored tab's instrument. A preset the current
    /// SoundFont doesn't have falls back to its first one rather than
    /// silence.
    package func restoreInstrument(program: Int) {
        let program = Self.restoredProgram(program, presets: customSoundFontPresets.map(\.program))
        guard (0...127).contains(program) else { return }
        isRestoringInstrument = true
        defer { isRestoringInstrument = false }
        instrumentProgram = program
    }

    package static func restoredProgram(_ program: Int, presets: [Int]) -> Int {
        presets.isEmpty || presets.contains(program) ? program : presets[0]
    }

    private static func velocity(atLevel level: Double) -> UInt8 {
        UInt8((Double(MIDIEventBuilder.defaultVelocity) * min(max(level, 0), 1)).rounded())
    }

    /// Switches this engine to `source`. At launch the tab keeps the last
    /// instrument picked; a change in Settings starts from the new
    /// source's first preset. A playing tune carries on from the playhead.
    @MainActor
    private func apply(_ source: SoundSource, isInitial: Bool) {
        // Swapping instruments under an offline render corrupts it.
        if isExporting {
            pendingSource = source
            return
        }
        sourceApplications += 1
        sourceGeneration += 1
        isLoadingAudioUnit = false
        let lastPicked = UserDefaults.standard.object(forKey: Self.instrumentProgramDefaultsKey) as? Int
        switch source {
        case .builtIn:
            useBuiltInSoundBank()
            if isInitial, let lastPicked { instrumentProgram = lastPicked }
            appliedSource = .builtIn
        case .soundFont(let path):
            useCustomSoundFont(at: URL(fileURLWithPath: path))
            if isInitial, let lastPicked, customSoundFontPresets.isEmpty || customSoundFontPresets.contains(where: { $0.program == lastPicked }) {
                instrumentProgram = lastPicked
            }
            appliedSource = source
        case .plugin(let id):
            // The built-in sound plays until the plugin is ready (and if it
            // never is), rather than the sampler's bare sine wave.
            useBuiltInSoundBank()
            appliedSource = .builtIn
            guard let component = AudioUnitCatalog.availableInstruments().first(where: { PluginID($0).isSameComponent(as: id) }) else {
                settings.reportProblem("The plugin “\(id.name)” isn't installed, so PipePlayer is using its built-in sound.")
                restartSchedulerIfPlaying()
                return
            }
            useAudioUnit(component) { [weak self] in self?.appliedSource = source }
        }
        restartSchedulerIfPlaying()
    }

    /// Switches to a user-supplied SoundFont (.sf2) or DLS file, replacing
    /// Apple's built-in General MIDI bank as the source for `instrumentProgram`.
    /// Resets to program 0 since a custom file's own program layout (often a
    /// single dedicated instrument) rarely lines up with GM program 109
    /// ("Bagpipe") — the instrument picker stays enabled afterward so the
    /// user can still try other program numbers within that file.
    private func useCustomSoundFont(at url: URL) {
        detachHostedInstrument()
        customSoundFontURL = url
        customSoundFontPresets = SoundFontPresetReader.presets(at: url)
        instrumentProgram = customSoundFontPresets.first?.program ?? 0 // triggers loadInstrument + persists instrumentProgram via didSet
    }

    /// Reverts to Apple's built-in General MIDI DLS bank.
    private func useBuiltInSoundBank() {
        detachHostedInstrument()
        customSoundFontURL = nil
        customSoundFontPresets = []
        loadInstrument(program: instrumentProgram)
    }

    /// Instantiates `component` (asynchronously — third-party AUs can take a
    /// noticeable moment to load) and, once ready, swaps it into the audio
    /// graph as the note-receiving instrument in place of the built-in
    /// sampler. Any previously hosted AU is detached first.
    private func useAudioUnit(_ component: AVAudioUnitComponent, attached: @escaping () -> Void) {
        isLoadingAudioUnit = true
        let generation = sourceGeneration
        let boxedComponent = UncheckedSendableBox(component)
        let boxedAttached = UncheckedSendableBox(attached)
        audioUnitLoader(component) { avAudioUnit, error in
            let boxedResult = UncheckedSendableBox((avAudioUnit, error))
            // [weak self] captured here, at the closure that actually uses
            // self, rather than on the outer completion handler and
            // re-captured from there — a newer Swift 6 toolchain (Xcode
            // 16.2) flags the two-hop version as "sending self risks
            // causing data races" even though it's provably fine by
            // construction (see the class-level @unchecked Sendable note).
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.sourceGeneration else { return }
                self.isLoadingAudioUnit = false
                let (avAudioUnit, error) = boxedResult.value
                let component = boxedComponent.value
                guard let avAudioUnit, error == nil else {
                    print("PipePlayer: couldn't load \(component.name) (\(error?.localizedDescription ?? "unknown error")).")
                    MainActor.assumeIsolated { self.settings.reportProblem("Couldn't load the plugin “\(component.name)”, so PipePlayer is using its built-in sound.") }
                    return
                }
                self.attachHostedInstrument(avAudioUnit, component: component)
                self.restartSchedulerIfPlaying()
                boxedAttached.value()
            }
        }
    }

    /// The hosted plugin itself, for showing its own window.
    package var hostedAudioUnit: AUAudioUnit? { hostedInstrument?.auAudioUnit }

    private func attachHostedInstrument(_ avAudioUnit: AVAudioUnit, component: AVAudioUnitComponent) {
        // No note may land on the outgoing instrument mid-swap; callers
        // restart from the playhead afterwards.
        scheduler.stop()
        silenceAllNotes()
        clickPlayer.suspend()
        defer { clickPlayer.resume() }
        Self.samplerLock.lock()
        defer { Self.samplerLock.unlock() }
        engine.pause()
        if let old = hostedInstrument {
            engine.disconnectNodeOutput(old)
            engine.detach(old)
        }
        engine.attach(avAudioUnit)
        engine.connect(avAudioUnit, to: instrumentMixer, format: nil)
        hostedInstrument = avAudioUnit as? AVAudioUnitMIDIInstrument
        hostedComponent = component
        do {
            try engine.start()
        } catch {
            print("PipePlayer: audio engine failed to restart after loading \(component.name) (\(error)).")
        }
    }

    private func detachHostedInstrument() {
        guard let old = hostedInstrument else { return }
        scheduler.stop()
        silenceAllNotes()
        clickPlayer.suspend()
        defer { clickPlayer.resume() }
        Self.samplerLock.lock()
        defer { Self.samplerLock.unlock() }
        engine.pause()
        engine.disconnectNodeOutput(old)
        engine.detach(old)
        hostedInstrument = nil
        hostedComponent = nil
        do {
            try engine.start()
        } catch {
            print("PipePlayer: audio engine failed to restart after unloading the plugin (\(error)).")
        }
    }

    /// Loads a General MIDI instrument patch from either the user's chosen
    /// SoundFont/DLS file or, by default, Apple's built-in DLS sound bank
    /// (ships with macOS, so no bundled soundfont asset is needed). Falls
    /// back silently (with a log) if no bank can be found, since exact
    /// system paths can shift across releases.
    private func loadInstrument(program: Int) {
        silenceAllNotes()
        guard let path = customSoundFontURL?.path ?? dlsSoundBankPath else {
            print("PipePlayer: couldn't find the system DLS sound bank; local audio playback will be silent.")
            return
        }
        do {
            try Self.samplerLock.withLock {
                try sampler.loadSoundBankInstrument(
                    at: URL(fileURLWithPath: path),
                    program: UInt8(program),
                    bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                    bankLSB: UInt8(kAUSampler_DefaultBankLSB)
                )
            }
        } catch {
            print("PipePlayer: couldn't load \(GeneralMIDI.name(forProgram: program)) from \(path) (\(error)); local audio playback will be silent.")
            return
        }
        resendDroneOnceSamplerSettles()
    }

    private var instrumentLoads = 0

    /// The sampler drops note-ons sent within about one render cycle
    /// (~10ms) of a reload — any key, any channel, every SoundFont. A
    /// melody recovers on its next note; the drone is one held note, and
    /// switching SoundFont mid-tune restarts it straight after the load,
    /// so it went silent while the note count (all the self-heal tick
    /// checks) said it was on. Re-sent once the load has taken.
    private func resendDroneOnceSamplerSettles() {
        instrumentLoads += 1
        let load = instrumentLoads
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, load == self.instrumentLoads, !self.isExporting,
                  self.state == .playing, self.isDroneEnabled,
                  self.hostedInstrument == nil, !self.isMIDIOutputEnabled else { return }
            self.noteCountLock.lock()
            defer { self.noteCountLock.unlock() }
            let key = NoteKey(channel: Self.droneMIDIChannel, note: Self.droneMIDINote)
            guard (self.activeNoteCounts[key] ?? 0) > 0 else { return } // the tick restarts it
            self.sampler.stopNote(Self.droneMIDINote, onChannel: Self.droneMIDIChannel)
            self.sampler.startNote(Self.droneMIDINote, withVelocity: self.droneVelocity, onChannel: Self.droneMIDIChannel)
        }
    }

    package func load(voices newVoices: [Voice]) {
        guard let first = newVoices.first else {
            load(segments: [])
            return
        }
        load(segments: [PlaybackSegment(
            voices: newVoices,
            tempo: first.tune.tempo,
            displayTempoScaleFactor: first.displayTempoScaleFactor
        )])
    }

    /// - Parameter keepingMutes: keep mutes on voices that are still there
    ///   (a set reloaded after an edit) instead of clearing them.
    package func load(segments newSegments: [PlaybackSegment], keepingMutes: Bool = false) {
        let previousMutes = mutedVoiceIDs
        stop()
        segments = newSegments
        voices = newSegments.count == 1 ? newSegments[0].voices : []
        // Only where there's still a mute row to undo them: a tune left with
        // one voice (its last harmony removed) must not stay silent.
        let ids = Set(newSegments.filter { $0.voices.count > 1 }.flatMap { $0.voices.map(\.id) })
        mutedVoiceIDs = keepingMutes ? previousMutes.intersection(ids) : []
        if loopMode == .tuneInSet && newSegments.count < 2 { loopMode = .tune }
        setLoopedPart(loopMode == .part ? 0 : nil)
        rebuildEvents(preservingPosition: false)
    }

    /// The tempo number the UI shows and edits — e.g. 132 for a jig whose
    /// actual playback `tempo` is the quarter-note-equivalent 198. For a
    /// format/meter with no scaling (MusicXML, or BWW/BMW simple time) the
    /// two are identical.
    package var displayTempo: Double {
        get { tempo / displayTempoScaleFactor }
        set { tempo = newValue * displayTempoScaleFactor }
    }

    /// Mutes/unmutes one voice (e.g. a harmony part) and rebuilds the merged
    /// playback timeline. Muting is audio-only — it never changes `duration`,
    /// which always reflects the longest voice regardless of mute state, so
    /// the scrubber doesn't jump around as the user toggles checkboxes.
    package func setVoiceMuted(id: String, muted: Bool) {
        if muted { mutedVoiceIDs.insert(id) } else { mutedVoiceIDs.remove(id) }
        rebuildEvents(preservingPosition: true)
    }

    // The first voice is the primary/melody line (see Voice's doc comment);
    // any others are harmony parts that should sit back in the mix rather
    // than match it note-for-note.
    package static let harmonyVoiceVelocityScale = 0.7
    /// From Settings' harmony level (defaults to `harmonyVoiceVelocityScale`).
    private var harmonyLevel = PlaybackEngine.harmonyVoiceVelocityScale
    // Channels 0...14 are available for voices (one each, primary first);
    // 15 is reserved for the drone. Keeping every voice on its own channel
    // means two voices landing on the same pitch at the same time are
    // independent MIDI events that mix additively — without this, a
    // harmony voice claiming a shared pitch first would suppress the
    // melody's own note-on for it (same (pitch) key, "already sounding"),
    // making the melody inherit the harmony's lower velocity for the
    // overlap — audible as the melody "ducking" whenever it unisons with a
    // harmony voice, which happens often on a shared 9-note chanter scale.
    private static let maxVoiceChannel: UInt8 = 14
    private static let droneMIDIChannel: UInt8 = 15

    /// Scales every note-on event's velocity by `scale` (note-offs are
    /// untouched — their velocity field is always 0 already and carries no
    /// loudness meaning). `scale == 1.0` returns `events` unchanged.
    package static func scaledEvents(_ events: [ScheduledMIDIEvent], velocityScale scale: Double) -> [ScheduledMIDIEvent] {
        guard scale != 1.0 else { return events }
        return events.map { event in
            guard event.kind == .noteOn else { return event }
            var scaled = event
            scaled.velocity = UInt8((Double(event.velocity) * scale).rounded())
            return scaled
        }
    }

    private func rebuildEvents(preservingPosition: Bool) {
        eventRebuilds += 1
        // Deliberately NOT compensating for how many voices are active here
        // (an earlier version scaled every voice's velocity, melody
        // included, by 1/sqrt(activeVoiceCount)) — that kept the combined
        // level from growing with harmony voices, but it also meant the
        // melody was never actually at full, unscaled volume in a
        // multi-voice tune (down ~42% with 3 voices, close enough to "half"
        // to explain a "why is everything quieter now" complaint even with
        // every volume control maxed). Melody always plays at its own full
        // velocity; harmonies stay tempered by harmonyVoiceVelocityScale
        // alone. Real ensembles genuinely do get louder with more parts
        // playing together — that's expected, not a bug to compensate away.
        var allEvents: [ScheduledMIDIEvent] = []
        var starts: [TimeInterval] = []
        var ends: [TimeInterval] = []
        var timeline: [PlayOrder.PartTiming] = []
        var allClicks: [TimedClick] = []
        var spans: [MeterSpan] = []
        var cursor: TimeInterval = 0
        var end: TimeInterval = 0
        for (segmentIndex, segment) in segments.enumerated() {
            starts.append(cursor)
            // Timed from exactly what MIDIEventBuilder plays (pointing and
            // grace notes applied), so seams and the bar line up with audio.
            let melodyTimeline = segment.voices.first.map {
                PlayOrder.timeline(of: PlayOrder.performed($0.tune).played, tempo: segment.tempo)
            } ?? []
            timeline += melodyTimeline.map { $0.offset(by: cursor, tuneIndex: segmentIndex) }
            if let melody = segment.voices.first?.tune {
                allClicks += ClickGrid.clicks(for: melody, tempo: segment.tempo).map {
                    TimedClick(time: $0.time + cursor, click: $0.click)
                }
                for span in ClickGrid.meterSpans(for: melody, tempo: segment.tempo) where spans.isEmpty || spans.last?.meter != span.meter {
                    spans.append(MeterSpan(start: span.start + cursor, meter: span.meter))
                }
            }
            var longestVoice: TimeInterval = 0
            for (index, voice) in segment.voices.enumerated() {
                let rawEvents = MIDIEventBuilder.buildEvents(for: voice.tune, tempoOverride: segment.tempo)
                longestVoice = max(longestVoice, MIDIEventBuilder.totalDuration(of: rawEvents))
                guard !mutedVoiceIDs.contains(voice.id) else { continue }
                let relativeScale = index == 0 ? 1.0 : harmonyLevel
                let channel = UInt8(min(index, Int(Self.maxVoiceChannel)))
                var scaledEvents = Self.scaledEvents(rawEvents, velocityScale: relativeScale)
                for i in scaledEvents.indices {
                    scaledEvents[i].channel = channel
                    scaledEvents[i].time += cursor
                }
                allEvents += scaledEvents
            }
            end = max(end, cursor + longestVoice)
            // The next tune comes in where this one's melody ends — on the
            // next beat, no gap.
            cursor += melodyTimeline.last?.end ?? longestVoice
            ends.append(cursor)
        }
        segmentStarts = starts
        segmentEnds = ends
        partTimeline = timeline
        clicks = allClicks
        meterSpans = spans
        duration = max(end, cursor)
        events = allEvents.sorted { $0.time < $1.time }
        if !preservingPosition {
            currentTime = 0
        } else if state == .playing {
            // Tempo/mute changed mid-playback — silence first. The new
            // scheduler walks a fresh timeline from currentTime with no
            // memory of what was already sounding under the old one, so
            // without this a note open under the old tempo/mute state could
            // be orphaned (its matching note-off was on the now-invalidated
            // old schedule and will never fire).
            silenceAllNotes()
            startScheduler(from: currentTime, isCountedIn: isCountingIn)
        }
    }

    // MARK: - Looping

    /// Off → loop the tune (the whole set, in a set) → in a set, loop just
    /// the tune at the playhead → loop the part at the playhead → off.
    package func cycleLoopMode() {
        switch loopMode {
        case .off: loopMode = .tune
        case .tune: loopMode = segments.count > 1 ? .tuneInSet : .part
        case .tuneInSet: loopMode = .part
        case .part: loopMode = .off
        }
        setLoopedPart(loopMode == .part ? partIndex(at: currentTime) : nil)
        restartSchedulerIfPlaying()
    }

    /// Shift-click on a part: loops every part from the anchor (the part
    /// already looping, else the one at the playhead) to `position`, either
    /// way round. Turns part looping on if it wasn't.
    package func extendPartLoop(to position: Int) {
        guard partTimeline.indices.contains(position) else { return }
        let anchor = loopMode == .part ? (loopAnchor ?? position) : (partIndex(at: currentTime) ?? position)
        loopMode = .part
        loopAnchor = anchor
        loopedParts = min(anchor, position)...max(anchor, position)
        restartSchedulerIfPlaying()
    }

    private func setLoopedPart(_ position: Int?) {
        loopAnchor = position
        loopedParts = position.map { $0...$0 }
    }

    /// The looped part's span at the current tempo — from the same play
    /// order the audio is built from, so the seam lands where it's heard.
    package var loopRange: Range<TimeInterval>? {
        if loopMode == .tuneInSet {
            // Follows the playhead, so clicking another tune loops that one.
            let index = currentSegmentIndex
            guard segmentStarts.indices.contains(index), segmentEnds.indices.contains(index),
                  segmentEnds[index] > segmentStarts[index] else { return nil }
            return segmentStarts[index]..<segmentEnds[index]
        }
        guard loopMode == .part, let parts = loopedParts,
              partTimeline.indices.contains(parts.lowerBound),
              partTimeline.indices.contains(parts.upperBound) else { return nil }
        let start = partTimeline[parts.lowerBound].start
        let end = partTimeline[parts.upperBound].end
        guard end > start else { return nil }
        return start..<end
    }

    /// Every part of everything loaded, in play order and timed as heard —
    /// what the progress bar draws and part looping uses. `loopedParts`
    /// indexes into this.
    package private(set) var partTimeline: [PlayOrder.PartTiming] = []

    private func partIndex(at time: TimeInterval) -> Int? {
        guard !partTimeline.isEmpty else { return nil }
        return partTimeline.firstIndex { time >= $0.start && time < $0.end } ?? partTimeline.count - 1
    }

    private func restartSchedulerIfPlaying() {
        guard state == .playing else { return }
        scheduler.stop()
        silenceAllNotes()
        startScheduler(from: currentTime, isCountedIn: isCountingIn)
        if isDroneEnabled { startDrone() }
    }

    // MARK: - Transport

    package func play() {
        // Not `events`: with every voice muted there's still the metronome.
        guard duration > 0, startAudioIfNeeded() else { return }
        if let range = loopRange, !range.contains(currentTime) {
            currentTime = range.lowerBound
        }
        // Stops whichever other window/tab is currently playing — only one
        // tune should ever be audibly playing across the whole app.
        coordinator.willStartPlaying(self)
        state = .playing
        // From the very top only; a part loop has no lead-in or count-in.
        startScheduler(from: currentTime, isCountedIn: currentTime == 0 && loopRange == nil)
        startUITicking()
        if isDroneEnabled { startDrone() }
    }

    package func pause() {
        coordinator.stoppedPlaying(self)
        scheduler.stop()
        stopUITicking()
        state = .paused
        if isDroneEnabled { stopDrone() }
        silenceAllNotes()
        stopAudioOnceQuiet()
    }

    package func stop() {
        coordinator.stoppedPlaying(self)
        scheduler.stop()
        stopUITicking()
        state = .stopped
        currentTime = 0
        if isDroneEnabled { stopDrone() }
        silenceAllNotes()
        stopAudioOnceQuiet()
    }

    package func seek(to time: TimeInterval) {
        let wasPlaying = state == .playing
        scheduler.stop()
        silenceAllNotes()
        currentTime = max(0, min(time, duration))
        // Inside a run of looped parts, stay on it; outside, loop the part
        // landed on instead.
        if loopMode == .part, let part = partIndex(at: currentTime), loopedParts?.contains(part) != true {
            setLoopedPart(part)
        }
        if wasPlaying {
            startScheduler(from: currentTime)
            if isDroneEnabled { startDrone() }
        }
    }

    package func togglePlayPause() {
        if state == .playing { pause() } else { play() }
    }

    /// The same as clicking the next part; nothing after the last.
    package func seekToNextPart() {
        guard let part = partIndex(at: currentTime), partTimeline.indices.contains(part + 1) else { return }
        seek(to: partTimeline[part + 1].start)
    }

    /// Back to the start of this part, or, when it's only just begun, to the
    /// one before: a second press while playing has to get further back.
    package func seekToPreviousPart() {
        guard let part = partIndex(at: currentTime) else { return }
        let hasJustBegun = currentTime - partTimeline[part].start < 2
        seek(to: partTimeline[hasJustBegun ? max(0, part - 1) : part].start)
    }

    /// The next tune of a set; nothing after the last.
    package func seekToNextTune() {
        guard segmentStarts.indices.contains(currentSegmentIndex + 1) else { return }
        seek(to: segmentStarts[currentSegmentIndex + 1])
    }

    /// Back to the start of this tune, or, when it's only just begun, to the
    /// one before.
    package func seekToPreviousTune() {
        let index = currentSegmentIndex
        guard segmentStarts.indices.contains(index) else { return }
        let hasJustBegun = currentTime - segmentStarts[index] < 2
        seek(to: segmentStarts[hasJustBegun ? max(0, index - 1) : index])
    }

    /// What the scheduler wraps in: the looped part or tune, or everything.
    /// `loopRange` is only the first of those, since looping everything isn't
    /// a range you can be outside of, and still starts with a lead-in.
    private var schedulerLoop: Range<TimeInterval>? {
        loopRange ?? (loopMode == .tune && duration > 0 ? 0..<duration : nil)
    }

    /// True while a lead-in or count-in is playing. A change made then, to
    /// the tempo say, starts it again: carrying on from `currentTime` would
    /// cut it off and drop the player straight into the tune.
    private var isCountingIn: Bool {
        guard state == .playing, let anchor = playbackAnchorWallClock else { return false }
        return playbackAnchorOffset + Date().timeIntervalSince(anchor) < 0
    }

    /// `isCountedIn` plays the lead-in's E and the count-in first, whichever
    /// are on, both ending at time 0 (the scheduler is happy to start at a
    /// negative time).
    private func startScheduler(from requestedTime: TimeInterval, isCountedIn: Bool = false) {
        let leadIn = isCountedIn && isLeadInEnabled ? leadInDuration : 0
        let countIn = isCountedIn ? countInDuration : 0
        let loop = schedulerLoop
        var time = requestedTime
        if let loop, !loop.contains(time) {
            time = loop.lowerBound
            currentTime = time
        }
        var before: [ScheduledMIDIEvent] = []
        let wait = max(leadIn, countIn)
        if wait > 0, let first = segments.first, let tune = first.voices.first?.tune {
            before = Self.leadInEvents(duration: leadIn)
                + ClickGrid.leadInClicks(for: tune, tempo: first.tempo, duration: wait, isCountIn: countIn > 0)
                    .map(ScheduledMIDIEvent.init(click:))
            before.sort { $0.time < $1.time }
            time = -wait
        }
        let scheduled = (events + clicks.map(ScheduledMIDIEvent.init(click:))).sorted { $0.time < $1.time }
        activeLoop = loop
        playbackAnchorWallClock = Date()
        playbackAnchorOffset = time
        scheduler.start(
            events: scheduled,
            leadIn: before,
            from: time,
            loop: loop,
            onNoteOn: { [weak self] note, velocity, channel in self?.handleNoteOn(note, velocity, channel: channel) },
            onNoteOff: { [weak self] note, channel in self?.handleNoteOff(note, channel: channel) },
            onClick: { [weak self] click in self?.handleClick(click) },
            onFinished: { [weak self] in self?.handleFinished() }
        )
    }

    // MARK: - Note dispatch (runs on the scheduler's background queue)

    private var activeInstrument: AVAudioUnitMIDIInstrument {
        hostedInstrument ?? sampler
    }

    /// Reference-counts how many currently-sounding events hold each
    /// (channel, pitch) pair. Each voice has its own channel (see
    /// `rebuildEvents`), so this only ever needs to protect against
    /// same-voice edge cases (e.g. a defensively-retriggered tie) — cross-
    /// voice unisons are already independent MIDI events by construction,
    /// not something this dictionary needs to reconcile.
    ///
    /// The lock's scope covers the actual activeInstrument/midiOutput calls
    /// too, not just the dictionary bookkeeping — note-on/off normally run
    /// serially on PlaybackScheduler's dedicated thread, but drone toggling,
    /// stop/pause/seek, and silenceAllNotes() all call in from the main
    /// thread as well. AVAudioUnitSampler's start/stopNote aren't documented
    /// as safe to call concurrently from two threads at once; serializing
    /// every call through one lock (cheap — these are simple parameter-
    /// setting calls, not raw buffer work) removes that as a source of the
    /// glitches/dropped notes reported when toggling settings mid-playback.
    private struct NoteKey: Hashable {
        let channel: UInt8
        let note: UInt8
    }
    private let noteCountLock = NSLock()
    private var activeNoteCounts: [NoteKey: Int] = [:]

    private func handleNoteOn(_ note: UInt8, _ velocity: UInt8, channel: UInt8) {
        let key = NoteKey(channel: channel, note: note)
        noteCountLock.lock()
        defer { noteCountLock.unlock() }
        let previousCount = activeNoteCounts[key, default: 0]
        activeNoteCounts[key] = previousCount + 1
        guard previousCount == 0 else { return }
        if isMIDIOutputEnabled {
            midiOutput.sendNoteOn(note: note, velocity: velocity, channel: channel)
        } else {
            activeInstrument.startNote(note, withVelocity: velocity, onChannel: channel)
        }
    }

    private func handleNoteOff(_ note: UInt8, channel: UInt8) {
        let key = NoteKey(channel: channel, note: note)
        noteCountLock.lock()
        defer { noteCountLock.unlock() }
        let previousCount = activeNoteCounts[key, default: 0]
        let newCount = max(0, previousCount - 1)
        activeNoteCounts[key] = newCount
        guard previousCount > 0, newCount == 0 else { return }
        activeInstrument.stopNote(note, onChannel: channel)
        if isMIDIOutputEnabled { midiOutput.sendNoteOff(note: note, channel: channel) }
    }

    private func handleClick(_ click: Click) {
        let state = metronomeState.value
        guard state.isOn || click.isCountIn, let sound = state.pattern.sound(for: click) else { return }
        clickPlayer.play(sound)
    }

    private func silenceAllNotes() {
        noteCountLock.lock()
        defer { noteCountLock.unlock() }
        activeNoteCounts.removeAll()
        // The sampler too while a plugin is hosted: a note it caught during
        // a swap would otherwise ring forever.
        let instruments: [AVAudioUnitMIDIInstrument] = [sampler] + (hostedInstrument.map { [$0] } ?? [])
        for channel: UInt8 in 0...15 {
            for instrument in instruments {
                for n: UInt8 in 0...127 { instrument.stopNote(n, onChannel: channel) }
            }
            midiOutput.sendAllNotesOff(channel: channel)
        }
    }

    private func handleFinished() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Only without a loop: those wrap inside the scheduler.
            self.stopUITicking()
            self.state = .stopped
            self.currentTime = 0
            if self.isDroneEnabled { self.stopDrone() }
            self.stopAudioOnceQuiet()
        }
    }

    private func startDrone() {
        handleNoteOn(Self.droneMIDINote, self.droneVelocity, channel: Self.droneMIDIChannel)
    }

    private func stopDrone() {
        handleNoteOff(Self.droneMIDINote, channel: Self.droneMIDIChannel)
    }

    // MARK: - UI progress ticking (smooth scrubber independent of sparse note events)

    private func startUITicking() {
        stopUITicking()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tickUIProgress()
        }
        RunLoop.main.add(timer, forMode: .common)
        uiTickTimer = timer
    }

    private func stopUITicking() {
        uiTickTimer?.invalidate()
        uiTickTimer = nil
    }

    private func tickUIProgress() {
        guard state == .playing, let anchor = playbackAnchorWallClock else { return }
        let sinceStart = Date().timeIntervalSince(anchor)
        if let loop = activeLoop {
            currentTime = max(0, PlaybackScheduler.loopedTime(elapsed: sinceStart, from: playbackAnchorOffset, loop: loop))
        } else {
            // Held at 0 through a lead-in or count-in, here and above.
            currentTime = max(0, min(playbackAnchorOffset + sinceStart, duration))
        }
        // Self-healing check, piggybacked on this existing 30Hz timer rather
        // than adding a second one: several paths silence every active note
        // (seek, rebuildEvents on a mid-playback tempo/mute change) and only
        // some of them explicitly restart the drone afterward. Rather than
        // audit every current and future silencing call site, just verify
        // on every tick that an enabled drone is actually sounding, and
        // restart it if not.
        if isDroneEnabled, !isDroneCurrentlyPlaying {
            startDrone()
        }
    }

    private var isDroneCurrentlyPlaying: Bool {
        noteCountLock.lock()
        defer { noteCountLock.unlock() }
        let key = NoteKey(channel: Self.droneMIDIChannel, note: Self.droneMIDINote)
        return (activeNoteCounts[key] ?? 0) > 0
    }

    // MARK: - Export

    /// Renders the current tune to an audio file using exactly the sound
    /// settings already in effect for on-screen playback — same instrument/
    /// SoundFont/AU, volume, drone, muted voices, and tempo, all read live
    /// off the existing audio graph rather than duplicated/re-derived.
    ///
    /// This is an *offline* render, not a real-time capture: `AVAudioEngine`
    /// is switched into manual-rendering mode, so the same sampler/AU
    /// synthesizes the same performance (every note still gets its correct
    /// real duration/timing) but as fast as the CPU can compute it rather
    /// than throttled to real wall-clock time — a multi-minute tune reduces
    /// to a couple seconds of actual work — and, since manual rendering
    /// pulls into an in-memory buffer this method controls directly rather
    /// than driving real hardware output, nothing is audible while it runs.
    /// (An earlier version played the tune through speakers in real time
    /// with a recording tap on `mainMixerNode` — correct, but exported at
    /// 1x real time and was audible the whole way through.)
    ///
    /// Always exports exactly one pass regardless of the Loop toggle — that
    /// only matters for the tap/scheduler-driven live-playback path, not
    /// this one, since it walks a single fixed `events` timeline once.
    package func exportAudio(
        to url: URL,
        format: AudioExportFormat,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard !isExporting else {
            completion(.failure(AudioExportError.alreadyExporting))
            return
        }
        guard !events.isEmpty else {
            completion(.failure(AudioExportError.noTuneLoaded))
            return
        }

        // Export and live playback can't run at once — manual rendering
        // mode takes over the whole engine's clock. stop() first so there's
        // no in-flight live playback (scheduler thread, drone note) still
        // trying to drive the same graph underneath the offline render.
        stop()

        let wasEngineRunning = engine.isRunning
        let renderFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        // Only the plugin: the render mustn't hold the sampler, or its thread
        // could be the one to free it, outside `samplerLock`.
        let hosted = hostedInstrument
        let totalDuration = duration + (isLeadInEnabled ? leadInDuration : 0)
        let sampleRate = renderFormat.sampleRate
        let totalFrames = AVAudioFramePosition((totalDuration * sampleRate).rounded(.up))

        let timeline = exportTimeline()

        let fileSettings: [String: any Sendable]
        switch format {
        case .wav:
            fileSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: renderFormat.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ]
        case .aac, .mp4:
            fileSettings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: renderFormat.channelCount,
                AVEncoderBitRateKey: 192_000
            ]
        }

        exportCancelRequested = false
        isExporting = true
        exportProgress = 0

        // Boxed for the same reason as elsewhere in this class (see
        // `UncheckedSendableBox`'s doc comment): both are provably fine to
        // hand across this queue hop — `finalTimeline` is never touched
        // again after this point, and `completion` is only ever invoked
        // once, from the `DispatchQueue.main.async` below — just not
        // something the compiler can verify.
        let finalTimeline = timeline
        let boxedCompletion = UncheckedSendableBox(completion)

        // The render loop is a tight, synchronous pull — off the main
        // thread so a long tune's worth of computation (even at many times
        // real speed) doesn't freeze the UI. The engine/instrument are only
        // ever touched here or from other transport methods, and those are
        // all disabled in the UI (`.disabled(engine.isExporting)`) for the
        // duration, so this doesn't race live playback in practice, even
        // though the compiler can't verify that (see the class-level
        // `@unchecked Sendable` note).
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            // An `AVAudioFile` finishes writing when it's freed, so it's made
            // and let go in here: "done" has to mean the file is whole.
            let result = autoreleasepool { () -> Result<Void, Error> in
                let outputFile: AVAudioFile
                do {
                    outputFile = try AVAudioFile(forWriting: url, settings: fileSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
                } catch {
                    return .failure(AudioExportError.couldNotCreateFile(error))
                }
                return self.renderOffline(
                    timeline: finalTimeline,
                    totalFrames: totalFrames,
                    renderFormat: renderFormat,
                    instrument: hosted ?? self.sampler,
                    outputFile: outputFile,
                    wasEngineRunning: wasEngineRunning
                )
            }
            DispatchQueue.main.async {
                self.isExporting = false
                self.exportProgress = 0
                if let pending = self.pendingSource {
                    self.pendingSource = nil
                    MainActor.assumeIsolated { self.apply(pending, isInitial: false) }
                }
                boxedCompletion.value(result)
            }
        }
    }

    /// What an export plays: the tune, with the lead-in and drone if they're
    /// on. Never the metronome or its count-in.
    package func exportTimeline() -> [ScheduledMIDIEvent] {
        // The lead-in, when on, goes in front, shifting the tune along.
        let leadIn = isLeadInEnabled ? leadInDuration : 0
        let totalDuration = duration + leadIn
        // The drone is never part of `events` — it's a continuously-held
        // note toggled live by play()/isDroneEnabled, not a scheduled event
        // — so it needs to be synthesized into this offline pass separately,
        // spanning the whole render, to match what live playback would
        // actually sound like with the drone on.
        var timeline = (Self.leadInEvents(duration: leadIn) + events).map { event in
            var shifted = event
            shifted.time += leadIn
            return shifted
        }
        if isDroneEnabled {
            timeline.append(ScheduledMIDIEvent(time: 0, kind: .noteOn, note: Self.droneMIDINote, velocity: self.droneVelocity, channel: Self.droneMIDIChannel))
            timeline.append(ScheduledMIDIEvent(time: totalDuration, kind: .noteOff, note: Self.droneMIDINote, velocity: 0, channel: Self.droneMIDIChannel))
        }
        return timeline.sorted { $0.time < $1.time }
    }

    /// Requests cancellation of an export in progress — checked once per
    /// render chunk (many times a second, given offline rendering's speed),
    /// so this takes effect almost immediately. The partial file is left on
    /// disk rather than deleted; a partial-but-valid WAV/AAC of however much
    /// got through might still be useful, and silently deleting a file the
    /// user can see in Finder would be more surprising than helpful.
    package func cancelExport() {
        guard isExporting else { return }
        exportCancelRequested = true
    }

    /// Runs entirely off the main thread/actor — everything it touches
    /// (`engine`, `instrument`, `outputFile`) is either a value captured
    /// before dispatching here or an object not otherwise in use for the
    /// duration (see `exportAudio`'s note on why that's safe by
    /// construction here despite not being statically checked).
    private func renderOffline(
        timeline: [ScheduledMIDIEvent],
        totalFrames: AVAudioFramePosition,
        renderFormat: AVAudioFormat,
        instrument: AVAudioUnitMIDIInstrument,
        outputFile: AVAudioFile,
        wasEngineRunning: Bool
    ) -> Result<Void, Error> {
        clickPlayer.suspend()
        // Set first, so it runs last: once the engine is back.
        defer { clickPlayer.resume() }
        let maxFrames: AVAudioFrameCount = 4096
        Self.samplerLock.lock()
        engine.stop()
        do {
            try engine.enableManualRenderingMode(.offline, format: renderFormat, maximumFrameCount: maxFrames)
            try engine.start()
        } catch {
            engine.disableManualRenderingMode()
            if wasEngineRunning { try? engine.start() }
            Self.samplerLock.unlock()
            return .failure(AudioExportError.renderSetupFailed(error))
        }
        Self.samplerLock.unlock()

        // The stop()/enableManualRenderingMode()/start() cycle above
        // reconfigures the underlying Audio Unit for the new (offline)
        // render context, and `AVAudioUnitSampler` doesn't carry its
        // previously loaded SoundFont/program through that — confirmed
        // directly: without this, export fell back to some default generic
        // patch instead of the actual bagpipe timbre heard during live
        // playback. Not needed for a hosted third-party AU (`hostedInstrument`)
        // — there's no equivalent "reload the current patch" call available
        // for an arbitrary plugin, and this hasn't been reported as an issue
        // for that path.
        if instrument === sampler {
            loadInstrument(program: instrumentProgram)
        }

        defer {
            for channel: UInt8 in 0...15 {
                for note: UInt8 in 0...127 { instrument.stopNote(note, onChannel: channel) }
            }
            Self.samplerLock.lock()
            defer { Self.samplerLock.unlock() }
            engine.stop()
            engine.disableManualRenderingMode()
            if wasEngineRunning {
                do { try engine.start() } catch {
                    print("PipePlayer: audio engine failed to restart after export (\(error)).")
                }
            }
        }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: renderFormat, frameCapacity: maxFrames) else {
            return .failure(AudioExportError.renderFailed("couldn't allocate a render buffer"))
        }

        var eventIndex = 0
        var renderedFrames: AVAudioFramePosition = 0
        let sampleRate = renderFormat.sampleRate

        while renderedFrames < totalFrames {
            if exportCancelRequested { return .failure(AudioExportError.cancelled) }

            // Bound this render chunk by whichever comes first: the buffer's
            // own max size, or the next event's exact frame position. A
            // fixed-size chunk here (the original approach) let several
            // complete grace notes — real ones run as short as ~23ms, well
            // under a ~85ms/4096-frame chunk at typical sample rates — fire
            // their entire note-on *and* note-off before a single frame
            // ever rendered, stacking that many notes' onsets on top of
            // whatever note started the chunk instead of playing in
            // sequence. Summed together at full velocity, that's exactly
            // what surfaced as clipping in a real export of a fast,
            // heavily-ornamented tune. Bounding every chunk at the next
            // event keeps each note-on/off pair on opposite sides of an
            // actual render call, however short the note.
            let nextEventFrame: AVAudioFramePosition = {
                guard eventIndex < timeline.count else { return totalFrames }
                let frame = AVAudioFramePosition((timeline[eventIndex].time * sampleRate).rounded())
                return min(max(frame, renderedFrames), totalFrames)
            }()
            let chunkEnd = min(renderedFrames + AVAudioFramePosition(maxFrames), nextEventFrame)
            let framesThisPass = AVAudioFrameCount(chunkEnd - renderedFrames)

            if framesThisPass > 0 {
                buffer.frameLength = framesThisPass
                do {
                    let status = try engine.renderOffline(framesThisPass, to: buffer)
                    guard status == .success else {
                        return .failure(AudioExportError.renderFailed("render status \(status)"))
                    }
                    try outputFile.write(from: buffer)
                } catch {
                    return .failure(AudioExportError.writeFailed(error))
                }
                renderedFrames = chunkEnd
            }

            // Now that every frame up to this point has actually been
            // rendered, fire every event exactly due at this frame position
            // (there can be several at once — e.g. a multi-note grace
            // cluster) before moving on to the next chunk.
            while eventIndex < timeline.count,
                  AVAudioFramePosition((timeline[eventIndex].time * sampleRate).rounded()) <= renderedFrames {
                let event = timeline[eventIndex]
                switch event.kind {
                case .noteOn:
                    instrument.startNote(event.note, withVelocity: event.velocity, onChannel: event.channel)
                case .noteOff:
                    instrument.stopNote(event.note, onChannel: event.channel)
                case .click:
                    break // never exported
                }
                eventIndex += 1
            }

            let progress = totalFrames > 0 ? Double(renderedFrames) / Double(totalFrames) : 1.0
            DispatchQueue.main.async { self.exportProgress = progress }
        }

        return .success(())
    }
}

package enum AudioExportError: Error, LocalizedError {
    case noTuneLoaded
    case alreadyExporting
    case cancelled
    case couldNotCreateFile(Error)
    case renderSetupFailed(Error)
    case renderFailed(String)
    case writeFailed(Error)

    package var errorDescription: String? {
        switch self {
        case .noTuneLoaded:
            return "No tune is loaded to export."
        case .alreadyExporting:
            return "An export is already in progress."
        case .cancelled:
            return "Export cancelled."
        case .couldNotCreateFile(let error):
            return "Couldn't create the export file: \(error.localizedDescription)"
        case .renderSetupFailed(let error):
            return "Couldn't set up offline rendering: \(error.localizedDescription)"
        case .renderFailed(let reason):
            return "Rendering failed: \(reason)"
        case .writeFailed(let error):
            return "Writing the export file failed: \(error.localizedDescription)"
        }
    }
}
