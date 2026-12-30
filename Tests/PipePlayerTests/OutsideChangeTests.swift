import Foundation
import Testing
@testable import PipePlayerCore

/// A set open here and changed by something else: another device, by way of
/// iCloud Drive or Dropbox, or another tab.
@MainActor
struct OutsideChangeTests {
    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func tune(_ title: String) throws -> URL {
        let url = try folder().appendingPathComponent("\(title).abc")
        try "X:1\nT:\(title)\nM:4/4\nL:1/4\nQ:1/4=60\nK:HP\n|:ABcd|efga:|\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A pack of two tunes, open here.
    private static func open(_ ext: String = "pipepack") throws -> (state: AppState, url: URL) {
        let url = try folder().appendingPathComponent("MSR.\(ext)")
        var set = SetList(name: "MSR", entries: [])
        for title in ["Alpha", "Beta"] { set.append(try tune(title), relativeTo: ext == "pipepack" ? nil : url) }
        if ext == "pipepack" {
            try SetPackage.create(from: set, relativeTo: nil, at: url)
        } else {
            try set.write(to: url)
        }
        return (opened(url), url)
    }

    private static func opened(_ url: URL) -> AppState {
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.open(url: url)
        return state
    }

    /// Does what the other device would: opens the file and adds a tune.
    private static func addElsewhere(_ title: String, to url: URL) throws {
        let other = opened(url)
        other.addToSet(urls: [try tune(title)])
        #expect(other.errorMessage == nil)
    }

    private static func files(beside url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).sorted()
    }

    @Test(arguments: ["pipepack", "pipeset"])
    func outsideChangeReloadsAndKeepsThePlace(ext: String) throws {
        let (state, url) = try Self.open(ext)
        let place = state.engine.segmentStarts[1] + 2
        state.engine.seek(to: place)
        try Self.addElsewhere("Gamma", to: url)
        state.checkForOutsideChanges()
        #expect(state.segmentTitles == ["Alpha", "Beta", "Gamma"])
        #expect(abs(state.engine.currentTime - place) < 0.01)
        #expect(state.errorMessage == nil)
    }

    @Test func outsideChangeWaitsWhilePlaying() async throws {
        let (state, url) = try Self.open()
        state.engine.play()
        try Self.addElsewhere("Gamma", to: url)
        state.checkForOutsideChanges()
        #expect(state.segmentTitles == ["Alpha", "Beta"])
        #expect(state.engine.state == .playing)
        state.engine.pause()
        for _ in 0..<50 where state.segmentTitles.count < 3 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(state.segmentTitles == ["Alpha", "Beta", "Gamma"])
    }

    @Test(arguments: ["pipepack", "pipeset"])
    func savingOverAnOutsideChangeKeepsBoth(ext: String) throws {
        let (state, url) = try Self.open(ext)
        try Self.addElsewhere("Gamma", to: url)
        state.addToSet(urls: [try Self.tune("Delta")])
        #expect(try Self.files(beside: url) == ["MSR (from Mac).\(ext)", "MSR.\(ext)"])
        #expect(Self.opened(url).segmentTitles == ["Alpha", "Beta", "Gamma"])
        #expect(state.segmentTitles == ["Alpha", "Beta", "Delta"])
        #expect(state.setList?.name == "MSR (from Mac)")
        #expect(state.errorMessage?.contains("MSR (from Mac)") == true)
        // It's the second set from here on.
        let copy = try #require(state.currentURL)
        #expect(copy.lastPathComponent == "MSR (from Mac).\(ext)")
        state.addToSet(urls: [try Self.tune("Epsilon")])
        #expect(Self.opened(copy).segmentTitles == ["Alpha", "Beta", "Delta", "Epsilon"])
        #expect(try Self.files(beside: url).count == 2)
    }

    @Test func ourOwnSaveIsNotAnOutsideChange() throws {
        let (state, url) = try Self.open()
        state.addToSet(urls: [try Self.tune("Gamma")])
        state.checkForOutsideChanges()
        state.addToSet(urls: [try Self.tune("Delta")])
        try state.renameSet(to: "Medley")
        state.addToSet(urls: [try Self.tune("Epsilon")])
        #expect(try Self.files(beside: url) == ["Medley.pipepack"])
        #expect(state.errorMessage == nil)
    }

    @Test func aSecondClashGetsItsOwnName() throws {
        let (state, url) = try Self.open()
        let another = Self.opened(url)
        try Self.addElsewhere("Gamma", to: url)
        state.addToSet(urls: [try Self.tune("Delta")])
        another.addToSet(urls: [try Self.tune("Epsilon")])
        #expect(try Self.files(beside: url) == ["MSR (from Mac) 2.pipepack", "MSR (from Mac).pipepack", "MSR.pipepack"])
    }

    /// A tempo still waiting to be saved is an edit too.
    @Test func aTempoNotYetSavedIsKept() throws {
        let (state, url) = try Self.open()
        state.engine.tempo = 77
        try Self.addElsewhere("Gamma", to: url)
        state.checkForOutsideChanges()
        #expect(try Self.files(beside: url).count == 2)
        #expect(state.setList?.entries.first?.tempo == 77)
    }

    @Test func aLockedSetStillReloads() throws {
        let (state, url) = try Self.open()
        state.setSetLocked(true)
        let other = Self.opened(url)
        other.setSetLocked(false)
        other.addToSet(urls: [try Self.tune("Gamma")])
        state.checkForOutsideChanges()
        #expect(!state.isSetLocked)
        #expect(state.segmentTitles.count == 3)
    }

    @Test func aDeletedFileIsNotRecreatedSilently() throws {
        let (state, url) = try Self.open()
        try FileManager.default.removeItem(at: url)
        state.checkForOutsideChanges()
        #expect(try Self.files(beside: url).isEmpty)
        #expect(state.segmentTitles.count == 2)
        state.addToSet(urls: [try Self.tune("Gamma")])
        #expect(try Self.files(beside: url) == ["MSR.pipepack"])
        #expect(state.errorMessage?.contains("deleted") == true)
    }

    /// iCloud's own losing version of a clash.
    @Test func aConflictingVersionBecomesASecondSet() throws {
        let (_, url) = try Self.open()
        let losing = try Self.folder().appendingPathComponent("version")
        try FileManager.default.copyItem(at: url, to: losing)
        let kept = try SetConflict.keepVersion(at: losing, of: url, from: "Brad’s iPhone")
        #expect(kept.lastPathComponent == "MSR (from Brad’s iPhone).pipepack")
        #expect(Self.opened(kept).setList?.name == "MSR (from Brad’s iPhone)")
        #expect(Self.opened(kept).segmentTitles == ["Alpha", "Beta"])
    }
}
