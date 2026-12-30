import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
struct SoundSettingsTests {
    static func scratch() -> UserDefaults {
        let suite = "PipePlayerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func defaultsMatchTodaysSound() {
        let s = SoundSettings(defaults: Self.scratch(), bundledSoundFont: { nil })
        #expect(s.source == .builtIn)
        #expect(s.droneLevel == 0.7)
        #expect(s.harmonyLevel == 0.7)
        #expect(s.volume == 0.8)
    }

    private static let bundled = URL(fileURLWithPath: "/App/Contents/Resources/FreesoundGHB.sf2")
    private static let installed = "/Users/x/Library/SoundFonts/FreesoundGHB.sf2"

    @Test func firstLaunchUsesTheBundledSoundFontFromTheLibrary() {
        var installs: [URL] = []
        let s = SoundSettings(defaults: Self.scratch(), fileExists: { _ in true },
                              bundledSoundFont: { Self.bundled },
                              installSoundFont: { installs.append($0); return URL(fileURLWithPath: Self.installed) })
        #expect(installs == [Self.bundled])
        #expect(s.source == .soundFont(path: Self.installed))
        #expect(s.recentSoundFonts == [Self.installed])
    }

    @Test func bundledDefaultIsNotSavedAsAChoice() {
        // Not choosing anything keeps following whatever the app bundles.
        let d = Self.scratch()
        _ = SoundSettings(defaults: d, fileExists: { _ in true }, bundledSoundFont: { Self.bundled },
                          installSoundFont: { _ in URL(fileURLWithPath: Self.installed) })
        #expect(d.data(forKey: SoundSettings.sourceKey) == nil)
    }

    @Test func failedInstallFallsBackToBuiltIn() {
        struct Nope: Error {}
        let s = SoundSettings(defaults: Self.scratch(), fileExists: { _ in true },
                              bundledSoundFont: { Self.bundled }, installSoundFont: { _ in throw Nope() })
        #expect(s.source == .builtIn)
    }

    @Test func savedChoiceWinsButBundledJoinsRecentsOnce() {
        let d = Self.scratch()
        let a = SoundSettings(defaults: d, fileExists: { _ in true }, bundledSoundFont: { nil })
        a.source = .builtIn
        let opts: (UserDefaults) -> SoundSettings = {
            SoundSettings(defaults: $0, fileExists: { _ in true }, bundledSoundFont: { Self.bundled },
                          installSoundFont: { _ in URL(fileURLWithPath: Self.installed) })
        }
        let b = opts(d)
        #expect(b.source == .builtIn)
        #expect(b.recentSoundFonts == [Self.installed])
        b.clearRecentSoundFonts()
        let c = opts(d)
        #expect(c.recentSoundFonts.isEmpty)
    }

    @Test func settingsPersist() {
        let d = Self.scratch()
        let a = SoundSettings(defaults: d, fileExists: { _ in true })
        a.source = .soundFont(path: "/x/PipeEnsemble.sf2")
        a.droneLevel = 0.4
        a.harmonyLevel = 0.3
        a.volume = 0.5
        let b = SoundSettings(defaults: d, fileExists: { _ in true })
        #expect(b.source == .soundFont(path: "/x/PipeEnsemble.sf2"))
        #expect(b.droneLevel == 0.4)
        #expect(b.harmonyLevel == 0.3)
        #expect(b.volume == 0.5)
    }

    @Test func legacySoundFontPathMigrates() {
        let d = Self.scratch()
        d.set("/x/Old.sf2", forKey: "PipePlayer.customSoundFontPath")
        let s = SoundSettings(defaults: d, fileExists: { _ in true })
        #expect(s.source == .soundFont(path: "/x/Old.sf2"))
        #expect(d.object(forKey: "PipePlayer.customSoundFontPath") == nil)
    }

    @Test func missingPluginFallsBackWithAReason() {
        let d = Self.scratch()
        let gone = PluginID(type: 1, subType: 2, manufacturer: 3, name: "Celtic Sounds")
        SoundSettings(defaults: d, installedPlugins: { [] }).source = .plugin(gone)
        let s = SoundSettings(defaults: d, installedPlugins: { [] })
        s.validateAtLaunch()
        #expect(s.source == .builtIn)
        #expect(s.problem?.contains("Celtic Sounds") == true)
    }

    @Test func installedPluginIsKept() {
        let d = Self.scratch()
        let there = PluginID(type: 1, subType: 2, manufacturer: 3, name: "Celtic Sounds")
        SoundSettings(defaults: d).source = .plugin(there)
        // Same component, display name changed by an update: still a match.
        let s = SoundSettings(defaults: d, installedPlugins: { [PluginID(type: 1, subType: 2, manufacturer: 3, name: "Celtic Sounds 2")] })
        s.validateAtLaunch()
        #expect(s.source == .plugin(there))
        #expect(s.problem == nil)
    }

    @Test func missingSoundFontFallsBackWithAReason() {
        let d = Self.scratch()
        SoundSettings(defaults: d, fileExists: { _ in true }).source = .soundFont(path: "/x/Gone.sf2")
        let s = SoundSettings(defaults: d, fileExists: { _ in false })
        s.validateAtLaunch()
        #expect(s.source == .builtIn)
        #expect(s.problem?.contains("Gone.sf2") == true)
    }

    @Test func choosingASourceClearsTheProblem() {
        let d = Self.scratch()
        SoundSettings(defaults: d, fileExists: { _ in true }).source = .soundFont(path: "/x/Gone.sf2")
        let s = SoundSettings(defaults: d, fileExists: { _ in false })
        s.validateAtLaunch()
        #expect(s.problem != nil)
        s.source = .builtIn
        #expect(s.problem == nil)
    }

    @Test func reopenTabsDefaultsOnAndPersists() {
        let d = Self.scratch()
        let reopen = ReopenTabs(defaults: d)
        #expect(reopen.isEnabled)
        reopen.isEnabled = false
        #expect(d.object(forKey: "NSQuitAlwaysKeepsWindows") as? Bool == false)
        #expect(!ReopenTabs(defaults: d).isEnabled)
        reopen.isEnabled = true
        #expect(d.object(forKey: "NSQuitAlwaysKeepsWindows") as? Bool == true)
    }

    /// A drive that isn't mounted at launch shouldn't cost the choice.
    @Test func launchFallbackKeepsTheSavedSource() {
        let d = Self.scratch()
        SoundSettings(defaults: d, fileExists: { _ in true }).source = .soundFont(path: "/Volumes/Pipes/Ensemble.sf2")
        let offline = SoundSettings(defaults: d, fileExists: { _ in false })
        offline.validateAtLaunch()
        #expect(offline.source == .builtIn)
        let back = SoundSettings(defaults: d, fileExists: { _ in true })
        back.validateAtLaunch()
        #expect(back.source == .soundFont(path: "/Volumes/Pipes/Ensemble.sf2"))
    }

    @Test func reportedProblemShows() {
        let s = SoundSettings(defaults: Self.scratch())
        s.reportProblem("Couldn't load X")
        #expect(s.problem == "Couldn't load X")
    }
}
