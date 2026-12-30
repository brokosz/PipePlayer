import Foundation

/// A single scheduled MIDI note on/off, with an absolute offset in seconds
/// from the start of the tune — or a metronome click, which shares the
/// notes' clock but never goes to an instrument or MIDI Out.
package struct ScheduledMIDIEvent: Equatable {
    package enum Kind: Equatable { case noteOn, noteOff, click(Click) }
    package var time: TimeInterval
    package var kind: Kind
    package var note: UInt8
    package var velocity: UInt8
    /// Assigned per-voice by `PlaybackEngine` after building (defaults to 0
    /// here since `MIDIEventBuilder` itself only ever sees one voice at a
    /// time and has no notion of "which voice is this"). Keeping each voice
    /// on its own channel means two voices landing on the same pitch at
    /// once are independent MIDI events — one voice's note-off can never
    /// suppress or inherit another's velocity for a shared pitch.
    package var channel: UInt8 = 0
}

extension ScheduledMIDIEvent {
    package init(click: TimedClick) {
        self.init(time: click.time, kind: .click(click.click), note: 0, velocity: 0)
    }
}

/// Walks a `Tune` in play order (`PlayOrder`: repeats unrolled, first/second
/// endings picked per pass) and produces one flat, time-sorted list of note on/off events. This flat
/// list is the single source of truth that both the local sampler and the
/// MIDI-out path consume, so they can never drift relative to each other.
package enum MIDIEventBuilder {

    package static let defaultVelocity: UInt8 = 100

    /// - Parameter tempoOverride: beats-per-minute to use instead of the
    ///   tune's own tempo (for the UI's tempo slider); pass nil to use the
    ///   tune's tempo as parsed.
    package static func buildEvents(for tune: Tune, tempoOverride: Double? = nil) -> [ScheduledMIDIEvent] {
        let expanded = PlayOrder.performed(tune).played
        let bpm = tempoOverride ?? expanded.tempo
        let secondsPerBeat = 60.0 / max(bpm, 1)

        var events: [ScheduledMIDIEvent] = []
        var cursor: TimeInterval = 0

        // A tied note is a single continuous sound spanning two or more
        // written notes (BWW's only way to express a dotted rhythm — see
        // BWWParser), so a chain of tied notes gets exactly one note-on and
        // one note-off, not an independent note-on per note in the chain
        // (which would otherwise produce an audible micro-retrigger on
        // essentially every dotted note in the piece).
        var openNotePitch: UInt8?

        func closeOpenNote(at time: TimeInterval) {
            if let pitch = openNotePitch {
                events.append(ScheduledMIDIEvent(time: time, kind: .noteOff, note: pitch, velocity: 0))
                openNotePitch = nil
            }
        }

        for pass in PlayOrder.passes(of: expanded) {
            for measure in pass.measures {
                for note in measure.notes {
                    let durationSeconds = PlayOrder.beats(of: note) * secondsPerBeat
                    if note.isRest {
                        closeOpenNote(at: cursor)
                    } else {
                        let pitch = UInt8(note.pitch.rawValue)
                        if openNotePitch != pitch {
                            // Not a continuation of an open tie (either
                            // nothing was open, or the parser's tie
                            // pitches didn't actually match — defensively
                            // close the stale one and start fresh).
                            closeOpenNote(at: cursor)
                            events.append(ScheduledMIDIEvent(time: cursor, kind: .noteOn, note: pitch, velocity: defaultVelocity))
                            openNotePitch = pitch
                        }
                        if !note.isTiedToNext {
                            closeOpenNote(at: cursor + durationSeconds)
                        }
                    }
                    cursor += durationSeconds
                }
            }
        }
        closeOpenNote(at: cursor) // defensive: close a chain left dangling by a truncated tie at the very end

        return events.sorted { $0.time < $1.time }
    }

    package static func totalDuration(of events: [ScheduledMIDIEvent]) -> TimeInterval {
        events.map(\.time).max() ?? 0
    }
}
