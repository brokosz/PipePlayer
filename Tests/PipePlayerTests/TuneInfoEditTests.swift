import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

/// Editing a single tune's title, type and composer from the header.
@MainActor
struct TuneInfoEditTests {
    private func openTune() throws -> (AppState, URL) {
        let url = try AppStateTests.writeTempTune("Old Name")
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.open(url: url)
        return (state, url)
    }

    @Test func titleTypeAndComposerGoIntoTheFile() throws {
        let (state, url) = try openTune()
        try state.setTuneInfo(.title, to: "New Name")
        try state.setTuneInfo(.type, to: "Reel")
        try state.setTuneInfo(.composer, to: "Trad.")
        #expect(state.tune?.title == "New Name")
        #expect(state.tune?.displayType == "Reel")
        #expect(state.tune?.composer == "Trad.")
        let onDisk = try TuneFileLoader.load(from: url)
        #expect(onDisk.title == "New Name")
        #expect(onDisk.rhythm == .reel)
        #expect(onDisk.composer == "Trad.")
    }

    @Test func clearingTheComposerRemovesIt() throws {
        let (state, url) = try openTune()
        try state.setTuneInfo(.composer, to: "Trad.")
        try state.setTuneInfo(.composer, to: "")
        #expect(try TuneFileLoader.load(from: url).composer == nil)
        #expect(state.tune?.composer == nil)
    }

    @Test func keepsTempoAndHarmony() throws {
        let (state, _) = try openTune()
        state.engine.tempo = 70
        state.addHarmony(urls: [try AppStateTests.writeTempTune("Seconds")])
        try state.setTuneInfo(.title, to: "Renamed")
        #expect(state.engine.tempo == 70)
        #expect(state.voices.count == 2)
    }

    @Test func anUnchangedValueLeavesTheFileAlone() throws {
        let (state, url) = try openTune()
        let before = try Data(contentsOf: url)
        try state.setTuneInfo(.title, to: "Old Name")
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func doesNothingInASet() throws {
        let state = AppState(recents: AppStateTests.scratchRecents())
        let tune = try AppStateTests.writeTempTune("In Set")
        state.makeSet(adding: [tune])
        try state.setTuneInfo(.title, to: "Changed")
        #expect(try TuneFileLoader.load(from: tune).title == "In Set")
    }
}
