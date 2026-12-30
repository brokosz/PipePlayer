import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
struct SoundFontRecentsTests {
    @Test func choosingASoundFontRemembersIt() {
        let d = SoundSettingsTests.scratch()
        let a = SoundSettings(defaults: d, fileExists: { _ in true })
        a.source = .soundFont(path: "/x/A.sf2")
        a.source = .soundFont(path: "/x/B.sf2")
        a.source = .soundFont(path: "/x/A.sf2")
        #expect(a.recentSoundFonts == ["/x/A.sf2", "/x/B.sf2"])
        let b = SoundSettings(defaults: d, fileExists: { _ in true })
        #expect(b.recentSoundFonts == ["/x/A.sf2", "/x/B.sf2"])
    }

    @Test func recentsDropMissingFiles() {
        let d = SoundSettingsTests.scratch()
        let a = SoundSettings(defaults: d, fileExists: { _ in true })
        a.source = .soundFont(path: "/x/Gone.sf2")
        a.source = .soundFont(path: "/x/Here.sf2")
        let b = SoundSettings(defaults: d, fileExists: { $0 == "/x/Here.sf2" })
        #expect(b.recentSoundFonts == ["/x/Here.sf2"])
    }

    @Test func recentsAreCapped() {
        let a = SoundSettings(defaults: SoundSettingsTests.scratch(), fileExists: { _ in true })
        for i in 0..<15 { a.source = .soundFont(path: "/x/\(i).sf2") }
        #expect(a.recentSoundFonts.count == SoundSettings.maxRecentSoundFonts)
        #expect(a.recentSoundFonts.first == "/x/14.sf2")
    }

    @Test func clearingKeepsTheCurrentOne() {
        let a = SoundSettings(defaults: SoundSettingsTests.scratch(), fileExists: { _ in true })
        a.source = .soundFont(path: "/x/A.sf2")
        a.source = .soundFont(path: "/x/B.sf2")
        a.clearRecentSoundFonts()
        #expect(a.recentSoundFonts == ["/x/B.sf2"])
    }
}

@MainActor
struct LastPluginTests {
    @Test func choosingAPluginRemembersItAcrossLaunches() {
        let d = SoundSettingsTests.scratch()
        let id = PluginID(type: 1, subType: 2, manufacturer: 3, name: "Kontakt 8")
        let a = SoundSettings(defaults: d, installedPlugins: { [id] }, fileExists: { _ in true })
        a.source = .plugin(id)
        a.source = .builtIn
        #expect(a.lastPlugin == id)
        let b = SoundSettings(defaults: d, installedPlugins: { [id] }, fileExists: { _ in true })
        #expect(b.lastPlugin == id)
    }
}

struct SoundFontLibraryTests {
    private func dir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func copiesIntoTheLibraryCreatingIt() throws {
        let src = try dir().appendingPathComponent("Pipes.sf2")
        try Data("one".utf8).write(to: src)
        let lib = try dir().appendingPathComponent("SoundFonts")
        let out = try SoundFontLibrary.install(src, into: lib)
        #expect(out.lastPathComponent == "Pipes.sf2")
        #expect(try Data(contentsOf: out) == Data("one".utf8))
        #expect(FileManager.default.fileExists(atPath: src.path))
    }

    @Test func reusesAnIdenticalCopy() throws {
        let src = try dir().appendingPathComponent("Pipes.sf2")
        try Data("one".utf8).write(to: src)
        let lib = try dir()
        let first = try SoundFontLibrary.install(src, into: lib)
        let second = try SoundFontLibrary.install(src, into: lib)
        #expect(first.path == second.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: lib.path).count == 1)
    }

    @Test func numbersADifferentFileOfTheSameName() throws {
        let lib = try dir()
        let a = try dir().appendingPathComponent("Pipes.sf2")
        let b = try dir().appendingPathComponent("Pipes.sf2")
        try Data("one".utf8).write(to: a)
        try Data("two".utf8).write(to: b)
        _ = try SoundFontLibrary.install(a, into: lib)
        let out = try SoundFontLibrary.install(b, into: lib)
        #expect(out.lastPathComponent == "Pipes 2.sf2")
    }

    @Test func leavesAFileAlreadyInTheLibraryWhereItIs() throws {
        let lib = try dir()
        let inside = lib.appendingPathComponent("Pipes.sf2")
        try Data("one".utf8).write(to: inside)
        let out = try SoundFontLibrary.install(inside, into: lib)
        #expect(out.lastPathComponent == "Pipes.sf2")
        #expect(try FileManager.default.contentsOfDirectory(atPath: lib.path).count == 1)
    }
}

struct SandboxedSoundFontTests {
    /// The sandbox shows that a file is there without letting it be read.
    @Test func anUnreadableSoundFontCountsAsMissingInTheSandbox() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sf2")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(SoundFontLibrary.canPlay(url.path, isSandboxed: true))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        #expect(!SoundFontLibrary.canPlay(url.path, isSandboxed: true))
        #expect(SoundFontLibrary.canPlay(url.path, isSandboxed: false))
    }
}
