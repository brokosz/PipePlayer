import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
struct SetLockTests {
    /// A saved set of one real tune in its own folder.
    private func savedSet() throws -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tune = dir.appendingPathComponent("Reel.bww")
        try FileManager.default.moveItem(at: try AppStateTests.writeTempTune(), to: tune)
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.newSet()
        state.addToSet(urls: [tune])
        let url = dir.appendingPathComponent("MSR.pipeset")
        try state.saveSet(to: url)
        return (state, url)
    }

    @Test func theLockIsSavedInTheFile() throws {
        let (state, url) = try savedSet()
        state.setSetLocked(true)
        #expect(try SetList.load(from: url).isLocked)
        state.setSetLocked(false)
        #expect(try !SetList.load(from: url).isLocked)
    }

    @Test func anOldSetWithoutTheKeyOpensUnlocked() throws {
        let json = #"{"name":"Old","entries":[]}"#
        let set = try JSONDecoder().decode(SetList.self, from: Data(json.utf8))
        #expect(!set.isLocked)
    }

    @Test func anUnlockedSetsFileHasNoLockKey() throws {
        let (_, url) = try savedSet()
        #expect(try !String(contentsOf: url, encoding: .utf8).contains("isLocked"))
    }

    @Test func lockedRefusesEdits() throws {
        let (state, url) = try savedSet()
        state.setSetLocked(true)
        let before = try Data(contentsOf: url)
        let extra = try AppStateTests.writeTempTune("Extra")
        state.addToSet(urls: [extra])
        #expect(state.errorMessage != nil)
        state.removeFromSet(id: state.setList!.entries[0].id)
        state.moveSetEntries(from: [0], to: 1)
        state.addHarmony(urls: [extra], toEntry: state.setList!.entries[0].id)
        try state.renameSet(to: "Other")
        #expect(state.setList?.entries.count == 1)
        #expect(state.setList?.name == "MSR")
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func lockedTempoPlaysButIsNotSaved() throws {
        let (state, url) = try savedSet()
        state.setSetLocked(true)
        state.engine.tempo = 100
        #expect(state.engine.tempo == 100)
        #expect(try SetList.load(from: url).entries[0].tempo == nil)
    }

    @Test func unlockedEditsWorkAgain() throws {
        let (state, url) = try savedSet()
        state.setSetLocked(true)
        state.setSetLocked(false)
        state.addToSet(urls: [try AppStateTests.writeTempTune("Extra")])
        #expect(try SetList.load(from: url).entries.count == 2)
    }

    @Test func aLockedSetExportsAndOpensLocked() throws {
        let (state, _) = try savedSet()
        state.setSetLocked(true)
        let pack = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pipepack")
        try state.exportSetPackage(to: pack)
        let opened = AppState(recents: AppStateTests.scratchRecents())
        opened.open(url: pack)
        #expect(opened.isSetLocked)
    }
}
