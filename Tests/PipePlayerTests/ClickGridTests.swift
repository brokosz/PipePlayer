import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

/// Tempo is 60 throughout unless a test says otherwise, so a quarter note
/// is a second and note lengths read as times.
struct ClickGridTests {

    // MARK: - Building tunes

    private func bar(_ lengths: [Double], ending: Int? = nil, meter: String? = nil, pitch: Pitch = .b) -> Measure {
        Measure(
            notes: lengths.map { NoteEvent(pitch: pitch, duration: $0, embellishment: nil) },
            endingNumbers: ending.map { [$0] } ?? [],
            meter: meter.flatMap { Meter($0) }
        )
    }

    private func tune(_ meter: String, _ bars: [Double]..., repeats: Bool = false) -> Tune {
        tune(meter, parts: [TunePart(measures: bars.map { bar($0) }, hasRepeat: repeats)])
    }

    private func tune(_ meter: String, parts: [TunePart]) -> Tune {
        Tune(title: "T", composer: nil, tempo: 60, timeSignature: meter, parts: parts)
    }

    // MARK: - Reading grids

    private struct Beat: Equatable, CustomStringConvertible {
        let time: Double
        let beat: Int
        init(_ time: Double, _ beat: Int) {
            self.time = (time * 1e9).rounded() / 1e9
            self.beat = beat
        }
        var description: String { "(\(time), \(beat))" }
    }

    private func beats(_ clicks: [TimedClick]) -> [Beat] {
        clicks.filter { $0.click.place == .beat }.map { Beat($0.time, $0.click.beat) }
    }
    private func beats(_ tune: Tune) -> [Beat] { beats(ClickGrid.clicks(for: tune, tempo: 60)) }

    private func ones(_ tune: Tune) -> [Double] { beats(tune).filter { $0.beat == 1 }.map(\.time) }

    private func times(_ tune: Tune, _ places: Click.Place..., beat: Int? = nil) -> [Double] {
        ClickGrid.clicks(for: tune, tempo: 60)
            .filter { places.contains($0.click.place) && (beat == nil || $0.click.beat == beat) }
            .map { ($0.time * 1e9).rounded() / 1e9 }
    }

    private func rounded(_ values: Double...) -> [Double] { values.map { ($0 * 1e9).rounded() / 1e9 } }

    // MARK: - Meters

    @Test func twoFour() {
        #expect(beats(tune("2/4", [1, 1], [1, 1])) == [Beat(0, 1), Beat(1, 2), Beat(2, 1), Beat(3, 2)])
    }

    @Test func fourFour() {
        #expect(beats(tune("4/4", [1, 1, 1, 1])) == [Beat(0, 1), Beat(1, 2), Beat(2, 3), Beat(3, 4)])
    }

    @Test func cutTime() {
        #expect(beats(tune("2/2", [2, 2])) == [Beat(0, 1), Beat(2, 2)])
    }

    @Test func sixEight() {
        let jig = tune("6/8", [1.5, 1.5])
        #expect(beats(jig) == [Beat(0, 1), Beat(1.5, 2)])
        #expect(times(jig, .third, .twoThirds) == [0.5, 1, 2, 2.5])
    }

    @Test func nineEight() {
        #expect(beats(tune("9/8", [1.5, 1.5, 1.5])) == [Beat(0, 1), Beat(1.5, 2), Beat(3, 3)])
    }

    @Test func subdivisions() {
        let t = tune("2/4", [2])
        #expect(times(t, .half, beat: 1) == [0.5])
        #expect(times(t, .third, .twoThirds, beat: 1) == rounded(1.0 / 3, 2.0 / 3))
        #expect(times(t, .quarter, .threeQuarters, beat: 1) == [0.25, 0.75])
    }

    /// The beat is the meter's even where the file's tempo isn't scaled.
    @Test func slowAirInSixEight() {
        var air = tune("6/8", [1.5, 1.5])
        air.tempoScaleFactor = 1
        air.typeText = "Slow Air"
        #expect(beats(air) == [Beat(0, 1), Beat(1.5, 2)])
    }

    @Test func meterChange() {
        let t = tune("2/4", parts: [TunePart(measures: [bar([2], meter: "2/4"), bar([3], meter: "6/8")])])
        #expect(beats(t) == [Beat(0, 1), Beat(1, 2), Beat(2, 1), Beat(3.5, 2)])
        #expect(ClickGrid.meterSpans(for: t, tempo: 60) == [
            MeterSpan(start: 0, meter: Meter("2/4")), MeterSpan(start: 2, meter: Meter("6/8"))
        ])
    }

    @Test func noMeterCountsInTwoFour() {
        let t = tune("none", [2])
        #expect(beats(t) == [Beat(0, 1), Beat(1, 2)])
        #expect(ClickGrid.meterSpans(for: t, tempo: 60) == [MeterSpan(start: 0, meter: nil)])
    }

    // MARK: - Pickups

    @Test func pickup() {
        let t = tune("2/4", [0.5], [2])
        #expect(beats(t) == [Beat(0.5, 1), Beat(1.5, 2)])
        #expect(times(t, .half, beat: 2) == [0, 2])
        #expect(ClickGrid.pickup(of: t) == 0.5)
        #expect(ClickGrid.pickup(of: tune("2/4", [2], [2])) == 0)
    }

    @Test func pickupOverABeat() {
        #expect(beats(tune("4/4", [1.5], [4])) == [Beat(0.5, 4), Beat(1.5, 1), Beat(2.5, 2), Beat(3.5, 3), Beat(4.5, 4)])
    }

    @Test func repeatedPickupCompletesTheLastBar() {
        #expect(ones(tune("2/4", [0.5], [2], [1.5], repeats: true)) == [0.5, 2.5, 4.5, 6.5])
    }

    @Test func laterPartPickup() {
        let t = tune("2/4", parts: [TunePart(measures: [bar([2])]), TunePart(measures: [bar([0.5]), bar([2])])])
        #expect(ones(t) == [0, 2.5])
    }

    // MARK: - Endings

    @Test func endingOnABarline() {
        let t = tune("2/4", parts: [TunePart(measures: [bar([2]), bar([2], ending: 1), bar([2], ending: 2)], hasRepeat: true)])
        #expect(ones(t) == [0, 2, 4, 6])
    }

    @Test func endingMidBar() {
        let t = tune("2/4", parts: [TunePart(
            measures: [bar([2]), bar([1]), bar([1], ending: 1), bar([1], ending: 2)], hasRepeat: true)])
        #expect(ones(t) == [0, 2, 4, 6])
    }

    @Test func endingMidBarWithPickup() {
        let t = tune("2/4", parts: [TunePart(
            measures: [bar([0.5]), bar([2]), bar([1]), bar([0.5], ending: 1), bar([1], ending: 2)], hasRepeat: true)])
        #expect(ones(t) == [0.5, 2.5, 4.5, 6.5])
    }

    // MARK: - Irregular bars

    @Test func shortBar() {
        #expect(ones(tune("2/4", [2], [1.5], [2])) == [0, 2, 3.5])
    }

    @Test func longBar() {
        let t = tune("2/4", [2], [3], [2])
        #expect(ones(t) == [0, 2, 5])
        #expect(beats(t).contains(Beat(4, 3)))
    }

    @Test func slightlyLongBar() {
        let t = tune("2/4", [2], [2.25], [2])
        #expect(ones(t) == [0, 2, 4.25])
        #expect(!beats(t).contains { $0.beat > 2 })
    }

    // MARK: - Lining up with the notes

    /// A big ornament on a very short note makes its bar run long; the next
    /// bar's click has to wait for it.
    @Test func ornamentOverrun() throws {
        var first = bar([0.04, 1.96])
        first.notes[0].embellishment = .token("zz")
        let t = tune("2/4", parts: [TunePart(measures: [first, bar([2], pitch: .d)])])
        let secondBar = try #require(ones(t).last)
        #expect(abs(secondBar - 2.015) < 1e-9)
        let note = try #require(MIDIEventBuilder.buildEvents(for: t, tempoOverride: 60)
            .first { $0.kind == .noteOn && $0.note == UInt8(Pitch.d.rawValue) })
        #expect(abs(note.time - secondBar) < 1e-9)
    }

    /// Part loops cut the clicks at part boundaries, so a downbeat has to
    /// land exactly on one. Ungraced repeated notes are held as one, which
    /// changes how they're pointed and so how much an ornament overruns.
    @Test func gridAndTimelineAgree() {
        func fiddly(_ pitch: Pitch) -> Measure {
            var measure = bar([0.03, 0.01, 0.75, 0.25, 2.96], pitch: pitch)
            measure.notes[1].pitch = .e
            measure.notes[1].embellishment = .token("zz")
            measure.notes[3].embellishment = .token("zz")
            return measure
        }
        let part = TunePart(measures: [fiddly(.b), fiddly(.d), fiddly(.d)], hasRepeat: true)
        var t = tune("4/4", parts: [part, part])
        t.rhythm = .strathspey
        let downbeats = ClickGrid.clicks(for: t, tempo: 60).filter { $0.click.place == .beat && $0.click.beat == 1 }
        let timeline = PlayOrder.timeline(of: PlayOrder.performed(t).played, tempo: 60)
        #expect(timeline.count == 2)
        for start in timeline.flatMap({ $0.passes.map { $0.lowerBound } }) {
            #expect(downbeats.contains { abs($0.time - start) < 1e-9 }, "no downbeat at \(start)")
        }
        let lastNote = MIDIEventBuilder.totalDuration(of: MIDIEventBuilder.buildEvents(for: t, tempoOverride: 60))
        #expect(abs((timeline.last?.end ?? 0) - lastNote) < 1e-9)
    }

    @Test func abcSetWithTwoTempos() throws {
        let set = try ABCParser.parse("X:1\nT:A\nM:2/4\nL:1/8\nQ:60\nK:HP\nA2A2|\n\nX:2\nT:B\nM:6/8\nL:1/8\nQ:1/4=90\nK:HP\nA3A3|A3A3|")
        #expect(beats(set) == [Beat(0, 1), Beat(1, 2), Beat(2, 1), Beat(3, 2), Beat(4, 1), Beat(5, 2)])
    }

    // MARK: - Before the tune

    @Test func leadInCountsBack() {
        let march = ClickGrid.leadInClicks(for: tune("2/4", [0.5], [2]), tempo: 60, duration: 1.5, isCountIn: false)
        #expect(beats(march) == [Beat(-1.5, 1), Beat(-0.5, 2)])
        #expect(march.allSatisfy { $0.time < 0 && !$0.click.isCountIn })

        let jig = ClickGrid.leadInClicks(for: tune("6/8", [3]), tempo: 60, duration: 6, isCountIn: true)
        #expect(beats(jig) == [Beat(-6, 1), Beat(-4.5, 2), Beat(-3, 1), Beat(-1.5, 2)])
        #expect(jig.allSatisfy { $0.click.isCountIn })
    }

    /// Two bars are a plain bar, then one with the subdivisions, whatever the
    /// pickup takes out of it.
    @Test func onlyTheCountInsLastBarIsSubdivided() {
        func halves(_ tune: Tune, _ duration: Double, isCountIn: Bool = true) -> [Double] {
            ClickGrid.leadInClicks(for: tune, tempo: 60, duration: duration, isCountIn: isCountIn)
                .filter { $0.click.place == .half }.map(\.time)
        }
        #expect(halves(tune("2/4", [2]), 2) == [-1.5, -0.5])
        #expect(halves(tune("2/4", [2]), 4) == [-1.5, -0.5])
        #expect(halves(tune("4/4", [1], [4]), 7) == [-2.5, -1.5, -0.5])
        // The E lead-in with the metronome on isn't a count-in.
        #expect(halves(tune("2/4", [2]), 2, isCountIn: false) == [-1.5, -0.5])
    }

    @Test func clicksAreInOrder() {
        let clicks = ClickGrid.clicks(for: tune("6/8", [0.5], [3], [2.5], repeats: true), tempo: 90)
        #expect(clicks.map(\.time) == clicks.map(\.time).sorted())
        #expect(clicks.allSatisfy { $0.time >= 0 })
    }

    @Test func anEmptyTuneHasNoClicks() {
        #expect(ClickGrid.clicks(for: .empty, tempo: 60).isEmpty)
        #expect(ClickGrid.clicks(for: tune("2/4", parts: [TunePart(measures: [])]), tempo: 60).isEmpty)
    }

    // MARK: - Grace notes written out as notes (ABC, MusicXML)

    /// Where the `index`th note of the tune starts, as played.
    private func start(ofNote index: Int, in tune: Tune) -> Double {
        let notes = tune.parts.flatMap(\.measures).flatMap(\.notes)
        return notes[..<index].reduce(0) { $0 + PlayOrder.beats(of: $1) } * 60 / tune.tempo
    }

    @Test func aBigOrnamentInABCStretchesItsBeat() throws {
        // Four graces on a sixteenth overrun it by an eighth of a beat.
        let tune = try ABCParser.parse("X:1\nT:T\nM:2/4\nL:1/16\nQ:1/4=60\nK:HP\n{GdGe}BcdB {gde}dcBA|BcdB dcBA|]\n")
        let grid = beats(ClickGrid.clicks(for: tune, tempo: tune.tempo))
        #expect(tune.tempo == 60)
        #expect(grid.map(\.beat) == [1, 2, 1, 2])
        // Beat 2 is on the first grace of the ornament that decorates it.
        #expect(abs(grid[1].time - start(ofNote: 8, in: tune)) < 1e-6)
        #expect(grid[1].time > 1.1)
        #expect(abs(grid[2].time - start(ofNote: 15, in: tune)) < 1e-6)
    }

    @Test func gracesAtTheEndOfABarKeepTheNextOneInTime() throws {
        let tune = try ABCParser.parse("X:1\nT:T\nM:2/4\nL:1/4\nQ:1/4=60\nK:HP\nBc|{gde}|dc|]\n")
        let events = MIDIEventBuilder.buildEvents(for: tune, tempoOverride: 60)
        let end = MIDIEventBuilder.totalDuration(of: events)
        let grid = beats(ClickGrid.clicks(for: tune, tempo: 60))
        #expect(grid.allSatisfy { $0.time < end })
        #expect(grid.count == 4)
    }

    @Test func graceNotesInMusicXMLHaveNoWrittenLength() throws {
        let grace = "<note><grace/><pitch><step>G</step><octave>5</octave></pitch><type>32nd</type></note>"
        let xml = """
        <?xml version="1.0"?><score-partwise><part-list><score-part id="P1"><part-name>M</part-name></score-part></part-list>
        <part id="P1"><measure number="1"><attributes><divisions>4</divisions><time><beats>2</beats><beat-type>4</beat-type></time></attributes>
        \(String(repeating: grace, count: 5))
        <note><pitch><step>B</step><octave>4</octave></pitch><duration>1</duration><type>16th</type></note>
        <note><pitch><step>B</step><octave>4</octave></pitch><duration>7</duration></note>
        </measure></part></score-partwise>
        """
        let measure = try #require(try MusicXMLParser.parse(Data(xml.utf8)).parts.first?.measures.first)
        #expect(measure.notes.map(PlayOrder.writtenBeats).reduce(0, +) == 2)
        #expect(PlayOrder.beats(of: [measure]) > 2.04)
    }
}
