import Foundation
import Testing
@testable import PipePlayerCore

/// Something open here is moved or renamed in the library.
@Suite(.serialized)
@MainActor
struct MovedFileTests {
    private let root: URL
    private let library: Library
    private let recents = scratchRecents()
    private let state: AppState

    init() throws {
        root = try scratchFolder()
        try writeTune("Reel", to: root.appendingPathComponent("Reels/Reel.abc"))
        try writeTune("Seconds", to: root.appendingPathComponent("Reels/Seconds.abc"))
        library = Library(root: root)
        state = AppState(recents: recents)
        let state = state
        library.onWillMove = { if state.isUsing($0) { state.flushPendingSave() } }
        library.onMove = { state.fileMoved(from: $0, to: $1) }
    }

    private func file(_ path: String) -> URL { root.appendingPathComponent(path) }

    private func openSet(locked: Bool = false) throws -> URL {
        var set = SetList(name: "MSR", entries: [])
        set.append(file("Reels/Reel.abc"), relativeTo: nil)
        set.append(file("Reels/Seconds.abc"), relativeTo: nil)
        set.isLocked = locked
        let url = try Library.createSet(set, relativeTo: nil, in: root)
        state.open(url: url)
        return url
    }

    @Test func aPlayingTuneKeepsPlayingWhenItsFolderIsRenamed() throws {
        state.open(url: file("Reels/Reel.abc"))
        state.engine.play()
        defer { state.engine.stop() }
        state.engine.seek(to: 3)
        try library.rename(file("Reels"), to: "Strathspeys")
        #expect(state.currentURL?.path == file("Strathspeys/Reel.abc").path)
        #expect(state.engine.state == .playing)
        #expect(state.engine.currentTime >= 3)
    }

    /// How a tab restored from a bookmark, or Open Recent, may have it.
    @Test func aFileSpelledWithPrivateFollowsToo() throws {
        let spelled = URL(fileURLWithPath: "/private" + file("Reels/Reel.abc").path)
        try #require(root.path.hasPrefix("/var/"))
        state.open(url: spelled)
        try library.move([file("Reels/Reel.abc")], to: library.createFolder(named: "Slow", in: file("Reels")))
        #expect(state.currentURL?.path == file("Reels/Slow/Reel.abc").path)
        try library.rename(file("Reels"), to: "Old")
        #expect(state.currentURL?.path == file("Old/Slow/Reel.abc").path)
        #expect(recents.urls.map(\.lastPathComponent) == ["Reel.abc"])
    }

    @Test func aFileSomewhereElseIsLeftAlone() throws {
        state.open(url: file("Reels/Reel.abc"))
        // Not inside "Reels", though its path starts the same.
        state.fileMoved(from: file("Reel"), to: file("Jigs"))
        #expect(state.currentURL?.path == file("Reels/Reel.abc").path)
        #expect(state.isUsing(file("Reels")) && !state.isUsing(file("Reel")))
    }

    @Test func aChangeAfterAMoveIsSavedInTheNewPlace() throws {
        let old = try openSet()
        let moved = try library.move([old], to: file("Reels"))[0]
        state.engine.tempo = 81
        state.flushPendingSave()
        #expect(state.errorMessage == nil)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        let set = try SetList.load(from: SetPackage.open(moved, cacheRoot: try scratchFolder()))
        #expect(set.entries[0].tempo == 81)
    }

    @Test func anUnsavedChangeIsWrittenBeforeTheMove() throws {
        let old = try openSet()
        state.engine.tempo = 83
        let moved = try library.move([old], to: file("Reels"))[0]
        let set = try SetList.load(from: SetPackage.open(moved, cacheRoot: try scratchFolder()))
        #expect(set.entries[0].tempo == 83)
        #expect(state.errorMessage == nil)
    }

    @Test func aRenamedOpenSetShowsItsNewName() throws {
        let old = try openSet()
        try library.rename(old, to: "Medley")
        #expect(state.setList?.name == "Medley")
        state.engine.tempo = 84
        state.flushPendingSave()
        #expect(state.errorMessage == nil)
        #expect(library.items.contains { $0.name == "Medley" })
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func aRenamedLooseSetShowsItsNewName() throws {
        let url = file("Reels/Loose.pipeset")
        var set = SetList(name: "Loose", entries: [])
        set.append(file("Reels/Reel.abc"), relativeTo: url)
        try set.write(to: url)
        library.refresh()
        state.open(url: url)
        let new = try library.rename(url, to: "Tight")
        #expect(state.setList?.name == "Tight")
        #expect(try SetList.load(from: new).name == "Tight")
        state.checkForOutsideChanges()
        #expect(state.errorMessage == nil)
    }

    @Test func anOpenLooseSetBecomesThePackAndKeepsItsPlace() throws {
        let url = file("Loose.pipeset")
        var set = SetList(name: "Loose", entries: [])
        set.append(file("Reels/Reel.abc"), relativeTo: url)
        set.append(file("Reels/Seconds.abc"), relativeTo: url)
        try set.write(to: url)
        library.refresh()
        state.open(url: url)
        let place = state.engine.segmentStarts[1] + 1
        state.engine.seek(to: place)
        let pack = try library.move([url], to: file("Reels"))[0]
        #expect(state.isPack && state.currentURL?.path == pack.path)
        #expect(state.segmentTitles == ["Reel", "Seconds"])
        #expect(abs(state.engine.currentTime - place) < 0.01)
        state.engine.tempo = 85
        state.flushPendingSave()
        #expect(state.errorMessage == nil)
    }

    @Test func harmoniesAndOpenRecentFollow() throws {
        state.open(url: file("Reels/Seconds.abc"))
        state.open(url: file("Reels/Reel.abc"))
        state.addHarmony(urls: [file("Reels/Seconds.abc")])
        try library.rename(file("Reels"), to: "Old")
        #expect(state.harmonyURLs.map(\.path) == [file("Old/Seconds.abc").path])
        #expect(recents.urls.map(\.path) == [file("Old/Reel.abc").path, file("Old/Seconds.abc").path])
    }

    @Test func aMoveDoesNotAddToOpenRecent() throws {
        try library.rename(file("Reels"), to: "Old")
        #expect(recents.urls.isEmpty)
    }

    @Test func rememberedTempoAndHarmoniesFollow() throws {
        let memory = TuneMemory(root: root, defaults: UserDefaults(suiteName: "TuneMemory-\(UUID().uuidString)")!)
        state.open(url: file("Reels/Reel.abc"))
        state.addHarmony(urls: [file("Reels/Seconds.abc")])
        state.engine.tempo = 72
        memory.remember(state)
        try library.rename(file("Reels"), to: "Old")
        memory.moved(from: file("Reels"), to: file("Old"))
        let again = AppState(recents: scratchRecents())
        again.open(url: file("Old/Reel.abc"))
        memory.restore(again)
        #expect(again.engine.tempo == 72)
        #expect(again.harmonyURLs.map(\.lastPathComponent) == ["Seconds.abc"])
    }

    // MARK: - Moved by something else: Finder, or another device

    @Test func anOpenSetIsSavedWhereItsFolderWent() throws {
        try writeTune("Air", to: file("Sets/Air.abc"))
        var set = SetList(name: "MSR", entries: [])
        set.append(file("Reels/Reel.abc"), relativeTo: nil)
        state.open(url: try Library.createSet(set, relativeTo: nil, in: file("Sets")))
        try FileManager.default.moveItem(at: file("Sets"), to: file("Competition"))
        state.engine.tempo = 91
        state.flushPendingSave()
        #expect(state.errorMessage == nil)
        #expect(state.currentURL?.path == file("Competition/MSR.pipepack").path)
        #expect(!FileManager.default.fileExists(atPath: file("Sets").path))
        let again = AppState(recents: scratchRecents())
        again.open(url: file("Competition/MSR.pipepack"))
        #expect(again.setList?.entries.first?.tempo == 91)
    }

    @Test func anOpenSetIsSavedAgainWhenItsFolderIsDeleted() throws {
        var set = SetList(name: "MSR", entries: [])
        set.append(file("Reels/Reel.abc"), relativeTo: nil)
        try FileManager.default.createDirectory(at: file("Sets"), withIntermediateDirectories: true)
        state.open(url: try Library.createSet(set, relativeTo: nil, in: file("Sets")))
        try FileManager.default.removeItem(at: file("Sets"))
        state.engine.tempo = 91
        state.flushPendingSave()
        #expect(state.errorMessage?.contains("saved again here") == true)
        #expect(FileManager.default.fileExists(atPath: file("Sets/MSR.pipepack").path))
    }

    @Test func aSetInTheTrashIsNotSavedThere() throws {
        let url = try openSet()
        try FileManager.default.createDirectory(at: file(".Trash"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: file(".Trash/MSR.pipepack"))
        state.engine.tempo = 91
        state.flushPendingSave()
        #expect(state.currentURL?.path == url.path)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}
