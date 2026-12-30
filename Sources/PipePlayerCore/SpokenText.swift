import Foundation

/// What VoiceOver says for things the window shows by shape and colour.
package enum SpokenText {
    package static func part(_ number: Int, of count: Int, isRepeated: Bool, tune: String? = nil) -> String {
        (["Part \(number) of \(count)"] + (isRepeated ? ["repeated"] : []) + (tune.map { [$0] } ?? []))
            .joined(separator: ", ")
    }

    package static func partState(isCurrent: Bool, isLooping: Bool) -> String {
        ((isCurrent ? ["current"] : []) + (isLooping ? ["looping"] : [])).joined(separator: ", ")
    }

    /// Spelled out: "0:51" is read as a time of day.
    package static func time(_ time: TimeInterval, of duration: TimeInterval) -> String {
        "\(spelledOut(time)) of \(spelledOut(duration))"
    }

    private static func spelledOut(_ time: TimeInterval) -> String {
        let total = Int(time.rounded())
        func count(_ number: Int, _ unit: String) -> String { "\(number) \(unit)\(number == 1 ? "" : "s")" }
        var words: [String] = []
        if total >= 60 { words.append(count(total / 60, "minute")) }
        if total < 60 || total % 60 > 0 { words.append(count(total % 60, "second")) }
        return words.joined(separator: ", ")
    }

    package static func loop(_ mode: LoopMode, isSet: Bool, partCount: Int) -> String {
        switch mode {
        case .off: return "off"
        case .tune: return isSet ? "set" : "tune"
        case .tuneInSet: return "this tune"
        case .part: return partCount > 1 ? "\(partCount) parts" : "current part"
        }
    }

    package static func setRow(_ number: Int, title: String, harmonies: [String], problem: String?, tempo: Int?, state: String? = nil) -> String {
        var words = ["\(number)", title]
        if !harmonies.isEmpty { words.append("with " + harmonies.joined(separator: " and ")) }
        if let problem { words.append(problem) }
        if let tempo { words.append("\(tempo) beats per minute") }
        if let state { words.append(state) }
        return words.joined(separator: ", ")
    }
}
