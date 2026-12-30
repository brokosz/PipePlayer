import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
struct MetronomeSettingsTests {

    private let fourFour = Meter("4/4")!
    private let twoFour = Meter("2/4")!

    private func click(_ beat: Int, _ place: Click.Place = .beat, in meter: Meter, countIn: Bool = false) -> Click {
        Click(beat: beat, meter: meter, place: place, isCountIn: countIn)
    }

    // MARK: - Accents

    @Test func firstBeat() {
        #expect(ClickPattern().beatSounds(for: fourFour) == [.strong, .weak, .weak, .weak])
    }

    @Test func allEqual() {
        #expect(ClickPattern(accents: .allEqual).beatSounds(for: fourFour) == [.weak, .weak, .weak, .weak])
    }

    @Test func allEqualIncludesTheSubdivisions() {
        let pattern = ClickPattern(subdivision: .quarters, accents: .allEqual)
        for place in Click.Place.allCases where Subdivision.quarters.includes(place) {
            #expect(pattern.sound(for: click(1, place, in: twoFour)) == .weak)
        }
    }

    @Test func strongWeak() {
        let pattern = ClickPattern(accents: .strongWeak)
        #expect(pattern.beatSounds(for: fourFour) == [.strong, .weak, .medium, .weak])
        #expect(pattern.beatSounds(for: Meter("6/8")!) == [.strong, .weak])
        #expect(pattern.beatSounds(for: Meter("12/8")!) == [.strong, .weak, .weak, .weak])
    }

    /// One dot in the popover for each beat of the bar, in every mode.
    @Test(arguments: [("2/4", 2), ("2/2", 2), ("C|", 2), ("6/8", 2), ("3/4", 3), ("9/8", 3), ("4/4", 4), ("C", 4), ("12/8", 4), ("5/4", 5)])
    func aSoundForEveryBeat(meter: String, beats: Int) throws {
        let meter = try #require(Meter(meter))
        for mode in AccentMode.allCases {
            #expect(ClickPattern(accents: mode, custom: [2: [.accent, .accent]]).beatSounds(for: meter).count == beats)
        }
    }

    @Test func beatsPastTheBarAreWeak() {
        for mode in AccentMode.allCases {
            let pattern = ClickPattern(accents: mode, custom: [2: [.off, .off]])
            #expect(pattern.sound(for: click(3, in: twoFour)) == .weak)
        }
    }

    // MARK: - Subdivisions

    @Test(arguments: [
        (Subdivision.beat, []),
        (.halves, [Click.Place.half]),
        (.triplets, [.third, .twoThirds]),
        (.quarters, [.half, .quarter, .threeQuarters])
    ])
    func subdivisionsPickTheirPlaces(subdivision: Subdivision, sounding: [Click.Place]) {
        let pattern = ClickPattern(subdivision: subdivision)
        for place in Click.Place.allCases where place != .beat {
            #expect(pattern.sound(for: click(1, place, in: twoFour)) == (sounding.contains(place) ? .subdivision : nil))
        }
        #expect(pattern.sound(for: click(1, in: twoFour)) == .strong)
    }

    // MARK: - Custom

    @Test func tappingCopiesThePatternIntoCustom() {
        var pattern = ClickPattern(accents: .strongWeak)
        pattern.tapBeat(2, in: fourFour)
        #expect(pattern.accents == .custom)
        #expect(pattern.custom[4] == [.accent, .accent, .accent, .normal])
    }

    @Test func tapCycle() {
        var pattern = ClickPattern(accents: .allEqual)
        var seen: [BeatAccent?] = []
        for _ in 0..<3 {
            pattern.tapBeat(1, in: twoFour)
            seen.append(pattern.custom[2]?.first)
        }
        #expect(seen == [.accent, .off, .normal])
    }

    @Test func patternsAreKeptPerBeatCount() {
        var pattern = ClickPattern()
        pattern.tapBeat(2, in: fourFour)
        #expect(pattern.beatSounds(for: fourFour) == [.strong, .strong, .weak, .weak])
        #expect(pattern.beatSounds(for: twoFour) == [.strong, .weak])
    }

    @Test func tappingABeatThatIsNotThereDoesNothing() {
        var pattern = ClickPattern()
        pattern.tapBeat(3, in: twoFour)
        #expect(pattern == ClickPattern())
    }

    @Test func anOffBeatKeepsItsSubdivisions() {
        let pattern = ClickPattern(subdivision: .halves, accents: .custom, custom: [2: [.off, .normal]])
        #expect(pattern.sound(for: click(1, in: twoFour)) == nil)
        #expect(pattern.sound(for: click(1, .half, in: twoFour)) == .subdivision)
    }

    // MARK: - Count-in

    @Test func countInBeatsIgnoreTheAccents() {
        let silent = ClickPattern(accents: .custom, custom: [2: [.off, .off]])
        #expect(silent.sound(for: click(1, in: twoFour, countIn: true)) == .strong)
        #expect(silent.sound(for: click(2, in: twoFour, countIn: true)) == .weak)
        #expect(silent.sound(for: click(1, .half, in: twoFour, countIn: true)) == nil)
    }

    @Test func countInHasTheSubdivisions() {
        let triplets = ClickPattern(subdivision: .triplets)
        #expect(triplets.sound(for: click(1, .third, in: twoFour, countIn: true)) == .subdivision)
        #expect(triplets.sound(for: click(1, .half, in: twoFour, countIn: true)) == nil)
        let equal = ClickPattern(subdivision: .triplets, accents: .allEqual)
        #expect(equal.sound(for: click(1, .third, in: twoFour, countIn: true)) == .weak)
    }

    /// The badge on the metronome button, and what the button's tooltip says.
    @Test func theButtonShowsTheCountIn() {
        #expect(CountIn.off.badge == nil)
        #expect(CountIn.oneBar.badge == "1")
        #expect(CountIn.twoBars.badge == "2")
        #expect(CountIn.oneBar.help(isMetronomeOn: false) == "Metronome off, with a 1-bar count-in before the tune or set starts")
        #expect(CountIn.twoBars.help(isMetronomeOn: true) == "Metronome on, with a 2-bar count-in before the tune or set starts")
        #expect(CountIn.off.help(isMetronomeOn: false) == CountIn.off.help(isMetronomeOn: true))
    }

    // MARK: - Remembered

    @Test func defaults() {
        let settings = MetronomeSettings(defaults: SoundSettingsTests.scratch())
        #expect(settings.pattern == ClickPattern(subdivision: .beat, accents: .firstBeat, custom: [:]))
        #expect(settings.countIn == .off)
        #expect(settings.volume == 0.7)
        #expect(settings.voice == .click)
    }

    @Test func settingsAreRemembered() {
        let defaults = SoundSettingsTests.scratch()
        let settings = MetronomeSettings(defaults: defaults)
        settings.pattern.subdivision = .triplets
        settings.pattern.tapBeat(2, in: fourFour)
        settings.countIn = .twoBars
        settings.volume = 0.3
        settings.voice = .beep
        let restored = MetronomeSettings(defaults: defaults)
        #expect(restored.pattern == settings.pattern)
        #expect(restored.countIn == .twoBars)
        #expect(restored.volume == 0.3)
        #expect(restored.voice == .beep)
    }
}
