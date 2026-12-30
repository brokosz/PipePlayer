import Testing
import Foundation
import AVFoundation
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
struct LeadInTests {
    private func note(_ beats: Double) -> NoteEvent {
        NoteEvent(pitch: .lowA, duration: beats, embellishment: nil)
    }

    private func tune(_ timeSignature: String, firstBar: [Double], tempo: Double = 60) -> Tune {
        let full = Measure(notes: [note(1), note(1)])
        return Tune(title: "T", composer: nil, tempo: tempo, timeSignature: timeSignature,
                    parts: [TunePart(measures: [Measure(notes: firstBar.map(note)), full])])
    }

    @Test func twoBeatsWithNoPickup() {
        let t = tune("2/4", firstBar: [1, 1])
        #expect(PlaybackEngine.leadInDuration(for: t, tempo: 60) == 2)
    }

    @Test func lessAnEighthNotePickup() {
        let t = tune("2/4", firstBar: [0.5])
        #expect(PlaybackEngine.leadInDuration(for: t, tempo: 60) == 1.5)
    }

    @Test func compoundTimeBeatsAreDottedQuarters() {
        // 6/8 at 90 quarters a minute: two dotted quarters = 3 quarters = 2s.
        let t = tune("6/8", firstBar: [1.5, 1.5])
        #expect(abs(PlaybackEngine.leadInDuration(for: t, tempo: 90) - 2) < 1e-9)
    }

    /// Whatever the file's tempo counts, the beat is the meter's.
    @Test func aSlowAirCountsDottedQuarters() {
        var air = tune("6/8", firstBar: [1.5, 1.5])
        air.tempoScaleFactor = 1
        air.typeText = "Slow Air"
        #expect(abs(PlaybackEngine.leadInDuration(for: air, tempo: 90) - 2) < 1e-9)
    }

    @Test func aPickupOfTwoBeatsOrMoreLeavesNone() {
        let t = tune("4/4", firstBar: [1, 1, 1])
        #expect(PlaybackEngine.leadInDuration(for: t, tempo: 60) == 0)
        #expect(PlaybackEngine.leadInEvents(duration: 0).isEmpty)
    }

    @Test func theLeadInIsEEndingAsTheTuneStarts() {
        let events = PlaybackEngine.leadInEvents(duration: 1.5)
        #expect(events.map(\.note) == [76, 76])
        #expect(events[0].kind == .noteOn && events[0].time == -1.5)
        #expect(events[1].kind == .noteOff && events[1].time < 0 && events[1].time > -0.01)
    }

    @Test func usesTheFirstTuneOfASetAtItsTempo() {
        let engine = PlaybackEngine()
        engine.load(segments: [
            PlaybackSegment(voices: [Voice(id: "a", name: "A", tune: tune("2/4", firstBar: [0.5]))], tempo: 120, displayTempoScaleFactor: 1),
            PlaybackSegment(voices: [Voice(id: "b", name: "B", tune: tune("2/4", firstBar: [1, 1]))], tempo: 60, displayTempoScaleFactor: 1)
        ])
        #expect(engine.leadInDuration == 0.75)
    }

    @Test func playingFromTheTopStartsBeforeZero() {
        let engine = PlaybackEngine()
        engine.load(voices: [Voice(id: "m", name: "M", tune: tune("2/4", firstBar: [1, 1]))])
        engine.isLeadInEnabled = true
        engine.play()
        #expect(engine.playbackAnchorOffset == -2)
        #expect(engine.currentTime == 0)
        engine.stop()
    }

    @Test func noLeadInFromMidTuneOrWhenOff() {
        let engine = PlaybackEngine()
        engine.load(voices: [Voice(id: "m", name: "M", tune: tune("2/4", firstBar: [1, 1]))])
        engine.play()
        #expect(engine.playbackAnchorOffset == 0)
        engine.stop()
        engine.isLeadInEnabled = true
        engine.seek(to: 1)
        engine.play()
        #expect(engine.playbackAnchorOffset == 1)
        engine.stop()
    }

    @Test func exportsWithTheLeadInInFront() async throws {
        let engine = PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()))
        engine.load(voices: [Voice(id: "m", name: "M", tune: tune("2/4", firstBar: [1, 1], tempo: 240))])
        func export(leadIn: Bool) async throws -> Double {
            engine.isLeadInEnabled = leadIn
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            defer { try? FileManager.default.removeItem(at: url) }
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                engine.exportAudio(to: url, format: .wav) { c.resume(with: $0) }
            }
            let file = try AVAudioFile(forReading: url)
            return Double(file.length) / file.fileFormat.sampleRate
        }
        let plain = try await export(leadIn: false)
        let withLeadIn = try await export(leadIn: true)
        // Two quarters at 240 = 0.5s longer.
        #expect(abs((withLeadIn - plain) - 0.5) < 0.02)
    }

    /// Finished means the file is closed: it was sometimes still being
    /// written, and read as cut short.
    @Test func anExportIsWholeWhenItSaysItIsDone() async throws {
        let engine = PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()))
        engine.load(voices: [Voice(id: "m", name: "M", tune: tune("2/4", firstBar: [1, 1], tempo: 240))])
        for _ in 0..<12 {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let length: Double = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Double, Error>) in
                engine.exportAudio(to: url, format: .wav) { result in
                    c.resume(with: result.flatMap { _ in
                        Result {
                            let file = try AVAudioFile(forReading: url)
                            return Double(file.length) / file.fileFormat.sampleRate
                        }
                    })
                }
            }
            #expect(abs(length - engine.duration) < 0.02)
        }
    }
}
