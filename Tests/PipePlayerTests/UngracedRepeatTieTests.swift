import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

struct UngracedRepeatTieTests {
    private func note(_ pitch: Pitch, _ emb: String? = nil, rest: Bool = false) -> NoteEvent {
        NoteEvent(pitch: pitch, duration: 1, embellishment: emb.map { .token($0) }, isRest: rest)
    }

    private func tune(_ measures: [[NoteEvent]]) -> Tune {
        Tune(title: "T", composer: nil, tempo: 60, timeSignature: "2/4",
             parts: [TunePart(measures: measures.map { Measure(notes: $0) })])
    }

    private func ties(_ t: Tune) -> [Bool] {
        t.tyingUngracedRepeats().parts.flatMap(\.measures).flatMap(\.notes).map(\.isTiedToNext)
    }

    @Test func ungracedRepeatIsTied() {
        #expect(ties(tune([[note(.lowA), note(.lowA), note(.b)]])) == [true, false, false])
    }

    @Test func gracedRepeatIsStruckAgain() {
        #expect(ties(tune([[note(.lowA), note(.lowA, "gg")]])) == [false, false])
    }

    @Test func tiesAcrossABarline() {
        #expect(ties(tune([[note(.c), note(.lowA)], [note(.lowA), note(.lowA)]])) == [false, true, true, false])
    }

    @Test func aRestBreaksIt() {
        #expect(ties(tune([[note(.lowA), note(.lowA, rest: true), note(.lowA)]])) == [false, false, false])
    }

    @Test func untiedRepeatPlaysAsOneNote() {
        let events = MIDIEventBuilder.buildEvents(for: tune([[note(.lowA), note(.lowA)], [note(.lowA)]]))
        #expect(events.filter { $0.kind == .noteOn }.count == 1)
        #expect(events.filter { $0.kind == .noteOff }.count == 1)
    }

    @Test func gracedRepeatPlaysTwice() {
        let events = MIDIEventBuilder.buildEvents(for: tune([[note(.lowA), note(.lowA, "gg")]]))
        #expect(events.filter { $0.kind == .noteOn && $0.note == UInt8(Pitch.lowA.rawValue) }.count == 2)
    }
}
