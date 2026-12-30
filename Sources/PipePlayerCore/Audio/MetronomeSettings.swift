import Foundation

/// What clicks between the beats.
package enum Subdivision: String, CaseIterable, Codable, Sendable {
    case beat, halves, triplets, quarters

    package func includes(_ place: Click.Place) -> Bool {
        switch self {
        case .beat: return place == .beat
        case .halves: return place == .beat || place == .half
        case .triplets: return place == .beat || place == .third || place == .twoThirds
        case .quarters: return place == .beat || place == .quarter || place == .half || place == .threeQuarters
        }
    }
}

package enum AccentMode: String, CaseIterable, Codable, Sendable {
    case firstBeat, allEqual, strongWeak, custom
}

/// One beat of a custom pattern.
package enum BeatAccent: String, Codable, Sendable {
    case off, normal, accent
}

package enum ClickSound: CaseIterable, Sendable {
    case strong, medium, weak, subdivision
}

/// What the metronome sounds like.
package enum ClickVoice: String, CaseIterable, Sendable {
    /// The bundled sample.
    case click
    /// A short tone made by the app.
    case beep
}

/// Bars of clicks before the tune.
package enum CountIn: Int, CaseIterable, Codable, Sendable {
    case off = 0, oneBar = 1, twoBars = 2

    /// Shown on the metronome button: a count-in plays with the metronome
    /// off, so a button that only looked off would be misleading.
    package var badge: String? { self == .off ? nil : "\(rawValue)" }

    /// The metronome button's tooltip.
    package func help(isMetronomeOn: Bool) -> String {
        guard self != .off else {
            return "Metronome — clicks along on the tune's beat. Not included in exports or MIDI Out."
        }
        return "Metronome \(isMetronomeOn ? "on" : "off"), with a \(rawValue)-bar count-in before the tune or set starts"
    }
}

/// Which of the grid's clicks sound, and how.
package struct ClickPattern: Codable, Equatable, Sendable {
    package var subdivision = Subdivision.beat
    package var accents = AccentMode.firstBeat
    /// By beats per bar, so a march's pattern and a reel's can differ. One
    /// that hasn't been set is an accent on the first beat.
    package var custom: [Int: [BeatAccent]] = [:]

    /// Nil when `click` is silent.
    package func sound(for click: Click) -> ClickSound? {
        // Every beat is always counted in: a pattern with some off is hard to
        // come in on.
        if click.isCountIn, click.place == .beat { return click.beat == 1 ? .strong : .weak }
        guard subdivision.includes(click.place) else { return nil }
        // Equal means every click, not only the beats.
        guard click.place == .beat else { return accents == .allEqual ? .weak : .subdivision }
        let sounds = beatSounds(for: click.meter)
        return sounds.indices.contains(click.beat - 1) ? sounds[click.beat - 1] : .weak
    }

    /// Every beat of a bar of `meter`, in order.
    package func beatSounds(for meter: Meter) -> [ClickSound?] {
        let count = meter.beatsPerBar
        switch accents {
        case .allEqual:
            return Array(repeating: .weak, count: count)
        case .strongWeak where meter.count == 4 && count == 4:
            return [.strong, .weak, .medium, .weak]
        case .firstBeat, .strongWeak:
            return (0..<count).map { $0 == 0 ? .strong : .weak }
        case .custom:
            guard let accents = custom[count], accents.count == count else {
                return (0..<count).map { $0 == 0 ? .strong : .weak }
            }
            return accents.map {
                switch $0 {
                case .off: return nil
                case .normal: return .weak
                case .accent: return .strong
                }
            }
        }
    }

    /// Moves `beat` (from 1) on: normal, accent, off. From another mode, the
    /// pattern it was showing becomes the custom one first.
    package mutating func tapBeat(_ beat: Int, in meter: Meter) {
        guard (1...meter.beatsPerBar).contains(beat) else { return }
        var beats = beatSounds(for: meter).map { sound -> BeatAccent in
            switch sound {
            case nil: return .off
            case .strong, .medium: return .accent
            case .weak, .subdivision: return .normal
            }
        }
        switch beats[beat - 1] {
        case .normal: beats[beat - 1] = .accent
        case .accent: beats[beat - 1] = .off
        case .off: beats[beat - 1] = .normal
        }
        custom[meter.beatsPerBar] = beats
        accents = .custom
    }
}

/// The metronome popover's settings, shared by every tab and remembered.
/// Whether the metronome is on is each tab's own (`PlaybackEngine`).
@MainActor
package final class MetronomeSettings: ObservableObject {
    package static let shared = MetronomeSettings(defaults: .standard)

    package static let patternKey = "PipePlayer.metronomePattern"
    package static let countInKey = "PipePlayer.metronomeCountIn"
    package static let volumeKey = "PipePlayer.metronomeVolume"
    package static let voiceKey = "PipePlayer.metronomeSound"

    @Published package var pattern: ClickPattern {
        didSet { if let data = try? JSONEncoder().encode(pattern) { defaults.set(data, forKey: Self.patternKey) } }
    }
    @Published package var countIn: CountIn { didSet { defaults.set(countIn.rawValue, forKey: Self.countInKey) } }
    @Published package var volume: Double { didSet { defaults.set(volume, forKey: Self.volumeKey) } }

    @Published package var voice: ClickVoice { didSet { defaults.set(voice.rawValue, forKey: Self.voiceKey) } }

    private let defaults: UserDefaults

    package init(defaults: UserDefaults) {
        self.defaults = defaults
        pattern = defaults.data(forKey: Self.patternKey)
            .flatMap { try? JSONDecoder().decode(ClickPattern.self, from: $0) } ?? ClickPattern()
        countIn = CountIn(rawValue: defaults.integer(forKey: Self.countInKey)) ?? .off
        volume = defaults.object(forKey: Self.volumeKey) as? Double ?? 0.7
        voice = defaults.string(forKey: Self.voiceKey).flatMap(ClickVoice.init) ?? .click
    }
}
