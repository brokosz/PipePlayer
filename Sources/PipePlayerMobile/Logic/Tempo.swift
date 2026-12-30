import Foundation

/// The tempos the app offers, the same as the Mac's.
package enum TempoRange {
    package static let range = 20...248

    package static func clamp(_ tempo: Int) -> Int {
        min(range.upperBound, max(range.lowerBound, tempo))
    }

    /// A typed tempo, or nil when it isn't a number.
    package static func parse(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces)).map(clamp)
    }
}

/// How fast − and + repeat while held.
package enum HoldRepeat {
    package static func interval(afterStep step: Int) -> TimeInterval {
        step <= 1 ? 0.4 : step < 12 ? 0.12 : 0.05
    }
}
