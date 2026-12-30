import Foundation
import Testing
@testable import PipePlayerCore

/// Sets in a sandbox, where opening one doesn't open the tunes beside it.
@MainActor
struct SetPermissionTests {
    static let abc = "X:1\nT:Tune\nM:4/4\nL:1/8\nK:HP\nA2 A2 B2 c2|]\n"

    /// A set of two tunes on disk, as the GitHub app would have saved it.
    private func savedSet(in box: PretendSandbox) throws -> URL {
        let url = box.folder.appendingPathComponent("MSR.pipeset")
        var set = SetList(name: "MSR", entries: [])
        for name in ["a.abc", "b.abc"] { set.append(try box.file(name, Self.abc), relativeTo: url) }
        try set.write(to: url)
        box.pick(url)
        return url
    }

    private func state(_ p: FilePermissions, _ box: PretendSandbox) -> AppState {
        AppState(recents: RecentTunes(defaults: box.defaults, permissions: p), permissions: p)
    }

    private func nextTurn() async { await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } } }

    @Test func openingASetAsksOnceForItsFolder() async throws {
        let box = try PretendSandbox()
        let url = try savedSet(in: box)
        let p = box.permissions()
        var asked: [String] = []
        p.askForFolder = { folder, _ in asked.append(folder.lastPathComponent); box.pick(folder); return folder }
        let state = state(p, box)
        state.open(url: url)
        await nextTurn()
        #expect(asked == [box.folder.lastPathComponent])
        #expect(state.segmentTitles.count == 2)
        #expect(state.blockedFiles.isEmpty)

        let again = box.relaunch()
        again.askForFolder = { _, _ in Issue.record("asked again"); return nil }
        box.pick(url)
        let relaunched = self.state(again, box)
        relaunched.open(url: url)
        await nextTurn()
        #expect(relaunched.segmentTitles.count == 2)
    }

    @Test func decliningLeavesTheSetOpenAndSaysWhy() async throws {
        let box = try PretendSandbox()
        let url = try savedSet(in: box)
        let p = box.permissions()
        var asked = 0
        p.askForFolder = { _, _ in asked += 1; return nil }
        let state = state(p, box)
        state.open(url: url)
        await nextTurn()
        #expect(asked == 1)
        #expect(state.isSet)
        #expect(state.blockedFiles.count == 2)
        #expect(Set(state.entryProblems.values) == ["PipePlayer needs permission to open this"])
    }

    @Test func aRestoredTabDoesNotAsk() async throws {
        let box = try PretendSandbox()
        let url = try savedSet(in: box)
        let p = box.permissions()
        p.askForFolder = { _, _ in Issue.record("asked"); return nil }
        let state = state(p, box)
        state.open(url: url, addToRecents: false)
        await nextTurn()
        #expect(state.blockedFiles.count == 2)
    }

    @Test func tunesAddedToASetOpenAfterARelaunch() throws {
        let box = try PretendSandbox()
        let tune = try box.file("Elsewhere/a.abc", Self.abc)
        let url = box.folder.appendingPathComponent("New.pipeset")
        box.pick(tune)
        let first = state(box.permissions(), box)
        first.newSet()
        first.addToSet(urls: [tune])
        try first.saveSet(to: url)

        let p = box.relaunch()
        box.pick(url)
        let state = state(p, box)
        state.open(url: url, addToRecents: false)
        #expect(state.segmentTitles.count == 1)
        #expect(state.blockedFiles.isEmpty)
    }

    @Test func renamingASetNeedsItsFolder() throws {
        let box = try PretendSandbox()
        let url = try savedSet(in: box)
        let p = box.permissions()
        let state = state(p, box)
        state.open(url: url, addToRecents: false)
        p.askForFolder = { _, _ in nil }
        #expect(throws: AppState.RenameError.self) { try state.renameSet(to: "Medley") }
        #expect(FileManager.default.fileExists(atPath: url.path))
        p.askForFolder = { folder, _ in box.pick(folder); return folder }
        try state.renameSet(to: "Medley")
        #expect(state.currentURL?.lastPathComponent == "Medley.pipeset")
    }
}
