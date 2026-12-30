import Foundation
import Testing
@testable import PipePlayerCore
@testable import PipePlayerMobile

private let pipes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/SoundFonts/FreesoundGHB.sf2")

@MainActor
struct SoundFontTests {
    private func settings(_ defaults: UserDefaults, bundled: URL, folder: URL) -> SoundSettings {
        SoundSettings(
            defaults: defaults, installedPlugins: { [] }, bundledSoundFont: { bundled }, installSoundFont: { $0 },
            findMoved: { SoundFontLibrary.find($0, in: folder, bundled: bundled) }, fallsBackToBundled: true
        )
    }

    private func scratchDefaults() -> UserDefaults { UserDefaults(suiteName: "PipePlayerMobileTests-\(UUID().uuidString)")! }

    /// iOS gives the app new folders with each update.
    @Test func aChosenSoundFontSurvivesAnUpdate() throws {
        let before = try scratchFolder(), after = try scratchFolder()
        for folder in [before, after] {
            for name in ["Mine.sf2", "Pipes.sf2"] { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
        }
        let defaults = scratchDefaults()
        let old = settings(defaults, bundled: before.appendingPathComponent("Pipes.sf2"), folder: before)
        old.source = .soundFont(path: before.appendingPathComponent("Mine.sf2").path)
        try FileManager.default.removeItem(at: before)

        let new = settings(defaults, bundled: after.appendingPathComponent("Pipes.sf2"), folder: after)
        new.validateAtLaunch()
        #expect(new.source == .soundFont(path: after.appendingPathComponent("Mine.sf2").path))
        #expect(new.problem == nil)
    }

    @Test func theBundledSoundPlaysWhenAChosenOneIsGone() throws {
        let folder = try scratchFolder()
        let bundled = folder.appendingPathComponent("Pipes.sf2")
        try Data("pipes".utf8).write(to: bundled)
        let defaults = scratchDefaults()
        settings(defaults, bundled: bundled, folder: folder).source = .soundFont(path: "/gone/Mine.sf2")

        let new = settings(defaults, bundled: bundled, folder: folder)
        new.validateAtLaunch()
        #expect(new.source == .soundFont(path: bundled.path))
        #expect(new.problem?.contains("Mine.sf2") == true)
    }

    @Test func addsOnlyRealSoundFonts() throws {
        let folder = try scratchFolder(), other = try scratchFolder()
        let fake = other.appendingPathComponent("Fake.sf2")
        try Data("not a SoundFont".utf8).write(to: fake)
        #expect(throws: SoundFontLibrary.NotASoundFont.self) { try SoundFontLibrary.add(fake, to: folder) }
        #expect(SoundFontLibrary.all(in: folder).isEmpty)

        let mine = other.appendingPathComponent("Mine.sf2")
        try FileManager.default.copyItem(at: pipes, to: mine)
        let added = try SoundFontLibrary.add(mine, to: folder)
        #expect(SoundFontLibrary.all(in: folder).map(\.lastPathComponent) == ["Mine.sf2"])
        #expect(added.lastPathComponent == "Mine.sf2")
    }

    @Test func removingTheOneInUseGoesBackToThePipes() throws {
        let folder = try scratchFolder(), app = try scratchFolder()
        let bundled = app.appendingPathComponent("Pipes.sf2")
        for url in [bundled, folder.appendingPathComponent("Mine.sf2")] { try FileManager.default.copyItem(at: pipes, to: url) }
        let settings = settings(scratchDefaults(), bundled: bundled, folder: folder)
        let mine = try #require(SoundFontLibrary.all(in: folder).first)
        settings.source = .soundFont(path: mine.path)

        try settings.removeSoundFont(at: mine)

        #expect(settings.source == .soundFont(path: bundled.path))
        #expect(!settings.recentSoundFonts.contains(mine.path))
        #expect(SoundFontLibrary.all(in: folder).isEmpty)
    }
}
