import Foundation
import Testing
@testable import PipePlayer
@testable import PipePlayerCore

@Suite(.serialized)
@MainActor
struct MacLibraryTests {
    private let root: URL
    private let mac = MacLibrary(usesTrash: false)

    init() throws {
        root = try scratchFolder()
        try writeTune("Reel", to: root.appendingPathComponent("Reels/Reel.abc"))
        try writeTune("Air", to: root.appendingPathComponent("Air.abc"))
    }

    private func file(_ path: String) -> URL { root.appendingPathComponent(path) }
    private func start() async {
        let root = root
        await mac.look { root }
    }
    private func tab(_ path: String) -> AppState {
        let state = AppState(recents: scratchRecents())
        state.open(url: file(path))
        return state
    }

    // MARK: - Where it is

    @Test func aTestCopyNeverUsesTheRealLibrary() {
        let real = MacLibrary.Place.iCloud
        #expect(MacLibrary.place(environment: [:], bundleID: "com.brokosz.pipeplayer", isDebug: false) == real)
        #expect(MacLibrary.place(environment: [:], bundleID: "com.brokosz.pipeplayer", isDebug: true) != real)
        #expect(MacLibrary.place(environment: [:], bundleID: "com.brokosz.pipeplayer.test", isDebug: false) != real)
        #expect(MacLibrary.place(environment: [:], bundleID: nil, isDebug: false) != real)
        #expect(MacLibrary.place(environment: ["PIPEPLAYER_LIBRARY": "/tmp/Tunes"], bundleID: "com.brokosz.pipeplayer", isDebug: false)
            == .folder(URL(fileURLWithPath: "/tmp/Tunes", isDirectory: true)))
    }

    @Test func withoutICloudTheWindowSaysHowToTurnItOn() async {
        await mac.look { nil }
        #expect(mac.library == nil)
        guard case .iCloudOff = mac.status else { Issue.record("\(mac.status)"); return }
        #expect(MacLibrary.iCloudOffAdvice.contains("System Settings"))
        // Turned on since: found without starting the app again.
        await start()
        #expect(mac.library?.items.count == 2)
    }

    // MARK: - Changes

    @Test func everyOpenTabIsToldOfAMove() async throws {
        await start()
        let first = tab("Reels/Reel.abc"), second = tab("Air.abc")
        second.addHarmony(urls: [file("Reels/Reel.abc")])
        mac.rename(file("Reels"), to: "Old")
        #expect(mac.message == nil)
        #expect(first.currentURL?.path == file("Old/Reel.abc").path)
        #expect(second.currentURL?.path == file("Air.abc").path)
        #expect(second.harmonyURLs.map(\.path) == [file("Old/Reel.abc").path])
    }

    @Test func theWindowStaysInAFolderThatsRenamedAndLeavesOneThatsDeleted() async {
        await start()
        mac.shown = .folder(file("Reels"))
        mac.rename(file("Reels"), to: "Old")
        #expect(mac.shown == .folder(file("Old")))
        mac.delete([file("Old")])
        #expect(mac.shown == .all)
    }

    @Test func deletingClosesTheTabsUsingIt() async throws {
        await start()
        let set = try #require(mac.newSet())
        let open = AppState(recents: scratchRecents())
        open.open(url: set)
        open.addToSet(urls: [file("Reels/Reel.abc")])
        open.engine.tempo = 77
        let other = tab("Air.abc")
        mac.delete([set])
        #expect(mac.message == nil)
        #expect(open.isEmptyTab && !other.isEmptyTab)
        // Nor does closing it save the set back.
        #expect(!FileManager.default.fileExists(atPath: set.path))
        #expect(FileManager.default.fileExists(atPath: file("Reels/Reel.abc").path))
    }

    @Test func aProblemIsTold() async {
        await start()
        mac.move([file("Reels")], to: file("Reels"))
        #expect(mac.message?.contains("inside itself") == true)
    }

    // MARK: - Bringing things in

    @Test func aDropMovesWhatsInTheLibraryAndCopiesWhatIsnt() async throws {
        await start()
        let outside = try scratchFolder()
        try writeTune("Jig", to: outside.appendingPathComponent("Jig.abc"))
        try writeTune("Polka", to: outside.appendingPathComponent("Tunes/Polka.abc"))
        let dropped = [file("Air.abc"), outside.appendingPathComponent("Jig.abc"), outside.appendingPathComponent("Tunes")]
        await mac.take(dropped, into: file("Reels"))
        #expect(mac.message == nil)
        #expect(mac.library?.items.map(\.url.path).sorted() == ["Reels/Air.abc", "Reels/Jig.abc", "Reels/Reel.abc", "Reels/Tunes/Polka.abc"].map { file($0).path })
        #expect(FileManager.default.fileExists(atPath: outside.appendingPathComponent("Jig.abc").path))
    }

    /// Dropped on the list, not on a folder: nowhere in particular.
    @Test func aDropOnTheListOfEverythingMovesNothing() async {
        await start()
        await mac.take([file("Reels/Reel.abc")], into: nil)
        #expect(mac.library?.items.contains { $0.url.path == file("Reels/Reel.abc").path } == true)
    }

    @Test func oneFileThatCantBeAddedDoesntStopTheRest() async throws {
        await start()
        let outside = try scratchFolder()
        try writeTune("Jig", to: outside.appendingPathComponent("Jig.abc"))
        try "x".write(to: outside.appendingPathComponent("Notes.txt"), atomically: true, encoding: .utf8)
        await mac.take(["Notes.txt", "Jig.abc"].map { outside.appendingPathComponent($0) }, into: nil)
        #expect(mac.message?.contains("Notes.txt") == true)
        #expect(mac.library?.items.contains { $0.name == "Jig" } == true)
    }

    @Test func addingTheOpenTuneCopiesItAndShowsIt() async throws {
        await start()
        let outside = try scratchFolder().appendingPathComponent("Jig.abc")
        try writeTune("Jig", to: outside)
        let state = AppState(recents: scratchRecents())
        state.open(url: outside)
        #expect(mac.canAdd(state))
        await mac.add(state)
        #expect(mac.selection == [file("Jig.abc").path])
        #expect(state.currentURL?.path == outside.path)
    }

    /// Add to Library, with the window opening and looking at the same time.
    @Test func addingWaitsForTheLibraryToBeFound() async throws {
        let outside = try scratchFolder().appendingPathComponent("Jig.abc")
        try writeTune("Jig", to: outside)
        let state = AppState(recents: scratchRecents())
        state.open(url: outside)
        let root = root
        async let looking: Void = mac.look { Thread.sleep(forTimeInterval: 0.2); return root }
        await mac.add(state) { root }
        await looking
        #expect(mac.library?.items.contains { $0.name == "Jig" } == true)
    }

    @Test func addingAnUntitledSetMakesAPackWithItsTunes() async throws {
        await start()
        mac.shown = .folder(file("Reels"))
        let outside = try scratchFolder().appendingPathComponent("Jig.abc")
        try writeTune("Jig", to: outside)
        let state = AppState(recents: scratchRecents())
        state.newSet()
        #expect(!mac.canAdd(state))
        state.addToSet(urls: [outside])
        #expect(mac.canAdd(state))
        await mac.add(state)
        let pack = URL(fileURLWithPath: try #require(mac.selection.first))
        #expect(pack.deletingLastPathComponent().path == file("Reels").path && pack.pathExtension == SetPackage.fileExtension)
        #expect(try SetList.load(from: SetPackage.open(pack, cacheRoot: try scratchFolder())).entries.count == 1)
    }

    @Test func whatsAlreadyInTheLibraryCantBeAdded() async {
        await start()
        #expect(!mac.canAdd(tab("Air.abc")))
        #expect(!mac.canAdd(nil))
    }

    // MARK: - What's listed

    @Test func theListShowsFoldersThenTunesAndSearchLooksEverywhere() async throws {
        await start()
        #expect(mac.rows.map(\.name) == ["Air", "Reel"])
        #expect(mac.rows.map(\.place) == [nil, "Reels"])
        _ = mac.createFolder(named: "Old", in: file("Reels"))
        mac.shown = .folder(file("Reels"))
        #expect(mac.rows.map(\.name) == ["Old", "Reel"])
        #expect(mac.rows.map(\.isFolder) == [true, false])
        mac.search = "air"
        #expect(mac.rows.map(\.name) == ["Air"])
    }

    @Test func theSidebarHoldsFoldersInFolders() async {
        await start()
        _ = mac.createFolder(named: "Old", in: file("Reels"))
        #expect(mac.sidebar.map(\.name) == ["Reels"])
        #expect(mac.sidebar.first?.children?.map(\.name) == ["Old"])
        #expect(mac.sidebar.first?.children?.first?.children == nil)
    }

    @Test func aSearchResultDroppedOnTheResultsStaysPut() async throws {
        await start()
        mac.shown = .folder(file("Reels"))
        mac.search = "Air"
        await mac.take([file("Air.abc")], into: nil)
        #expect(FileManager.default.fileExists(atPath: file("Air.abc").path))
    }
}
