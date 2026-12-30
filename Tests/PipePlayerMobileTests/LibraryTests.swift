import Foundation
import Testing
@testable import PipePlayerCore
@testable import PipePlayerMobile

/// A tune file of its own name and tempo.
func writeTune(_ title: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "X:1\nT:\(title)\nM:4/4\nL:1/4\nQ:1/4=60\nK:HP\n|:ABcd|efga:|\n".write(to: url, atomically: true, encoding: .utf8)
}

func scratchFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PipePlayerMobileTests/\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

@MainActor
struct LibraryTests {
    @Test func listsSubfoldersWithTheirNamesAndIgnoresOtherFiles() throws {
        let root = try scratchFolder()
        try writeTune("Beta", to: root.appendingPathComponent("beta.abc"))
        try writeTune("Alpha", to: root.appendingPathComponent("Marches/Alpha.abc"))
        try Data().write(to: root.appendingPathComponent("notes.txt"))
        try Data().write(to: root.appendingPathComponent(".hidden.abc"))
        let library = Library(root: root)
        #expect(library.items.map(\.name) == ["Alpha", "beta"])
        #expect(library.items.map(\.folder) == ["Marches", nil])
        #expect(library.items.allSatisfy { $0.kind == .tune && $0.isDownloaded })
    }

    @Test func searchIgnoresCaseAndAccents() throws {
        let root = try scratchFolder()
        try writeTune("x", to: root.appendingPathComponent("Cailín Óg.abc"))
        try writeTune("y", to: root.appendingPathComponent("Reel.abc"))
        let library = Library(root: root)
        #expect(library.matching("OG").map(\.name) == ["Cailín Óg"])
        #expect(library.matching(" ").count == 2)
    }

    /// iCloud leaves one of these until a file has come down.
    @Test func aFileStillInICloudIsListedAsWaiting() throws {
        let root = try scratchFolder()
        try Data().write(to: root.appendingPathComponent(".Reel.bww.icloud"))
        let library = Library(root: root)
        #expect(library.items.map(\.name) == ["Reel"])
        #expect(library.items.first?.isDownloaded == false)
        #expect(library.items.first?.url.lastPathComponent == "Reel.bww")
    }

    @Test func deleteRemovesTheFile() throws {
        let root = try scratchFolder()
        try writeTune("x", to: root.appendingPathComponent("Reel.abc"))
        let library = Library(root: root)
        try library.delete(library.items[0])
        #expect(library.items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func aNewSetNeverReplacesOne() throws {
        let root = try scratchFolder()
        let first = try Library.createSet(SetList(name: "Untitled Set", entries: []), relativeTo: nil, in: root)
        let second = try Library.createSet(SetList(name: "Untitled Set", entries: []), relativeTo: nil, in: root)
        #expect(first.lastPathComponent == "Untitled Set.pipepack")
        #expect(second.lastPathComponent == "Untitled Set 2.pipepack")
        let state = AppState(recents: scratchRecents())
        state.open(url: second)
        #expect(state.setList?.name == "Untitled Set 2")
    }

    @Test func aLibraryInICloudStaysThere() {
        func home(found: Bool = true, used: Bool = false, tunes: Bool = false, declined: Bool = false) -> LibraryFolder.Home {
            .choose(foundICloud: found, usedICloud: used, hasTunesOnDevice: tunes, declined: declined)
        }
        #expect(home() == .iCloud)
        #expect(home(tunes: true) == .ask)
        #expect(home(tunes: true, declined: true) == .onDevice)
        #expect(home(found: false) == .onDevice)
        // Tunes left on the device don't bring the library back to it.
        #expect(home(used: true, tunes: true) == .iCloud)
        #expect(home(used: true, tunes: true, declined: true) == .iCloud)
        #expect(home(found: false, used: true) == .onDevice)
    }

    @Test func aFileJustSentStaysPutWhileTheLibraryMoves() throws {
        let old = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let new = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { for folder in [old, new] { try? FileManager.default.removeItem(at: folder) } }
        let inbox = old.appendingPathComponent("Inbox")
        for folder in [inbox, new] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("sent".utf8).write(to: inbox.appendingPathComponent("Sent.abc"))
        #expect(!LibraryFolder.hasTunes(Library(root: old)))
        try Data("mine".utf8).write(to: old.appendingPathComponent("Mine.abc"))
        #expect(LibraryFolder.hasTunes(Library(root: old)))

        try LibraryFolder.moveContents(of: old, to: new, leaving: LibraryFolder.inboxName)

        #expect(FileManager.default.fileExists(atPath: inbox.appendingPathComponent("Sent.abc").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: new.path) == ["Mine.abc"])
    }

    @Test func movesALibraryWithoutLosingAnything() throws {
        let old = try scratchFolder(), new = try scratchFolder()
        try writeTune("ours", to: old.appendingPathComponent("Reel.abc"))
        try writeTune("theirs", to: new.appendingPathComponent("Reel.abc"))
        try writeTune("in a folder", to: old.appendingPathComponent("Marches/March.abc"))
        try LibraryFolder.moveContents(of: old, to: new)
        let names = Library(root: new).items.map(\.name)
        #expect(names == ["March", "Reel", "Reel 2"])
        #expect(try TuneFileLoader.load(from: new.appendingPathComponent("Reel.abc")).title == "theirs")
        #expect(Library(root: old).items.isEmpty)
    }
}

@MainActor
func scratchRecents() -> RecentTunes {
    RecentTunes(defaults: UserDefaults(suiteName: "PipePlayerMobileTests-\(UUID().uuidString)")!)
}

struct ImporterTests {
    @Test func aFileIsCopiedInAndTheOriginalKept() throws {
        let root = try scratchFolder(), other = try scratchFolder()
        let original = other.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: original)
        let url = try Importer.importFile(at: original, into: root)
        #expect(url == root.appendingPathComponent("Reel.abc"))
        #expect(FileManager.default.fileExists(atPath: original.path))
    }

    @Test func theSameContentsOpenTheExistingFile() throws {
        let root = try scratchFolder(), other = try scratchFolder()
        let original = other.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: original)
        let existing = root.appendingPathComponent("Reels/Reel.abc")
        try writeTune("Reel", to: existing)
        #expect(try Importer.importFile(at: original, into: root).path == existing.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Reels"])
    }

    @Test func aDifferentFileOfTheSameNameIsNumbered() throws {
        let root = try scratchFolder(), other = try scratchFolder()
        try writeTune("Mine", to: root.appendingPathComponent("Reel.abc"))
        let original = other.appendingPathComponent("Reel.abc")
        try writeTune("Theirs", to: original)
        #expect(try Importer.importFile(at: original, into: root).lastPathComponent == "Reel 2.abc")
        #expect(try TuneFileLoader.load(from: root.appendingPathComponent("Reel.abc")).title == "Mine")
    }

    @Test func aFileAlreadyInTheLibraryIsUsedInPlace() throws {
        let root = try scratchFolder()
        let url = root.appendingPathComponent("Marches/March.abc")
        try writeTune("March", to: url)
        #expect(try Importer.importFile(at: url, into: root).path == url.path)
    }

    /// iOS puts a file sent by another app in Documents/Inbox, which is
    /// inside the library when that isn't in iCloud.
    @Test func aFileSentByAnotherAppLeavesTheInbox() throws {
        let root = try scratchFolder()
        let inbox = root.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let sent = inbox.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: sent)
        let url = try Importer.importFile(at: sent, into: root, inbox: inbox)
        #expect(url == root.appendingPathComponent("Reel.abc"))
        #expect(!FileManager.default.fileExists(atPath: sent.path))
        // Sent again: still the one tune.
        try writeTune("Reel", to: sent)
        #expect(try Importer.importFile(at: sent, into: root, inbox: inbox).path == url.path)
        #expect(!FileManager.default.fileExists(atPath: sent.path))
    }

    @Test func aSetSentByAnotherAppIsPackedOutsideTheInbox() throws {
        let root = try scratchFolder()
        let inbox = root.appendingPathComponent("Inbox")
        try FileManager.default.moveItem(at: try pipeset(tuneExists: true).deletingLastPathComponent(), to: inbox)
        let url = try Importer.importFile(at: inbox.appendingPathComponent("MSR.pipeset"), into: root, inbox: inbox)
        #expect(url == root.appendingPathComponent("MSR.pipepack"))
    }

    /// Nothing else has it.
    @Test func aSentFileThatCannotBeImportedStays() throws {
        let root = try scratchFolder()
        let inbox = root.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let sent = inbox.appendingPathComponent("a.pdf")
        try Data("x".utf8).write(to: sent)
        #expect(throws: Importer.ImportError.unsupported("a.pdf")) { try Importer.importFile(at: sent, into: root, inbox: inbox) }
        #expect(FileManager.default.fileExists(atPath: sent.path))
    }

    private func pipeset(tuneExists: Bool) throws -> URL {
        let folder = try scratchFolder()
        let tune = folder.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: tune)
        let url = folder.appendingPathComponent("MSR.pipeset")
        var set = SetList(name: "MSR", entries: [])
        set.append(tune, relativeTo: url)
        set.entries[0].bookmark = nil
        try set.write(to: url)
        if !tuneExists { try FileManager.default.removeItem(at: tune) }
        return url
    }

    @Test func aPipesetWithItsTunesBecomesAPackOnce() throws {
        let root = try scratchFolder()
        let set = try pipeset(tuneExists: true)
        let first = try Importer.importFile(at: set, into: root)
        #expect(first.lastPathComponent == "MSR.pipepack")
        let unpacked = try SetPackage.open(first, cacheRoot: try scratchFolder())
        #expect(try SetList.load(from: unpacked).entries.count == 1)
        #expect(try Importer.importFile(at: set, into: root).path == first.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["MSR.pipepack"])
    }

    @Test func aPipesetWithoutItsTunesSaysWhatToDo() throws {
        let root = try scratchFolder()
        let set = try pipeset(tuneExists: false)
        #expect(throws: Importer.ImportError.setWithoutTunes("MSR")) { try Importer.importFile(at: set, into: root) }
        #expect(Importer.ImportError.setWithoutTunes("MSR").localizedDescription.contains("Export Set"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func otherFilesAreRefused() throws {
        let file = try scratchFolder().appendingPathComponent("a.pdf")
        try Data("x".utf8).write(to: file)
        #expect(throws: Importer.ImportError.unsupported("a.pdf")) { try Importer.importFile(at: file, into: try scratchFolder()) }
    }
}

@Suite(.serialized)
@MainActor
struct TuneMemoryTests {
    @Test func restoresTempoMutesAndHarmonies() throws {
        let root = try scratchFolder()
        let tune = root.appendingPathComponent("Reel.abc"), harmony = root.appendingPathComponent("Seconds.abc")
        try writeTune("Reel", to: tune)
        try writeTune("Seconds", to: harmony)
        let memory = TuneMemory(root: root, defaults: UserDefaults(suiteName: "TuneMemory-\(UUID().uuidString)")!)

        let state = AppState(recents: scratchRecents())
        state.open(url: tune)
        state.addHarmony(urls: [harmony])
        state.engine.tempo = 72
        let voice = try #require(state.voices.last?.id)
        state.engine.setVoiceMuted(id: voice, muted: true)
        memory.remember(state)

        let again = AppState(recents: scratchRecents())
        again.open(url: tune)
        memory.restore(again)
        #expect(again.engine.tempo == 72)
        #expect(again.harmonyURLs.map(\.lastPathComponent) == ["Seconds.abc"])
        #expect(again.engine.mutedVoiceIDs == [voice])
    }
}

struct TempoStepTests {
    @Test func holdingStepsFasterOverTime() {
        #expect(HoldRepeat.interval(afterStep: 1) == 0.4)
        #expect(HoldRepeat.interval(afterStep: 2) == 0.12)
        #expect(HoldRepeat.interval(afterStep: 20) == 0.05)
    }

    @Test func tempoStaysInRange() {
        #expect(TempoRange.clamp(12) == 20)
        #expect(TempoRange.clamp(500) == 248)
        #expect(TempoRange.parse(" 92 ") == 92)
        #expect(TempoRange.parse("fast") == nil)
    }
}
