# Time Signature and Metronome Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show the meter at the playhead, and add a metronome and count-in that stay on the tune's beat through tempo changes, loops, seeks and sets.

**Architecture:** Parsers put a `Meter` on every `Measure`. A pure `ClickGrid` walks `PlayOrder` and produces timed clicks for every subdivision. `PlaybackScheduler` fires them on the same clock as the notes, through their own callback. The engine decides from the current settings whether each one sounds, and a `ClickPlayer` plays it.

**Tech Stack:** Swift 6, SwiftUI (macOS 13), AVFoundation, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-27-metronome-design.md`

## Global Constraints

- macOS 13+. No new dependencies. Must compile under CI's Xcode 16 Swift: keep pure logic off SwiftUI views.
- Run tests with `swift test --no-parallel`, as CI does.
- The beat comes from the meter, never from `displayTempoScaleFactor`.
- No existing file's `Tune.tempo` or `tempoScaleFactor` changes.
- Clicks never appear in `PlaybackEngine.events`, `duration`, MIDI Out or exports.
- Changing a metronome setting never restarts the notes.
- Beat and length comparisons use quarter notes. "Short" means more than 1/16 of a quarter under a full bar.
- Defaults: metronome off, beat only, first beat, no count-in, click volume 0.7.
- Tests use scratch `UserDefaults` (`SoundSettingsTests.scratch()`), never `.standard`.
- Work on a branch. Leave the untracked `Tests/PipePlayerTests/ZZCepxProbeTests.swift` and `not enough to change.mp3` alone.

## Review Focus

1. A big ornament on a very short note at a loop's edge: exactly one downbeat click at the seam (Task 3 `gridAndTimelineAgree`, Task 5 `oneClickAtTheSeam`).
2. A file with no stated meter, or `M:none`: plays and clicks in 2/4, header shows no meter, no crash (Task 1 `unreadableMetersAreNil`, Task 3 `noMeterCountsInTwoFour`).
3. Swapping plugin or exporting while the click is on: no crash, and the click comes back (Task 6 `clicksSurviveAnExport`).
4. Pressing pause or stop during the count-in: playback stops at 0, and Play counts in again (Task 7 `pausingDuringTheCountInStartsItAgain`).
5. Every beat set to off: silent click, but the count-in still sounds (Task 4 `countInIgnoresThePattern`).

---

### Task 1: Meter

**Files:** Create `Sources/PipePlayer/Models/Meter.swift`. Modify `Sources/PipePlayer/Models/Tune.swift`, `Sources/PipePlayer/Music/EmbellishmentExpander.swift`. Test `Tests/PipePlayerTests/MeterTests.swift` (create).

**Produces:**
- `struct Meter: Equatable, Hashable, Codable, Sendable { let count: Int; let unit: Int }`
  - `init?(_ text: String)`: `"6/8"`, `"C"` as 4/4, `"C|"` and `"C_"` as 2/2. Nil unless both numbers are above 0.
  - `var text: String`, `var barLength: Double`, `var beatLength: Double`, `var beatsPerBar: Int`
  - `static let assumed` is 2/4
- `Measure.meter: Meter? = nil`, `Measure.stretch: Double = 1`
- `TunePart.startsTune: Bool = false`: this part opens a new tune inside a combined ABC set.

- [ ] **Step 1: Failing tests**

```swift
@Test(arguments: [("2/4", 2.0, 1.0, 2), ("3/4", 3, 1, 3), ("4/4", 4, 1, 4), ("C", 4, 1, 4),
                  ("2/2", 4, 2, 2), ("C|", 4, 2, 2), ("6/8", 3, 1.5, 2), ("9/8", 4.5, 1.5, 3), ("12/8", 6, 1.5, 4)])
func beats(text: String, bar: Double, beat: Double, count: Int) throws {
    let meter = try #require(Meter(text))
    #expect(meter.barLength == bar)
    #expect(meter.beatLength == beat)
    #expect(meter.beatsPerBar == count)
}
@Test func unreadableMetersAreNil() {
    for text in ["", "none", "3+2/8", "0/4", "4/0", "4"] { #expect(Meter(text) == nil) }
}
@Test func ornamentsKeepTheMeasuresMeter() {
    // One-measure tune, meter 6/8, stretch 0.5, one note with .token("gg"), endingNumbers [1]
    let m = EmbellishmentExpander.expand(tune: tune).parts[0].measures[0]
    #expect(m.meter == Meter("6/8") && m.stretch == 0.5 && m.endingNumbers == [1])
}
```

- [ ] **Step 2:** `swift test --no-parallel --filter MeterTests`: fails, `Meter` not defined.
- [ ] **Step 3:** Implement. The expander copies the measure and replaces `notes`, instead of building a new `Measure`.
- [ ] **Step 4:** Full suite passes. Commit: `Meter type, carried by each measure`.

### Task 2: Parsers

**Files:** Modify `Sources/PipePlayer/Parsers/BWWParser.swift`, `ABCParser.swift`, `MusicXMLParser.swift`. Test: the matching three test files.

**Consumes:** Task 1. **Produces:** every parsed measure has the meter in force at its first note, or nil if none was stated. `Tune.timeSignature` is the first meter stated.

- [ ] **Step 1: Failing tests**, using each file's existing fixture style:
  - BWW `aMidTuneMeterChangeKeepsBoth`: `2_4`, one bar, `6_8`, one bar. Measure meters are `[2/4, 6/8]`, `timeSignature == "2/4"`, and `tempo` and `tempoScaleFactor` equal what today's code gives (`TuneTempo,80` gives 120 and 1.5).
  - ABC `bodyMeterLineChangesTheMeter` (`M:6/8` on its own body line) and `inlineMeterChangesTheMeter` (`|[M:6/8]`): meters `[2/4, 6/8]`, and `timeSignature == "2/4"`.
  - ABC `aSetKeepsEachTunesMeterAndStretch`:

```swift
let tune = try ABCParser.parse("X:1\nT:A\nM:2/4\nL:1/8\nQ:60\nK:HP\nA2A2|\n\nX:2\nT:B\nM:6/8\nL:1/8\nQ:1/4=90\nK:HP\nA3A3|A3A3|")
#expect(tune.parts.map(\.startsTune) == [true, true])
#expect(tune.parts[1].measures.allSatisfy { $0.meter == Meter("6/8") && abs($0.stretch - 60.0 / 90) < 1e-9 })
#expect(tune.parts[0].measures[0].stretch == 1)
```

  - ABC and BWW `noStatedMeterIsNil`: measure meters nil, `timeSignature == "2/4"`.
  - MusicXML `eachVoiceKeepsItsOwnMeters`: two parts, each 2/4 then 6/8. Both have measure meters `[2/4, 6/8]` and `timeSignature == "2/4"`.
- [ ] **Step 2:** Run the three suites. The new tests fail.
- [ ] **Step 3:** Implement.
  - BWW keeps its running `timeSignature` for the pickup check and tempo scale, and adds the first one seen.
  - ABC adds a meter body token. A body `M:` line is appended to `bodyLines` as `[M:…]`, and other inline fields are still skipped. Use `normalizeMeter`.
  - MusicXML moves the running meter into `PartAccumulator`.
- [ ] **Step 4:** Full suite passes. Commit: `Parsers: keep every meter change, per measure`.

### Task 3: Click grid

**Files:** Create `Sources/PipePlayer/Music/ClickGrid.swift`. Modify `Sources/PipePlayer/Music/PlayOrder.swift`, `MIDIEventBuilder.swift`, `Audio/PlaybackEngine.swift` (`partTimeline` only). Test `Tests/PipePlayerTests/ClickGridTests.swift` (create).

**Consumes:** Tasks 1-2. **Produces:**

```swift
struct Click: Equatable, Sendable {
    enum Place: CaseIterable, Sendable { case beat, half, third, twoThirds, quarter, threeQuarters }
    let beat: Int          // 1-based
    let meter: Meter       // .assumed where none is stated
    let place: Place
    var isCountIn = false
}
struct TimedClick: Equatable, Sendable { var time: TimeInterval; let click: Click }
struct MeterSpan: Equatable { var start: TimeInterval; let meter: Meter? }
enum ClickGrid {
    static func clicks(for tune: Tune, tempo: Double) -> [TimedClick]      // sorted by time
    static func meterSpans(for tune: Tune, tempo: Double) -> [MeterSpan]   // equal neighbors merged
    static func pickup(of tune: Tune) -> Double                            // quarters, 0 if none
    static func firstMeter(of tune: Tune) -> Meter
    /// Clicks in -duration..<0, counting back from the first downbeat.
    static func leadInClicks(for tune: Tune, tempo: Double, duration: TimeInterval, isCountIn: Bool) -> [TimedClick]
}
extension PlayOrder {
    /// As `MIDIEventBuilder` plays it: ties, then style (`written`), then ornaments (`played`).
    static func performed(_ tune: Tune) -> (written: Tune, played: Tune)
}
```

`MIDIEventBuilder.buildEvents`, `rebuildEvents`' part timeline and `ClickGrid` all use `performed`, so notes, part boundaries and clicks share exact times. Today the part timeline skips the tie step.

- [ ] **Step 1: Failing tests.** Tempo 60, so a quarter is a second. `bars` are lists of note lengths, and the helper sets `timeSignature` only. `beats(t)` is `[(time, beat)]` for `.beat` clicks, and `ones(t)` is the times where beat is 1. Compare times within 1e-9.

| Test | Input | Expected |
|---|---|---|
| `twoFour` | 2/4, `[1,1] [1,1]` | beats (0,1) (1,2) (2,1) (3,2) |
| `fourFour` | 4/4, `[1,1,1,1]` | (0,1) (1,2) (2,3) (3,4) |
| `cutTime` | 2/2, `[2,2]` | (0,1) (2,2) |
| `sixEight` | 6/8, `[1.5,1.5]` | (0,1) (1.5,2). Thirds at 0.5, 1, 2, 2.5 |
| `nineEight` | 9/8, `[1.5,1.5,1.5]` | (0,1) (1.5,2) (3,3) |
| `subdivisions` | 2/4, `[2]`, beat 1 | half 0.5, third 1/3, twoThirds 2/3, quarter 0.25, threeQuarters 0.75 |
| `pickup` | 2/4, `[0.5] [2]` | (0.5,1) (1.5,2). Half at 0 on beat 2 |
| `pickupOverABeat` | 4/4, `[1.5] [4]` | (0.5,4) (1.5,1) (2.5,2) (3.5,3) (4.5,4) |
| `repeatedPickupCompletesTheLastBar` | 2/4 repeat, `[0.5] [2] [1.5]` | ones 0.5, 2.5, 4.5, 6.5 |
| `laterPartPickup` | 2/4, parts `[2]` and `[0.5] [2]` | ones 0, 2.5 |
| `endingOnABarline` | 2/4 repeat, `[2] [2]¹ [2]²` | ones 0, 2, 4, 6 |
| `endingMidBar` | 2/4 repeat, `[2] [1] [1]¹ [1]²` | ones 0, 2, 4, 6 |
| `endingMidBarWithPickup` | 2/4 repeat, `[0.5] [2] [1] [0.5]¹ [1]²` | ones 0.5, 2.5, 4.5, 6.5 |
| `shortBar` | 2/4, `[2] [1.5] [2]` | ones 0, 2, 3.5 |
| `longBar` | 2/4, `[2] [3] [2]` | ones 0, 2, 5. Beat 3 at 4 |
| `slightlyLongBar` | 2/4, `[2] [2.25] [2]` | ones 0, 2, 4.25. No beat 3 |
| `meterChange` | 2/4 `[2]`, 6/8 `[3]`, set on the measures | ones 0, 2. Beat 2 at 1, 3.5 |
| `slowAirInSixEight` | 6/8, `tempoScaleFactor` 1 | same as `sixEight` |
| `noMeterCountsInTwoFour` | `timeSignature` "none", `[2]` | (0,1) (1,2). `meterSpans` meter is nil |

  Also:
  - `ornamentOverrun`: 2/4, first note 0.04 long with `.token("zz")`, then 1.96, then bar `[2]` on another pitch. The second beat 1 is at 2.015 and equals that bar's first note-on from `MIDIEventBuilder`.
  - `abcSetWithTwoTempos`: Task 2's set. Ones 0, 2, 4. Beat 2 at 1, 3, 5.
  - `gridAndTimelineAgree`: a two-part strathspey with ungraced repeats and `zz` ornaments on short notes. All bars are full in written length. Each part's `PlayOrder.timeline` start on `performed(tune).played` equals a beat 1.
  - `leadInCountsBack`: 2/4 with pickup 0.5, duration 1.5. `.beat` clicks at -1.5 (beat 1) and -0.5 (beat 2). With 6/8 and no pickup, duration 6: beats 1, 2, 1, 2 at -6, -4.5, -3, -1.5.
- [ ] **Step 2:** `swift test --no-parallel --filter ClickGridTests`: fails, `ClickGrid` not defined.
- [ ] **Step 3:** Implement. A measure's meter is `measure.meter`. If no measure in the tune has one, use `Meter(tune.timeSignature) ?? .assumed`; otherwise use `.assumed` for the gaps. Written length is the measure's beats ÷ `stretch`. The bar walk, over measures in play order:

```
i = 0
while i < pieces.count:
    p = pieces[i]; bar = p.meter.barLength; tol = 1/16
    if p.length >= bar - tol:            place([p], from: .start); i += 1
    else if !p.opensTune, n = run(i):    place(pieces[i..<i+n], from: .start); i += n
    else if p.opensTune || p.opensPass:  place([p], from: .end); i += 1
    else:                                place([p], from: .start); i += 1

run(i): add up lengths from i. Stop with nil at a piece that opens a tune or
        has another meter or stretch, or once the total is over bar + tol.
        Return the count when the total is within tol of bar.
place(from: .start): beat k at k * beatLength while that is < length - tol. For
        k >= beatsPerBar, also require half a beat left.
place(from: .end): the same beats counted back from the end. Keep every place at >= 0.
```

  `opensTune` is the first measure of the tune, or of a part with `startsTune`. `opensPass` is the first measure of any pass. Map a written position to a time through its note: find the written note containing it, then go the same fraction of the way through that note's played (ornamented) span.
- [ ] **Step 4:** Full suite passes. Commit: `Click grid: beats from the meter, in play order`.

### Task 4: Metronome settings

**Files:** Create `Sources/PipePlayer/Audio/MetronomeSettings.swift`. Test `Tests/PipePlayerTests/MetronomeSettingsTests.swift` (create).

**Consumes:** `Click`, `Meter`. **Produces:**

```swift
enum Subdivision: String, CaseIterable, Codable, Sendable { case beat, halves, triplets, quarters }
enum AccentMode: String, CaseIterable, Codable, Sendable { case firstBeat, allEqual, strongWeak, custom }
enum BeatAccent: String, Codable, Sendable { case off, normal, accent }
enum ClickSound: CaseIterable, Sendable { case strong, medium, weak, subdivision }
enum CountIn: Int, CaseIterable, Codable, Sendable { case off = 0, oneBar = 1, twoBars = 2 }

struct ClickPattern: Codable, Equatable, Sendable {
    var subdivision = Subdivision.beat
    var accents = AccentMode.firstBeat
    var custom: [Int: [BeatAccent]] = [:]            // by beats per bar
    func sound(for click: Click) -> ClickSound?      // nil is silent
    func beatSounds(for meter: Meter) -> [ClickSound?]
    mutating func tapBeat(_ beat: Int, in meter: Meter)
}
@MainActor final class MetronomeSettings: ObservableObject {
    static let shared: MetronomeSettings
    init(defaults: UserDefaults)
    @Published var pattern: ClickPattern   // PipePlayer.metronomePattern, JSON
    @Published var countIn: CountIn        // PipePlayer.metronomeCountIn
    @Published var volume: Double          // PipePlayer.metronomeVolume, 0.7
}
```

- [ ] **Step 1: Failing tests**
  - `firstBeat`: 4/4 gives `[.strong, .weak, .weak, .weak]`. `allEqual` gives four `.weak`.
  - `strongWeak`: 4/4 gives `[.strong, .weak, .medium, .weak]`, 6/8 gives `[.strong, .weak]`, 12/8 gives strong then three weak.
  - `subdivisionsPickTheirPlaces`: halves sounds `.half` only. Triplets sounds `.third` and `.twoThirds`. Quarters sounds `.quarter`, `.half` and `.threeQuarters`. All are `.subdivision`.
  - `tappingCopiesThePatternIntoCustom`: from strong-weak in 4/4, tapping beat 2 gives mode `.custom` and `[.accent, .accent, .accent, .normal]`.
  - `tapCycle`: normal, accent, off, normal.
  - `patternsAreKeptPerBeatCount`: tapping in 4/4 leaves 2/4 as strong, weak.
  - `anOffBeatKeepsItsSubdivisions`.
  - `beatsPastTheBarAreWeak`: beat 3 in 2/4 is `.weak` in every mode.
  - `countInIgnoresThePattern`: with every beat off, a count-in click is `.strong` on beat 1, `.weak` on others, and nil for any place but `.beat`.
  - `settingsAreRemembered`: a second instance on the same defaults matches. Fresh defaults give the Global Constraints values.
- [ ] **Step 2:** Run the suite: fails. **Step 3:** Implement. **Step 4:** Passes. Commit: `Metronome settings`.

### Task 5: Scheduler clicks and lead-in before a loop

**Files:** Modify `Sources/PipePlayer/Audio/PlaybackScheduler.swift`, `Music/MIDIEventBuilder.swift` (`Kind`), `Audio/PlaybackEngine.swift` (`renderOffline` ignores clicks). Test `PlaybackSchedulerLoopTests.swift`.

**Produces:**
- `ScheduledMIDIEvent.Kind.click(Click)` and `init(click: TimedClick)`, with note and velocity 0.
- `start(events:leadIn: [ScheduledMIDIEvent] = [], from:loop:onNoteOn:onNoteOff:onClick: @escaping @Sendable (Click) -> Void = { _ in }, onFinished:)`
- `loopPass(_:slice:leadIn: = [], from:loop:)`: pass 0 plays `leadIn`, then the slice. Later passes play only the slice.

- [ ] **Step 1: Failing tests**
  - `oneClickAtTheSeam`: clicks at 0, 1, 2, 3, 4, loop `0..<4`, each shifted by ±1e-12. The slice has exactly 4, without the one at 4.
  - `leadInPlaysBeforeTheFirstPassOnly`: from -2, lead-in clicks at -2 and -1, loop `0..<4`. Pass 0 elapsed starts 0, 1, 2. Pass 1 starts at elapsed 6 and has no lead-in.
  - `clicksGoToTheirOwnCallback`: run `start` with one note and one click within 0.05s. `onNoteOn` fires once and `onClick` once.
- [ ] **Step 2:** Fails. **Step 3:** Implement. Without a loop, the lead-in is put in front of `events`. **Step 4:** Full suite passes. Commit: `Scheduler: clicks, and a lead-in ahead of a loop`.

### Task 6: Click player

**Files:** Create `Sources/PipePlayer/Audio/ClickPlayer.swift`. Modify `Sources/PipePlayer/Audio/PlaybackEngine.swift`, `package_app.sh`. Test `Tests/PipePlayerTests/ClickPlayerTests.swift` (create).

**Consumes:** `ClickSound`. **Produces:**

```swift
enum ClickSamples {
    static let format: AVAudioFormat                                     // 44.1 kHz mono float
    static func load(from folder: URL?) -> [ClickSound: AVAudioPCMBuffer] // always all four
}
final class ClickPlayer: @unchecked Sendable {
    init(engine: AVAudioEngine, samplesFolder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Clicks"))
    var volume: Float
    func play(_ sound: ClickSound)   // any thread
    func suspend()                   // before the audio engine pauses or stops
    func resume()                    // after it starts again
    private(set) var playCount: Int  // for tests
}
```

- Files in `Resources/Clicks/`: `accent.wav`, `beat.wav`, optional `medium.wav`. Convert to `format`, and trim everything before the first sample over 1% of the peak.
- No `medium.wav`: accent × 0.6. Subdivision: beat × 0.5.
- Accent or beat missing or unreadable: generate all four, so the set matches. 30 ms decaying sines: strong 1760 Hz at 0.9, medium 1480 Hz at 0.7, weak 1175 Hz at 0.55, subdivision 880 Hz at 0.3.
- One lock covers `play`, `suspend` and `resume`. `play` does nothing while suspended or if the engine isn't running, starts the node if needed, and schedules with `.interrupts`.

- [ ] **Step 1: Failing tests**
  - `missingSamplesAreGenerated`: a nil folder, an empty folder, and one with a corrupt `accent.wav` each give four non-silent buffers.
  - `bundledSamplesAreTrimmed`: write a WAV with 0.1s of silence then a tone as both files. The first frame is over 1% of the peak, and medium's peak is 0.6 × strong's, within 0.01.
  - `playingWhileTheEngineIsStoppedDoesNothing`: a stopped `AVAudioEngine`. `play` doesn't crash and `playCount == 0`.
  - `clicksSurviveAnExport`: on a `PlaybackEngine`, export a short WAV, then `clickPlayer.play(.strong)` raises `playCount` by 1.
- [ ] **Step 2:** Fails.
- [ ] **Step 3:** Implement. `PlaybackEngine` gets `let clickPlayer: ClickPlayer`, created before its first `engine.start()`. Call `suspend()` and `resume()` around the engine changes in `attachHostedInstrument`, `detachHostedInstrument` and `renderOffline`, on its failure path too. `package_app.sh` copies `Resources/Clicks/*.wav` into `Contents/Resources/Clicks/` when the folder exists.
- [ ] **Step 4:** Full suite passes. Commit: `Click player with bundled samples or generated ticks`.

### Task 7: Engine

**Files:** Modify `Sources/PipePlayer/Audio/PlaybackEngine.swift`, `Tests/PipePlayerTests/LeadInTests.swift`. Test `Tests/PipePlayerTests/MetronomeEngineTests.swift` (create).

**Consumes:** Tasks 3-6. **Produces:**
- `init(settings:metronome: MetronomeSettings = .shared, sampler:)`
- `@Published var isMetronomeOn = false`
- `private(set) var clicks: [TimedClick]`, over the whole set
- `var currentMeter: Meter?` at the playhead
- `static func leadInDuration(for tune: Tune, tempo: Double) -> TimeInterval`, dropping `beatInQuarters`
- `var countInDuration: TimeInterval`: bars × bar length less the pickup, never below 0
- `private(set) var activeLoop`, no longer fully private
- `func exportTimeline() -> [ScheduledMIDIEvent]`, pulled out of `exportAudio`

- [ ] **Step 1: Failing tests** (tempo 60 unless stated, meters set on the measures)
  - `clicksFollowASet`: segments 2/4 `[2]` at 60 and 6/8 `[3]` at 90. Ones at 0 and 2, beat 2 at 1 and 3. `currentMeter` is 2/4 at 0 and 6/8 after `seek(to: 2.5)`.
  - `tempoChangeMovesTheClicks`: 2/4 `[2]` at 120 puts beat 2 at 0.5.
  - `mutingTheMelodyKeepsTheClicks`: with two voices, muting the first leaves `clicks` unchanged.
  - `eventsAndExportHaveNoClicks`: metronome and count-in on. Neither `events` nor `exportTimeline()` has a `.click`, and `duration` is unchanged.
  - `togglingDoesNotRebuildOrRestart`: while playing, changing the toggle, pattern and volume leaves `eventRebuilds` and `playbackAnchorOffset` unchanged.
  - `clicksPlayOnlyWhenOn`: 2/4 at 600, play 0.5s. `clickPlayer.playCount` is 0 when off, above 0 when on, and above 0 with MIDI Out on.
  - `wholeTuneLoopWrapsInTheScheduler`: in `.tune` mode, after `play()`, `activeLoop == 0..<duration` and `loopRange == nil`.
  - `leadInBeforeAWholeTuneLoop`: `.tune` mode with lead-in on. `playbackAnchorOffset == -2`, `currentTime == 0`.
  - `countInLengths`: 4/4: 1 bar is 4s, 2 bars is 8s. 6/8 at 90: 2 bars is 4s. 4/4 with a 1-beat pickup: 1 bar is 3s.
  - `countInAndLeadInOverlap`: 4/4, 1 bar, lead-in on: `playbackAnchorOffset == -4`. Lead-in only: -2.
  - `countInPlaysWithTheMetronomeOff`: 4/4 at 600, 2 bars. After 0.5s of count-in, `playCount` is above 0.
  - `noCountInMidTuneOrInAPartLoop`: the anchor offset equals the playhead.
  - `pausingDuringTheCountInStartsItAgain`: play, pause, `currentTime == 0`, play: `playbackAnchorOffset == -4`.
  - `LeadInTests`: use the new signature, with the same expected values. Add `aSlowAirCountsDottedQuarters`: 6/8, `tempoScaleFactor` 1, tempo 90, gives 2s.
- [ ] **Step 2:** Fails.
- [ ] **Step 3:** Implement.
  - The scheduler always gets every click. The click callback reads the on/off flag and `ClickPattern` from a lock-protected copy, kept current by the toggle's `didSet` and a Combine sink. Count-in clicks skip the on/off check.
  - Clicks before 0 cover the longer of count-in and lead-in, flagged `isCountIn` when a count-in is set. The E keeps its own two beats, ending at 0.
  - The scheduler's loop is `loopRange`, or `0..<duration` in `.tune` mode. The lead-in and count-in conditions still test `loopRange == nil`.
  - `tickUIProgress` holds at 0 before the start in the looping branch too. Remove the `.tune` branch of `handleFinished` and `play(withLeadIn:)`.
- [ ] **Step 4:** Full suite passes. Commit: `Metronome and count-in follow the tune`.

### Task 8: Interface

**Files:** Create `Sources/PipePlayer/Views/MetronomePopover.swift`. Modify `Views/TransportControlsView.swift`, `Views/ContentView.swift`, `README.md`, `site/guide.html`.

**Consumes:** Tasks 4 and 7.

- [ ] **Step 1:** Header. Single tune: `· 2/4` after the composer, from `engine.currentMeter?.text`, left out when nil. Set: `Tune title · 2/4`. Accessibility label "Time signature 2/4".
- [ ] **Step 2:** Transport. A `metronome` toggle after the lead-in button, and a `chevron.down` button that opens the popover. Labels "Metronome" and "Metronome Options". Let the volume slider shrink (`minWidth: 80, maxWidth: 150`) so the row fits the 480 pt minimum window. Update the comment on the lead-in's icon.
- [ ] **Step 3:** Popover rows in the spec's order: Subdivision (Beat, Halves, Triplets, Quarters), Accents (First beat, All equal, Strong-weak, Custom), Beats, Count-in (Off, 1 bar, 2 bars), Click volume. The beat row uses `currentMeter ?? .assumed` and `beatSounds(for:)`. Each button calls `tapBeat`, with a label such as "Beat 2, accent".
- [ ] **Step 4:** README feature line. In the guide, the transport row list and a Metronome section next to Lead-in.
- [ ] **Step 5:** `swift build` and the full suite pass. Then package and run the app, and check:
  - Header and popover in light and dark, at 480 pt wide, and with macOS 13-15 style controls if available.
  - By ear: a march with a pickup, a jig, a 2/2 reel and a mixed set. Each with a part loop and a whole loop, and with a SoundFont and a plugin.
  - Count-in with and without the E lead-in and the metronome.
- [ ] **Step 6:** Commit: `Metronome controls and time signature in the header`.

### When Brad's samples arrive

Add the WAVs to `Resources/Clicks/`, check that the license allows redistribution, add the credit to the README's Credits, package, and listen. If they aren't CC0, change the README's "The bundled samples are CC0" line. Nothing above waits on this.
