import Foundation

/// One place a metronome could click: a beat, or a point within one.
package struct Click: Equatable, Sendable {
    package enum Place: CaseIterable, Sendable {
        case beat, half, third, twoThirds, quarter, threeQuarters

        /// How far through the beat, 0..<1.
        package var fraction: Double {
            switch self {
            case .beat: return 0
            case .half: return 1.0 / 2
            case .third: return 1.0 / 3
            case .twoThirds: return 2.0 / 3
            case .quarter: return 1.0 / 4
            case .threeQuarters: return 3.0 / 4
            }
        }
    }

    /// 1 for the downbeat. Past `meter.beatsPerBar` in a bar that's too long.
    package let beat: Int
    /// `.assumed` where the file states none.
    package let meter: Meter
    package let place: Place
    /// Part of the bars counted before the tune, rather than in it.
    package var isCountIn = false
}

package struct TimedClick: Equatable, Sendable {
    package var time: TimeInterval
    package let click: Click
}

/// From `start` on, the tune is in `meter` (nil: the file doesn't say).
package struct MeterSpan: Equatable {
    package var start: TimeInterval
    package let meter: Meter?
}

/// Where the beats fall in a tune as it's played.
///
/// Every subdivision is always in the grid. Which of them sound is decided
/// as each one comes up (`ClickPattern`), so changing the metronome's
/// settings never has to disturb the notes.
///
/// A `Measure` isn't always a bar: parsers cut one where an ending starts
/// mid-bar or a repeat sign falls inside it, and a pickup is only the end of
/// one. So the grid works out the bars from the lengths, in play order.
package enum ClickGrid {

    package static func clicks(for tune: Tune, tempo: Double) -> [TimedClick] {
        let pieces = pieces(of: tune, tempo: tempo)
        var clicks: [TimedClick] = []
        var index = 0
        while index < pieces.count {
            let piece = pieces[index]
            if piece.isShort, !piece.opensTune, let count = barRun(in: pieces, from: index) {
                clicks += bar(pieces[index..<(index + count)])
                index += count
                continue
            }
            if piece.isShort, piece.opensTune || piece.opensPass {
                clicks += pickup(piece)
            } else {
                // A full bar — or a short one nothing completes, which is
                // counted from its start; the next barline starts afresh.
                clicks += bar(pieces[index...index])
            }
            index += 1
        }
        return clicks.sorted { $0.time < $1.time }
    }

    package static func meterSpans(for tune: Tune, tempo: Double) -> [MeterSpan] {
        var spans: [MeterSpan] = []
        for piece in pieces(of: tune, tempo: tempo) where spans.isEmpty || spans.last?.meter != piece.statedMeter {
            spans.append(MeterSpan(start: piece.start, meter: piece.statedMeter))
        }
        return spans
    }

    /// The first measure's length when it's a pickup, in quarter notes; else 0.
    package static func pickup(of tune: Tune) -> Double {
        guard let first = pieces(of: tune, tempo: 60).first, first.isShort else { return 0 }
        return first.length
    }

    package static func firstMeter(of tune: Tune) -> Meter {
        pieces(of: tune, tempo: 60).first?.meter ?? .assumed
    }

    /// The clicks in the `duration` seconds before the tune starts at 0,
    /// counted back from its first downbeat through any pickup.
    ///
    /// Only a count-in's last bar has subdivisions: in two bars, the first
    /// gives the beat and the second how it's divided.
    package static func leadInClicks(for tune: Tune, tempo: Double, duration: TimeInterval, isCountIn: Bool) -> [TimedClick] {
        guard duration > 0 else { return [] }
        let meter = firstMeter(of: tune)
        let pickup = pickup(of: tune)
        let secondsPerQuarter = 60 / max(tempo, 1)
        var clicks: [TimedClick] = []
        var beatsBack = 1
        while true {
            let beatStart = pickup - Double(beatsBack) * meter.beatLength
            guard (beatStart + meter.beatLength) * secondsPerQuarter > -duration + epsilon else { break }
            let beat = meter.beatsPerBar - (beatsBack - 1) % meter.beatsPerBar
            let isSubdivided = !isCountIn || beatsBack <= meter.beatsPerBar
            for place in Click.Place.allCases where place == .beat || isSubdivided {
                let time = (beatStart + place.fraction * meter.beatLength) * secondsPerQuarter
                guard time >= -duration - epsilon, time < -epsilon else { continue }
                clicks.append(TimedClick(time: time, click: Click(beat: beat, meter: meter, place: place, isCountIn: isCountIn)))
            }
            beatsBack += 1
        }
        return clicks.sorted { $0.time < $1.time }
    }

    // MARK: - Measures in play order

    /// How far under a full bar still counts as one: a 64th note, for
    /// transcriptions whose rhythms don't quite add up. In quarter notes.
    private static let tolerance = 1.0 / 16
    private static let epsilon = 1e-9

    /// One measure, one time through.
    private struct Piece {
        let start: TimeInterval
        /// Each note's length on the page and as heard with its ornaments,
        /// which can overrun a very short note.
        let notes: [(written: Double, seconds: TimeInterval)]
        /// Quarter notes on the page, any stretch taken out.
        let length: Double
        let statedMeter: Meter?
        let meter: Meter
        let stretch: Double
        let opensTune: Bool
        let opensPass: Bool

        var isShort: Bool { length < meter.barLength - ClickGrid.tolerance }

        /// When `position` (in quarter notes, like `length`) is heard.
        func time(at position: Double) -> TimeInterval {
            var remaining = position * stretch
            var time = start
            for note in notes {
                if remaining < note.written, note.written > 0 {
                    return time + max(0, remaining) / note.written * note.seconds
                }
                remaining -= note.written
                time += note.seconds
            }
            return time
        }
    }

    private static func pieces(of tune: Tune, tempo: Double) -> [Piece] {
        let secondsPerBeat = 60 / max(tempo, 1)
        let written = PlayOrder.performed(tune).written
        // A tune that never states its meter bar by bar falls back on its
        // overall one; a gap in one that does is a tune of a set with none.
        let statesMeters = written.parts.contains { $0.measures.contains { $0.meter != nil } }
        let fallback = statesMeters ? .assumed : Meter(tune.timeSignature) ?? .assumed

        var pieces: [Piece] = []
        var cursor: TimeInterval = 0
        for pass in PlayOrder.passes(of: written) {
            for (index, measure) in pass.measures.enumerated() {
                var notes: [(written: Double, seconds: TimeInterval)] = []
                // Graces written out as notes count with the one they
                // decorate, so a beat is on the first of them, as it is when
                // the ornament is named.
                var graces: TimeInterval = 0
                for note in measure.notes {
                    let written = PlayOrder.writtenBeats(of: note)
                    let seconds = EmbellishmentExpander.expand(note).reduce(0) { $0 + PlayOrder.beats(of: $1) } * secondsPerBeat
                    if written <= epsilon {
                        graces += seconds
                    } else {
                        notes.append((written, graces + seconds))
                        graces = 0
                    }
                }
                // Any left over decorate the next bar's first note.
                if graces > 0 { notes.append((0, graces)) }
                let writtenBeats = notes.reduce(0) { $0 + $1.written }
                guard writtenBeats > epsilon else {
                    cursor += graces
                    continue
                }
                let stretch = measure.stretch > 0 ? measure.stretch : 1
                let startsTune = index == 0 && pass.number == 1 && written.parts[pass.partIndex].startsTune
                pieces.append(Piece(
                    start: cursor,
                    notes: notes,
                    length: writtenBeats / stretch,
                    statedMeter: measure.meter,
                    meter: measure.meter ?? fallback,
                    stretch: stretch,
                    opensTune: pieces.isEmpty || startsTune,
                    opensPass: index == 0
                ))
                cursor += notes.reduce(0) { $0 + $1.seconds }
            }
        }
        return pieces
    }

    /// How many pieces from `index` on make exactly one bar between them —
    /// a bar split at an ending, or a part's short last bar and the pickup
    /// that completes it. Nil if they don't.
    private static func barRun(in pieces: [Piece], from index: Int) -> Int? {
        let first = pieces[index]
        var total = 0.0
        for (offset, piece) in pieces[index...].enumerated() {
            if offset > 0, piece.opensTune || piece.meter != first.meter || piece.stretch != first.stretch { return nil }
            total += piece.length
            if abs(total - first.meter.barLength) <= tolerance { return offset + 1 }
            if total > first.meter.barLength { return nil }
        }
        return nil
    }

    // MARK: - Placing beats

    /// Beats counted from the start of the bar `pieces` make up.
    private static func bar(_ pieces: ArraySlice<Piece>) -> [TimedClick] {
        guard let meter = pieces.first?.meter else { return [] }
        let length = pieces.reduce(0) { $0 + $1.length }

        func time(at position: Double) -> TimeInterval {
            var remaining = position
            for piece in pieces.dropLast() {
                if remaining < piece.length - epsilon { return piece.time(at: remaining) }
                remaining -= piece.length
            }
            return pieces.last?.time(at: remaining) ?? 0
        }

        var clicks: [TimedClick] = []
        var beat = 0
        while true {
            let start = Double(beat) * meter.beatLength
            // A bar that's a little long is an ornament or a slip, not
            // another beat.
            let needed = beat < meter.beatsPerBar ? tolerance : meter.beatLength / 2 - epsilon
            guard length - start > needed || beat == 0 else { break }
            for place in Click.Place.allCases {
                let position = start + place.fraction * meter.beatLength
                guard place == .beat || length - position > tolerance else { continue }
                clicks.append(TimedClick(time: time(at: position), click: Click(beat: beat + 1, meter: meter, place: place)))
            }
            beat += 1
        }
        return clicks
    }

    /// Beats counted back from the end of `piece`, where the downbeat is.
    private static func pickup(_ piece: Piece) -> [TimedClick] {
        let meter = piece.meter
        var clicks: [TimedClick] = []
        for beatsBack in 1...meter.beatsPerBar {
            let start = piece.length - Double(beatsBack) * meter.beatLength
            for place in Click.Place.allCases {
                let position = start + place.fraction * meter.beatLength
                guard position > -epsilon else { continue }
                clicks.append(TimedClick(
                    time: piece.time(at: max(0, position)),
                    click: Click(beat: meter.beatsPerBar - beatsBack + 1, meter: meter, place: place)
                ))
            }
        }
        return clicks
    }
}
