import Foundation

/// What VoiceOver says for things the window shows by shape and colour.
package enum SpokenText {
    // MARK: - The library

    package static func folderRow(_ name: String, itemCount: Int) -> String {
        "\(name), folder, \(itemCount == 0 ? "empty" : itemCount == 1 ? "1 item" : "\(itemCount) items")"
    }

    /// What a folder with no tunes, sets or folders says.
    package static func emptyFolder(otherFileCount count: Int) -> String {
        count == 0 ? "Empty Folder" : count == 1 ? "1 File PipePlayer Can't Open" : "\(count) Files PipePlayer Can't Open"
    }

    /// `itemCount` is nil for a tune or set, and what's in it for a folder.
    package static func deleteQuestion(_ name: String, itemCount: Int?) -> String {
        itemCount == nil ? "Delete “\(name)”?" : "Delete “\(name)” and everything in it?"
    }

    package static func deleteWarning(itemCount: Int?, otherFileCount: Int = 0, isInICloud: Bool, toTrash: Bool = false) -> String {
        let count = itemCount ?? 0
        let others = otherFileCount == 1 ? "1 file" : "\(otherFileCount) files"
        let tunes = count == 1 ? "1 tune or set" : "\(count) tunes and sets"
        let holds: String
        switch (count, otherFileCount) {
        case (0, 0): holds = ""
        case (0, _): holds = "It has \(others) in it PipePlayer can't open. "
        case (_, 0): holds = "It has \(tunes) in it. "
        default: holds = "It has \(tunes) in it, and \(others) PipePlayer can't open. "
        }
        let them = count + otherFileCount > 1 ? "them" : "it"
        let place = isInICloud ? "all your devices" : "this device"
        return holds + (toTrash ? "This moves \(them) to the Trash\(isInICloud ? " and removes \(them) from \(place)" : "")." : "This removes \(them) from \(place).")
    }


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
