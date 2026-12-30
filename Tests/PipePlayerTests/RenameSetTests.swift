import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
struct RenameSetTests {
    /// A tab holding a set saved as `Old.pipeset` in its own folder, with a
    /// tune beside it.
    private func savedSet() throws -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tune = try AppStateTests.writeTempTune()
        let localTune = dir.appendingPathComponent("Reel.bww")
        try FileManager.default.moveItem(at: tune, to: localTune)
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.newSet()
        state.addToSet(urls: [localTune])
        try state.saveSet(to: dir.appendingPathComponent("Old.pipeset"))
        return (state, dir)
    }

    @Test func renamesTheSetAndItsFile() throws {
        let (state, dir) = try savedSet()
        try state.renameSet(to: "2027 MSR")
        let renamed = dir.appendingPathComponent("2027 MSR.pipeset")
        #expect(state.setList?.name == "2027 MSR")
        #expect(state.currentURL?.lastPathComponent == "2027 MSR.pipeset")
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Old.pipeset").path))
        let onDisk = try SetList.load(from: renamed)
        #expect(onDisk.name == "2027 MSR")
        #expect(onDisk.url(for: onDisk.entries[0], relativeTo: renamed)?.lastPathComponent == "Reel.bww")
        #expect(state.recents.urls.first?.lastPathComponent == "2027 MSR.pipeset")
        #expect(state.recents.urls.count == 1)
    }

    /// The window looks the renamed file up again through its bookmark; a
    /// miss there opens the set in a second tab.
    @Test func theTabIsStillFoundByItsRenamedFile() throws {
        let (state, _) = try savedSet()
        try state.renameSet(to: "2027 MSR")
        let current = try #require(state.currentURL)
        var isStale = false
        let resolved = try URL(resolvingBookmarkData: current.bookmarkData(), bookmarkDataIsStale: &isStale)
        #expect(resolved.lastPathComponent == "2027 MSR.pipeset")
        #expect(resolved.isSameFile(as: current))
        #expect(OpenTabs.shared.tab(showing: resolved) === state)
    }

    @Test func renamesAgain() throws {
        let (state, dir) = try savedSet()
        try state.renameSet(to: "A")
        try state.renameSet(to: "B")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["B.pipeset", "Reel.bww"])
    }

    @Test func changesJustTheCase() throws {
        let (state, dir) = try savedSet()
        try state.renameSet(to: "OLD")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains("OLD.pipeset"))
        #expect(state.setList?.name == "OLD")
    }

    @Test func refusesANameAlreadyTaken() throws {
        let (state, dir) = try savedSet()
        try "{}".write(to: dir.appendingPathComponent("Taken.pipeset"), atomically: true, encoding: .utf8)
        #expect(throws: AppState.RenameError.self) { try state.renameSet(to: "Taken") }
        #expect(state.setList?.name == "Old")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Old.pipeset").path))
    }

    @Test func refusesEmptyAndSlashedNames() throws {
        let (state, _) = try savedSet()
        #expect(throws: AppState.RenameError.self) { try state.renameSet(to: "  ") }
        #expect(throws: AppState.RenameError.self) { try state.renameSet(to: "a/b") }
    }

    @Test func anUntitledSetJustTakesTheName() throws {
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.newSet()
        try state.renameSet(to: "Competition")
        #expect(state.setList?.name == "Competition")
        #expect(state.currentURL == nil)
    }
}
