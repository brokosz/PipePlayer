import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

struct SetPackageTests {
    static func tmp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// A set in one folder pointing at a tune in another.
    static func makeSet(tuneText: String = "tune") throws -> (SetList, URL) {
        let src = try tmp()
        try FileManager.default.createDirectory(at: src.appendingPathComponent("tunes"), withIntermediateDirectories: true)
        try tuneText.write(to: src.appendingPathComponent("tunes/Reel.bww"), atomically: true, encoding: .utf8)
        let setURL = src.appendingPathComponent("sets/MSR.pipeset")
        var set = SetList(name: "MSR", entries: [])
        set.append(src.appendingPathComponent("tunes/Reel.bww"), relativeTo: setURL)
        set.entries[0].tempo = 86
        return (set, setURL)
    }

    @Test func opensFromTheCacheLeavingNothingBesideThePack() throws {
        let (set, setURL) = try Self.makeSet()
        let out = try Self.tmp()
        let cache = try Self.tmp()
        let pack = out.appendingPathComponent("MSR.pipepack")
        try SetPackage.create(from: set, relativeTo: setURL, at: pack)

        let opened = try SetPackage.open(pack, cacheRoot: cache)
        #expect(opened.resolvingSymlinksInPath().path.hasPrefix(cache.resolvingSymlinksInPath().path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == ["MSR.pipepack"])
        let loaded = try SetList.load(from: opened)
        #expect(loaded.entries[0].tempo == 86)
        let tune = try #require(loaded.url(for: loaded.entries[0], relativeTo: opened))
        #expect(try String(contentsOf: tune, encoding: .utf8) == "tune")
    }

    @Test func savesEditsBackIntoThePack() throws {
        let (set, setURL) = try Self.makeSet()
        let cache = try Self.tmp()
        let pack = try Self.tmp().appendingPathComponent("MSR.pipepack")
        try SetPackage.create(from: set, relativeTo: setURL, at: pack)
        let opened = try SetPackage.open(pack, cacheRoot: cache)

        // Change the tempo and add a tune from outside the pack.
        var edited = try SetList.load(from: opened)
        edited.entries[0].tempo = 120
        let outside = try Self.tmp().appendingPathComponent("Jig.bww")
        try "jig".write(to: outside, atomically: true, encoding: .utf8)
        edited.append(outside, relativeTo: opened)

        let saved = try SetPackage.save(edited, relativeTo: opened, to: pack, cacheRoot: cache)
        #expect(saved.set.entries.map(\.relativePath) == ["Reel.bww", "Jig.bww"])
        // The old unpacked copy is gone; only the new one is left.
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).count == 1)

        // Reopened from scratch, the pack has both edits.
        let reopened = try SetPackage.open(pack, cacheRoot: try Self.tmp())
        let loaded = try SetList.load(from: reopened)
        #expect(loaded.entries[0].tempo == 120)
        let jig = try #require(loaded.url(for: loaded.entries[1], relativeTo: reopened))
        #expect(try String(contentsOf: jig, encoding: .utf8) == "jig")
    }

    @Test func refusesToSaveWithATuneMissing() throws {
        let (set, setURL) = try Self.makeSet()
        let cache = try Self.tmp()
        let pack = try Self.tmp().appendingPathComponent("MSR.pipepack")
        try SetPackage.create(from: set, relativeTo: setURL, at: pack)
        let before = try Data(contentsOf: pack)
        let opened = try SetPackage.open(pack, cacheRoot: cache)
        var edited = try SetList.load(from: opened)
        edited.entries.append(.init(relativePath: "nowhere/Gone.bww"))
        #expect(throws: SetPackage.PackageError.self) {
            try SetPackage.save(edited, relativeTo: opened, to: pack, cacheRoot: cache)
        }
        #expect(try Data(contentsOf: pack) == before)
    }

    @Test func aZipWithoutASetIsRefused() throws {
        let src = try Self.tmp()
        try "x".write(to: src.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let pack = try Self.tmp().appendingPathComponent("Junk.pipepack")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", src.path, pack.path]
        try p.run(); p.waitUntilExit()
        let cache = try Self.tmp()
        #expect(throws: SetPackage.PackageError.self) { try SetPackage.open(pack, cacheRoot: cache) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty)
    }
}

/// A pack opened in a tab: edits and renames go back into the pack.
@MainActor
struct PackTabTests {
    private func openPack() throws -> (AppState, URL) {
        let (set, setURL) = try SetPackageTests.makeSet()
        // A real tune, so the set loads and plays.
        let tune = try AppStateTests.writeTempTune()
        try FileManager.default.removeItem(at: setURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tunes/Reel.bww"))
        try FileManager.default.copyItem(at: tune, to: setURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tunes/Reel.bww"))
        let pack = try SetPackageTests.tmp().appendingPathComponent("MSR.pipepack")
        try SetPackage.create(from: set, relativeTo: setURL, at: pack)
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.open(url: pack)
        return (state, pack)
    }

    @Test func opensAsThePackItself() throws {
        let (state, pack) = try openPack()
        #expect(state.isPack)
        #expect(state.currentURL?.path == pack.path)
        #expect(state.entryProblems.isEmpty)
        #expect(state.recents.urls.first?.lastPathComponent == "MSR.pipepack")
        #expect(try FileManager.default.contentsOfDirectory(atPath: pack.deletingLastPathComponent().path) == ["MSR.pipepack"])
    }

    @Test func addingATuneSavesItIntoThePack() throws {
        let (state, pack) = try openPack()
        let extra = try AppStateTests.writeTempTune("Extra")
        state.addToSet(urls: [extra])
        #expect(state.errorMessage == nil)
        let reopened = try SetList.load(from: try SetPackage.open(pack, cacheRoot: try SetPackageTests.tmp()))
        #expect(reopened.entries.count == 2)
    }

    @Test func renamingRenamesThePack() throws {
        let (state, pack) = try openPack()
        try state.renameSet(to: "Competition")
        let renamed = pack.deletingLastPathComponent().appendingPathComponent("Competition.pipepack")
        #expect(state.currentURL?.lastPathComponent == "Competition.pipepack")
        #expect(try FileManager.default.contentsOfDirectory(atPath: pack.deletingLastPathComponent().path) == ["Competition.pipepack"])
        let reopened = try SetList.load(from: try SetPackage.open(renamed, cacheRoot: try SetPackageTests.tmp()))
        #expect(reopened.name == "Competition")
    }

    @Test func aTempoChangeIsSavedIntoThePackOnFlush() throws {
        let (state, pack) = try openPack()
        state.engine.tempo = 100
        state.flushPendingSave()
        let reopened = try SetList.load(from: try SetPackage.open(pack, cacheRoot: try SetPackageTests.tmp()))
        #expect(reopened.entries[0].tempo == 100)
    }
}
