import Foundation
import Testing
@testable import PipePlayer
@testable import PipePlayerCore

@Suite(.serialized)
@MainActor
struct MacLibraryTests {
    private let root: URL
    private let recents = scratchRecents()
    private let defaults = UserDefaults(suiteName: "MacLibraryTests-\(UUID().uuidString)")!
    private let mac: MacLibrary

    init() throws {
        root = try scratchFolder()
        mac = MacLibrary(usesTrash: false, defaults: defaults, recents: recents)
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

    @Test func withoutICloudThePaneSaysHowToTurnItOn() async {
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

    @Test func thePaneStaysInAFolderThatsRenamedAndLeavesOneThatsDeleted() async {
        await start()
        mac.enter(file("Reels"))
        mac.rename(file("Reels"), to: "Old")
        #expect(mac.folderPath == file("Old").path)
        mac.delete([file("Old")])
        #expect(mac.folderPath == nil)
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
    @Test func aDropOnTheTopListMovesNothing() async {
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

    /// Add to Library, with the pane opening and looking at the same time.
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
        mac.enter(file("Reels"))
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

    private var names: [[String]] { mac.groups.map { [$0.title] + $0.rows.map(\.name) } }

    @Test func theListIsOneFolderAndSearchLooksEverywhere() async throws {
        await start()
        #expect(names == [["Folders", "Reels"], ["Tunes and Sets", "Air"]])
        _ = mac.createFolder(named: "Old", in: file("Reels"))
        mac.enter(file("Reels"))
        #expect(names == [["Folders", "Old"], ["Tunes and Sets", "Reel"]])
        mac.search = "air"
        #expect(names == [["", "Air"]])
        mac.search = "polka"
        #expect(mac.groups.isEmpty)
    }

    @Test func backGoesUpAFolderAndSelectsTheOneLeft() async {
        await start()
        _ = mac.createFolder(named: "Old", in: file("Reels"))
        #expect(mac.parentFolder == nil)
        mac.enter(file("Reels/Old"))
        mac.goBack()
        #expect(mac.folderPath == file("Reels").path && mac.selection == [file("Reels/Old").path])
        mac.goBack()
        #expect(mac.folderPath == nil && mac.selection == [file("Reels").path])
        mac.goBack()
        #expect(mac.folderPath == nil)
    }

    /// The same tune twice in one list: each its own row, one file.
    @Test func recentIsAtTheTopOnlyAndItsRowsAreTheirOwn() async throws {
        for name in ["B", "C", "D", "E"] { try writeTune(name, to: file("\(name).abc")) }
        await start()
        recents.add(file("Reels/Reel.abc"))
        recents.add(file("Air.abc"))
        #expect(names.first == ["Recent", "Air", "Reel"])
        let all = mac.groups.flatMap(\.rows)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(mac.rows(Set(all.filter { $0.name == "Air" }.map(\.id))).count == 1)
        mac.selection = [mac.groups[0].rows[0].id]
        mac.rename(file("Air.abc"), to: "Lament")
        await mac.library?.titlesRead()
        #expect(mac.rows(mac.selection).map(\.name) == ["Lament"])
        mac.enter(file("Reels"))
        #expect(names.first == ["Tunes and Sets", "Reel"])
    }

    @Test func thePaneIsClosedAtFirstThenAsItWasLeft() {
        #expect(!mac.isShown)
        mac.isShown = true
        #expect(MacLibrary(usesTrash: false, defaults: defaults).isShown)
    }

    // MARK: - Opening

    @Test func aTuneOpensInPlaceOfTheOneInTheTab() async {
        await start()
        let tab = tab("Air.abc")
        tab.engine.tempo = 77
        var newTabs = 0
        mac.open(file("Reels/Reel.abc"), in: tab) { newTabs += 1 }
        #expect(tab.tune?.title == "Reel" && tab.engine.tempo == 60)
        // And back, as it was left.
        mac.open(file("Air.abc"), in: tab) { newTabs += 1 }
        #expect(tab.tune?.title == "Air" && tab.engine.tempo == 77)
        #expect(newTabs == 0)
    }

    @Test func aTuneOpenInAnotherTabIsntOpenedTwice() async {
        await start()
        let first = tab("Air.abc"), second = tab("Reels/Reel.abc")
        mac.open(file("Reels/Reel.abc"), in: first) { Issue.record("new tab") }
        #expect(first.tune?.title == "Air" && second.tune?.title == "Reel")
    }

    @Test func anUnsavedSetIsntReplacedButAnEmptyOneIs() async {
        await start()
        let tab = AppState(recents: scratchRecents())
        tab.newSet()
        tab.addToSet(urls: [file("Air.abc")])
        var newTabs = 0
        mac.open(file("Reels/Reel.abc"), in: tab) { newTabs += 1 }
        #expect(newTabs == 1 && tab.setList?.entries.count == 1)
        #expect(PendingTuneOpens.shared.takeNext()?.path == file("Reels/Reel.abc").path)
        tab.newSet()
        mac.open(file("Reels/Reel.abc"), in: tab) { newTabs += 1 }
        #expect(newTabs == 1 && tab.tune?.title == "Reel")
    }

    @Test func aFileThatWontOpenLeavesTheTuneThere() async throws {
        await start()
        try "not a tune".write(to: file("Bad.mxl"), atomically: true, encoding: .utf8)
        let tab = tab("Air.abc")
        mac.open(file("Bad.mxl"), in: tab) {}
        #expect(tab.tune?.title == "Air" && tab.errorMessage != nil)
    }

    // MARK: - The window

    @Test func theWindowWidensToTheLeftAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1400, height: 900)
        let middle = CGRect(x: 500, y: 100, width: 600, height: 500)
        let wide = LibraryPane.frame(middle, showing: true, paneWidth: 250, screen: screen)
        #expect(wide == CGRect(x: 250, y: 100, width: 850, height: 500))
        #expect(LibraryPane.frame(wide, showing: false, paneWidth: 250, screen: screen) == middle)
        // No room on the left: the player moves over.
        #expect(LibraryPane.frame(CGRect(x: 100, y: 0, width: 600, height: 500), showing: true, paneWidth: 250, screen: screen).minX == 0)
        // Nor anywhere: as wide as the screen.
        #expect(LibraryPane.frame(CGRect(x: 0, y: 0, width: 1300, height: 500), showing: true, paneWidth: 250, screen: screen) == CGRect(x: 0, y: 0, width: 1400, height: 500))
    }

    @Test func aSearchResultDroppedOnTheResultsStaysPut() async throws {
        await start()
        mac.enter(file("Reels"))
        mac.search = "Air"
        await mac.take([file("Air.abc")], into: nil)
        #expect(FileManager.default.fileExists(atPath: file("Air.abc").path))
    }
}
