import Foundation

/// A time signature, and what it says about the beat.
///
/// All lengths are in quarter notes, like `NoteEvent.duration`. The beat is
/// the one a piper taps: a dotted note in compound time (6/8, 9/8, 12/8),
/// the bottom number's note otherwise (a half in 2/2, a quarter in 3/4) —
/// not whatever note the file happens to state its tempo in.
package struct Meter: Equatable, Hashable, Codable, Sendable {
    package let count: Int
    package let unit: Int

    /// What an unmarked tune is counted in, like the parsers' own default.
    package static let assumed = Meter(count: 2, unit: 4)

    private init(count: Int, unit: Int) {
        self.count = count
        self.unit = unit
    }

    /// Reads "6/8", "C" (common time) and "C|" or BWW's "C_" (cut time);
    /// nil for anything else, like ABC's "none".
    package init?(_ text: String) {
        switch text {
        case "C": self.init(count: 4, unit: 4)
        case "C|", "C_": self.init(count: 2, unit: 2)
        default:
            let numbers = text.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
            guard numbers.count == 2, let count = numbers[0], let unit = numbers[1], count > 0, unit > 0 else { return nil }
            self.init(count: count, unit: unit)
        }
    }

    package var text: String { "\(count)/\(unit)" }

    private var isCompound: Bool { count > 3 && count.isMultiple(of: 3) }
    private var unitLength: Double { 4 / Double(unit) }

    package var barLength: Double { Double(count) * unitLength }
    package var beatLength: Double { isCompound ? 3 * unitLength : unitLength }
    package var beatsPerBar: Int { isCompound ? count / 3 : count }
}
