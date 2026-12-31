import Foundation
import Testing
@testable import PipePlayer
@testable import PipePlayerCore

/// The library lists tunes by the titles written in them, and renaming one
/// there changes its title. The file stays where it is.
@Suite(.serialized)
@MainActor
struct LibraryTitleTests {
    private let root: URL

    init() throws {
        root = try scratchFolder()
        try writeTune("Flippin' Flotta", to: root.appendingPathComponent("a (7).abc"))
    }

    private var tune: URL { root.appendingPathComponent("a (7).abc") }
    private func library() async -> Library {
        let library = Library(root: root)
        await library.titlesRead()
        return library
    }
    private func title(_ url: URL) throws -> String { try TuneFileLoader.load(from: url).title }
    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() }
    private func write(_ text: String, as name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: Listing

    @Test func tunesAreListedAndSortedByTitle() async throws {
        try writeTune("Air", to: root.appendingPathComponent("z.abc"))
        #expect(await library().items.map(\.name) == ["Air", "Flippin' Flotta"])
    }

    @Test func aTitleChangedElsewhereShowsAfterARefresh() async throws {
        let library = await library()
        try writeTune("2026 TLM - Flippin' Flotta", to: tune)
        library.refresh()
        await library.titlesRead()
        #expect(library.items.map(\.name) == ["2026 TLM - Flippin' Flotta"])
    }

    @Test func aFileWithNoTitleOfItsOwnGoesByItsName() async throws {
        _ = try write("not a tune", as: "Broken.mxl")
        _ = try write("X:1\nT:One\nK:HP\nABcd|\n\nX:2\nT:Two\nK:HP\nABcd|\n", as: "Tunebook.abc")
        _ = try write("X:1\nT:\nM:4/4\nL:1/4\nK:HP\nABcd|\n", as: "Blank.abc")
        try Data().write(to: root.appendingPathComponent(".Waiting.bww.icloud"))
        #expect(await library().items.map(\.name) == ["Blank", "Broken", "Flippin' Flotta", "Tunebook", "Waiting"])
    }

    @Test func searchFindsATuneByTitleOrFileName() async {
        let library = await library()
        #expect(library.matching("flotta").count == 1)
        #expect(library.matching("a (7)").count == 1)
        #expect(library.matching("reel").isEmpty)
    }

    // MARK: Renaming

    @Test func renamingChangesTheTitleAndNotTheFile() async throws {
        let library = await library()
        #expect(try library.rename(tune, to: " 6/8: March ") == tune)
        await library.titlesRead()
        #expect(try title(tune) == "6/8: March")
        #expect(library.items.map(\.name) == ["6/8: March"])
        #expect(try names() == ["a (7).abc"])
    }

    @Test func aTitleTheTuneCantHoldIsRefused() async throws {
        let march = try write("Bagpipe Music Writer Gold:1.0\n\n\"March\",(T,L,10,10,Times New Roman,14,0)\n& sharpf sharpc 2_4 I!''\n! LA_8 B_8 ''!I\n", as: "March.bww")
        let library = await library()
        #expect(throws: TuneMetadataEditor.EditError.self) { try library.rename(march, to: "The \"Big\" March") }
        #expect(throws: Library.LibraryError.emptyName) { try library.rename(march, to: "  ") }
        #expect(try title(march) == "March")
    }

    @Test func aFileOfSeveralTunesIsRenamedItself() async throws {
        let text = "X:1\nT:One\nK:HP\nABcd|\n\nX:2\nT:Two\nK:HP\nABcd|\n"
        let book = try write(text, as: "Book.abc")
        let new = try await library().rename(book, to: "Tunebook")
        #expect(new.lastPathComponent == "Tunebook.abc")
        #expect(try String(contentsOf: new, encoding: .utf8) == text)
    }

    @Test func aTuneStillInICloudIsNotRenamedYet() async throws {
        try Data().write(to: root.appendingPathComponent(".Air.bww.icloud"))
        let library = await library()
        #expect(throws: Library.LibraryError.notDownloaded("Air")) { try library.rename(root.appendingPathComponent("Air.bww"), to: "Lament") }
        #expect(try names() == [".Air.bww.icloud", "a (7).abc"])
    }

    // MARK: What's open

    @Test func anOpenTuneShowsATitleChangedElsewhere() throws {
        let state = AppState(recents: scratchRecents())
        state.open(url: tune)
        state.engine.play()
        state.engine.seek(to: 3)
        try writeTune("Lament", to: tune)
        // Not in the middle of playing.
        state.checkForOutsideChanges()
        #expect(state.tune?.title == "Flippin' Flotta")
        state.engine.pause()
        state.checkForOutsideChanges()
        #expect(state.tune?.title == "Lament")
        #expect(state.engine.currentTime >= 3)
        state.engine.stop()
    }

    @Test func theMacLibraryRenamesAPlayingTuneInEveryTab() async throws {
        let mac = MacLibrary(usesTrash: false, defaults: UserDefaults(suiteName: "LibraryTitleTests-\(UUID().uuidString)")!, recents: scratchRecents())
        let root = root
        await mac.look { root }
        let tabs = [AppState(recents: scratchRecents()), AppState(recents: scratchRecents())]
        tabs.forEach { $0.open(url: tune) }
        tabs[0].engine.play()
        defer { tabs[0].engine.stop() }
        mac.rename(tune, to: "Hornpipe")
        #expect(mac.message == nil)
        #expect(tabs.map { $0.tune?.title } == ["Hornpipe", "Hornpipe"])
        #expect(tabs[0].engine.state == .playing)
        #expect(tabs[0].currentURL == tune)
        await mac.library?.titlesRead()
        #expect(mac.library?.items.map(\.name) == ["Hornpipe"])
    }
}
