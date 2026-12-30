import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

struct MeterTests {

    @Test(arguments: [
        ("2/4", 2.0, 1.0, 2), ("3/4", 3, 1, 3), ("4/4", 4, 1, 4), ("C", 4, 1, 4),
        ("2/2", 4, 2, 2), ("C|", 4, 2, 2), ("C_", 4, 2, 2),
        ("6/8", 3, 1.5, 2), ("9/8", 4.5, 1.5, 3), ("12/8", 6, 1.5, 4)
    ])
    func beats(text: String, bar: Double, beat: Double, count: Int) throws {
        let meter = try #require(Meter(text))
        #expect(meter.barLength == bar)
        #expect(meter.beatLength == beat)
        #expect(meter.beatsPerBar == count)
    }

    @Test func unreadableMetersAreNil() {
        for text in ["", "none", "3+2/8", "0/4", "4/0", "4"] {
            #expect(Meter(text) == nil, "\(text)")
        }
    }

    @Test func textIsAFraction() {
        #expect(Meter("C|")?.text == "2/2")
        #expect(Meter("6/8")?.text == "6/8")
    }

    @Test func ornamentsKeepTheMeasuresMeter() {
        var measure = Measure(notes: [NoteEvent(pitch: .b, duration: 1, embellishment: .token("gg"))], endingNumbers: [1])
        measure.meter = Meter("6/8")
        measure.stretch = 0.5
        let tune = Tune(title: "T", composer: nil, tempo: 60, timeSignature: "6/8", parts: [TunePart(measures: [measure])])
        let expanded = EmbellishmentExpander.expand(tune: tune).parts[0].measures[0]
        #expect(expanded.notes.count > 1)
        #expect(expanded.meter == Meter("6/8"))
        #expect(expanded.stretch == 0.5)
        #expect(expanded.endingNumbers == [1])
    }
}
