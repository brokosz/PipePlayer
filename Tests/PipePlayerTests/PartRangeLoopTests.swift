import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

/// Shift-clicking parts on the progress bar loops a run of them.
@MainActor
struct PartRangeLoopTests {
    /// Four 2-second parts at 60 bpm: 0–2, 2–4, 4–6, 6–8.
    private func fourPartEngine() -> PlaybackEngine {
        func part(_ pitch: Pitch) -> TunePart {
            TunePart(measures: [Measure(notes: [
                NoteEvent(pitch: pitch, duration: 1, embellishment: nil),
                NoteEvent(pitch: pitch, duration: 1, embellishment: nil)
            ])])
        }
        let tune = Tune(title: "T", composer: nil, tempo: 60, timeSignature: "2/4",
                        parts: [part(.b), part(.c), part(.d), part(.e)])
        let engine = PlaybackEngine()
        engine.load(voices: [Voice(id: "melody", name: "Melody", tune: tune)])
        return engine
    }

    @Test func shiftClickWithLoopingOffLoopsFromThePlayhead() {
        let engine = fourPartEngine()
        engine.seek(to: 2.5)
        engine.extendPartLoop(to: 3)
        #expect(engine.loopMode == .part)
        #expect(engine.loopedParts == 1...3)
        #expect(engine.loopRange == 2..<8)
    }

    @Test func stretchesBackwardsToo() {
        let engine = fourPartEngine()
        engine.seek(to: 5)
        engine.extendPartLoop(to: 0)
        #expect(engine.loopedParts == 0...2)
        #expect(engine.loopRange == 0..<6)
    }

    @Test func aSecondShiftClickMovesTheFarEndNotTheAnchor() {
        let engine = fourPartEngine()
        engine.seek(to: 2.5)
        engine.extendPartLoop(to: 3)
        engine.extendPartLoop(to: 2)
        #expect(engine.loopedParts == 1...2)
        engine.extendPartLoop(to: 0)
        #expect(engine.loopedParts == 0...1)
    }

    @Test func seekingInsideTheRunKeepsIt() {
        let engine = fourPartEngine()
        engine.extendPartLoop(to: 2)
        engine.seek(to: 4.5)
        #expect(engine.loopedParts == 0...2)
    }

    @Test func seekingOutsideTheRunLoopsJustThatPart() {
        let engine = fourPartEngine()
        engine.extendPartLoop(to: 1)
        engine.seek(to: 6.5)
        #expect(engine.loopedParts == 3...3)
        engine.extendPartLoop(to: 2)
        #expect(engine.loopedParts == 2...3)
    }

    @Test func tempoChangeRescalesTheRun() {
        let engine = fourPartEngine()
        engine.seek(to: 2.5)
        engine.extendPartLoop(to: 2)
        engine.tempo = 120
        #expect(engine.loopedParts == 1...2)
        #expect(engine.loopRange == 1..<3)
    }

    @Test func loopsAcrossTunesInASet() {
        func tune(_ title: String) -> Tune {
            let part = TunePart(measures: [Measure(notes: [
                NoteEvent(pitch: .b, duration: 1, embellishment: nil),
                NoteEvent(pitch: .d, duration: 1, embellishment: nil)
            ])])
            return Tune(title: title, composer: nil, tempo: 60, timeSignature: "2/4", parts: [part, part])
        }
        let engine = PlaybackEngine()
        engine.load(segments: [
            PlaybackSegment(voices: [Voice(id: "a", name: "A", tune: tune("A"))], tempo: 60, displayTempoScaleFactor: 1),
            PlaybackSegment(voices: [Voice(id: "b", name: "B", tune: tune("B"))], tempo: 60, displayTempoScaleFactor: 1)
        ])
        // Last part of the first tune to the first part of the second.
        engine.seek(to: 2.5)
        engine.extendPartLoop(to: 2)
        #expect(engine.loopedParts == 1...2)
        #expect(engine.partTimeline[1].tuneIndex == 0)
        #expect(engine.partTimeline[2].tuneIndex == 1)
        let range = engine.loopRange
        #expect(range?.lowerBound == engine.partTimeline[1].start)
        #expect(range?.upperBound == engine.partTimeline[2].end)
    }
}
