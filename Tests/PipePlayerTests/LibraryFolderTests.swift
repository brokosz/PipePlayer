import Foundation
import Testing
@testable import PipePlayerCore

private var fm: FileManager { .default }
private func names(in folder: URL) throws -> [String] { try fm.contentsOfDirectory(atPath: folder.path).sorted() }
private func title(_ url: URL) throws -> String { try TuneFileLoader.load(from: url).title }

/// A loose set in `folder` of one tune beside it.
private func writeLooseSet(_ name: String, in folder: URL, tune: URL) throws -> URL {
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("\(name).pipeset")
    var set = SetList(name: name, entries: [])
    set.append(tune, relativeTo: url)
    set.entries[0].bookmark = nil
    try set.write(to: url)
    return url
}

private func entryCount(ofPack url: URL) throws -> Int {
    try SetList.load(from: SetPackage.open(url, cacheRoot: try scratchFolder())).entries.count
}

@MainActor
struct LibraryFolderTests {
    // MARK: Listing

    @Test func anEmptyFolderIsListed() throws {
        let root = try scratchFolder()
        try fm.createDirectory(at: root.appendingPathComponent("Jigs"), withIntermediateDirectories: true)
        #expect(Library(root: root).subfolders(of: root).map(\.name) == ["Jigs"])
    }

    @Test func foldersAndItemsAreDirectChildrenOnly() throws {
        let root = try scratchFolder()
        let marches = root.appendingPathComponent("Marches")
        try writeTune("a", to: root.appendingPathComponent("Top.abc"))
        try writeTune("b", to: marches.appendingPathComponent("March.abc"))
        try writeTune("c", to: marches.appendingPathComponent("Grade 4/Deep.abc"))
        let library = Library(root: root)
        #expect(library.subfolders(of: root).map(\.name) == ["Marches"])
        #expect(library.items(in: root).map(\.name) == ["Top"])
        #expect(library.subfolders(of: marches).map(\.name) == ["Grade 4"])
        #expect(library.items(in: marches).map(\.name) == ["March"])
        #expect(library.itemCount(in: marches) == 2)
    }

    @Test func aFolderGoneFallsBackToTheNearestOneLeft() throws {
        let root = try scratchFolder()
        let deep = root.appendingPathComponent("Marches/Grade 4")
        try fm.createDirectory(at: deep, withIntermediateDirectories: true)
        let library = Library(root: root)
        #expect(library.nearestExisting(deep).path == deep.path)
        try fm.removeItem(at: deep)
        #expect(library.nearestExisting(deep).path == root.appendingPathComponent("Marches").path)
        try fm.removeItem(at: root.appendingPathComponent("Marches"))
        #expect(library.nearestExisting(deep).path == root.path)
    }

    // MARK: Making and renaming

    @Test func aNewFolderGetsANumberWhenTheNameIsTaken() throws {
        let root = try scratchFolder()
        let library = Library(root: root)
        #expect(try library.createFolder(named: " Vol. 2 ", in: root).lastPathComponent == "Vol. 2")
        #expect(try library.createFolder(named: "vol. 2", in: root).lastPathComponent == "vol. 2 2")
        #expect(library.subfolders(of: root).count == 2)
    }

    @Test func badNamesAreRefused() throws {
        let root = try scratchFolder()
        let folder = root.appendingPathComponent("Reels")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = Library(root: root)
        for name in ["a/b", "a:b", ".hidden"] {
            #expect(throws: Library.LibraryError.badCharacters) { try library.createFolder(named: name, in: root) }
            #expect(throws: Library.LibraryError.badCharacters) { try library.rename(folder, to: name) }
        }
        #expect(throws: Library.LibraryError.emptyName) { try library.rename(folder, to: "  ") }
        #expect(try names(in: root) == ["Reels"])
    }

    @Test func renamingToATakenNameIsRefused() throws {
        let root = try scratchFolder()
        try writeTune("one", to: root.appendingPathComponent("Reel/1.abc"))
        try writeTune("two", to: root.appendingPathComponent("Jig/1.abc"))
        let library = Library(root: root)
        #expect(throws: Library.LibraryError.nameTaken("reel")) { try library.rename(root.appendingPathComponent("Jig"), to: "reel") }
        #expect(try title(root.appendingPathComponent("Reel/1.abc")) == "one")
        #expect(try title(root.appendingPathComponent("Jig/1.abc")) == "two")
    }

    @Test func renamingOnlyTheCaseWorks() throws {
        let root = try scratchFolder()
        try writeTune("x", to: root.appendingPathComponent("msr/x.abc"))
        let library = Library(root: root)
        #expect(try library.rename(root.appendingPathComponent("msr"), to: "MSR").lastPathComponent == "MSR")
        #expect(try names(in: root) == ["MSR"])
    }

    @Test func aRenamedSetOpensUnderItsNewName() throws {
        let root = try scratchFolder()
        let old = try Library.createSet(SetList(name: "Old", entries: []), relativeTo: nil, in: root)
        let new = try Library(root: root).rename(old, to: "New")
        let state = AppState(recents: scratchRecents())
        state.open(url: new)
        #expect(state.setList?.name == "New")
    }

    @Test func aLockedSetIsNotRenamed() throws {
        let root = try scratchFolder()
        var set = SetList(name: "Old", entries: [])
        set.isLocked = true
        let url = try Library.createSet(set, relativeTo: nil, in: root)
        let library = Library(root: root)
        #expect(throws: Library.LibraryError.locked("Old")) { try library.rename(url, to: "New") }
        #expect(try names(in: root) == ["Old.pipepack"])
        let folder = try library.createFolder(named: "Sets", in: root)
        #expect(try library.move([url], to: folder).map(\.lastPathComponent) == ["Old.pipepack"])
    }

    // MARK: Moving

    @Test func movingToATakenNameGetsANumber() throws {
        let root = try scratchFolder()
        let reels = root.appendingPathComponent("Reels")
        try writeTune("mine", to: root.appendingPathComponent("Reel.abc"))
        try writeTune("theirs", to: reels.appendingPathComponent("Reel.abc"))
        let moved = try Library(root: root).move([root.appendingPathComponent("Reel.abc")], to: reels)
        #expect(moved.map(\.lastPathComponent) == ["Reel 2.abc"])
        #expect(try title(reels.appendingPathComponent("Reel.abc")) == "theirs")
        #expect(try title(moved[0]) == "mine")
    }

    @Test func movingToWhereItIsChangesNothing() throws {
        let root = try scratchFolder()
        let tune = root.appendingPathComponent("Reel.abc")
        try writeTune("x", to: tune)
        #expect(try Library(root: root).move([tune], to: root).map(\.path) == [tune.path])
        #expect(try names(in: root) == ["Reel.abc"])
    }

    @Test func aFolderCannotGoInsideItself() throws {
        let root = try scratchFolder()
        let marches = root.appendingPathComponent("Marches"), deep = marches.appendingPathComponent("Grade 4")
        try writeTune("x", to: deep.appendingPathComponent("March.abc"))
        try writeTune("y", to: root.appendingPathComponent("Reel.abc"))
        let library = Library(root: root)
        for target in [marches, deep] {
            // Nothing moves, not even what could have.
            #expect(throws: Library.LibraryError.intoItself("Marches")) { try library.move([root.appendingPathComponent("Reel.abc"), marches], to: target) }
        }
        #expect(try names(in: root) == ["Marches", "Reel.abc"])
    }

    @Test func aFolderAndWhatIsInItMoveTogether() throws {
        let root = try scratchFolder()
        let marches = root.appendingPathComponent("Marches"), tune = marches.appendingPathComponent("March.abc")
        try writeTune("x", to: tune)
        let library = Library(root: root)
        let to = try library.createFolder(named: "Old", in: root)
        #expect(try library.move([tune, marches], to: to).map(\.lastPathComponent) == ["Marches"])
        #expect(fm.fileExists(atPath: to.appendingPathComponent("Marches/March.abc").path))
    }

    @Test func aFileStillInICloudMoves() throws {
        let root = try scratchFolder()
        let marches = root.appendingPathComponent("Marches")
        try fm.createDirectory(at: marches, withIntermediateDirectories: true)
        try Data().write(to: marches.appendingPathComponent(".Reel.bww.icloud"))
        try Data().write(to: root.appendingPathComponent(".Reel.bww.icloud"))
        let library = Library(root: root)
        // On its own, to where one is also waiting under that name.
        #expect(try library.move([root.appendingPathComponent("Reel.bww")], to: marches).map(\.lastPathComponent) == ["Reel 2.bww"])
        // And with its folder.
        let to = try library.createFolder(named: "Old", in: root)
        try library.move([marches], to: to)
        #expect(library.items.map(\.name) == ["Reel", "Reel 2"])
        #expect(library.items.allSatisfy { !$0.isDownloaded && $0.folder == "Old / Marches" })
    }

    @Test func everyMoveIsAnnounced() throws {
        let root = try scratchFolder()
        let tune = root.appendingPathComponent("Reel.abc")
        try writeTune("x", to: tune)
        let library = Library(root: root)
        var log: [String] = []
        library.onWillMove = { log.append("will \($0.lastPathComponent)") }
        library.onMove = { log.append("\($0.lastPathComponent) to \($1.deletingLastPathComponent().lastPathComponent)/\($1.lastPathComponent)") }
        let folder = try library.createFolder(named: "Reels", in: root)
        let moved = try library.move([tune], to: folder)
        _ = try library.rename(folder, to: "Jigs")
        #expect(moved.map(\.lastPathComponent) == ["Reel.abc"])
        #expect(log.prefix(2) == ["will Reel.abc", "Reel.abc to Reels/Reel.abc"])
        #expect(log.dropFirst(2).first == "will Reels" && log.last?.hasSuffix("/Jigs") == true && log.count == 4)
    }

    @Test func aLooseSetBecomesAPackBeforeItMoves() throws {
        let root = try scratchFolder()
        let tune = root.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: tune)
        let set = try writeLooseSet("MSR", in: root, tune: tune)
        let library = Library(root: root)
        let folder = try library.createFolder(named: "Sets", in: root)
        let moved = try library.move([set], to: folder)
        #expect(moved.map(\.lastPathComponent) == ["MSR.pipepack"])
        #expect(try entryCount(ofPack: moved[0]) == 1)
        #expect(try names(in: root) == ["Reel.abc", "Sets"])
    }

    @Test func aLooseSetWithTunesElsewhereIsPackedWhenItsFolderMoves() throws {
        let root = try scratchFolder()
        let tune = root.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: tune)
        let sets = root.appendingPathComponent("Sets")
        _ = try writeLooseSet("MSR", in: sets, tune: tune)
        let library = Library(root: root)
        let to = try library.createFolder(named: "Old", in: root)
        let moved = try library.move([sets], to: to)
        #expect(try names(in: moved[0]) == ["MSR.pipepack"])
        #expect(try entryCount(ofPack: moved[0].appendingPathComponent("MSR.pipepack")) == 1)
    }

    // MARK: Deleting

    @Test func deletingAFolderTakesWhatIsInside() throws {
        let root = try scratchFolder()
        let marches = root.appendingPathComponent("Marches")
        try writeTune("x", to: marches.appendingPathComponent("Grade 4/March.abc"))
        let library = Library(root: root)
        try library.delete(marches, toTrash: false)
        #expect(library.items.isEmpty && library.subfolders(of: root).isEmpty)
    }

    // MARK: Adding

    @Test func aFileGoesInTheFolderBeingLookedAt() throws {
        let root = try scratchFolder(), other = try scratchFolder()
        let folder = root.appendingPathComponent("Reels")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = other.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: original)
        let copy = try Importer.importFile(at: original, into: folder, library: root)
        #expect(copy.path == folder.appendingPathComponent("Reel.abc").path)
        // In the library already, so that one, wherever you're looking.
        #expect(try Importer.importFile(at: original, into: root, library: root).path == copy.path)
    }

    @Test func aDroppedFolderKeepsItsLayoutAndMerges() throws {
        let root = try scratchFolder(), other = try scratchFolder()
        let source = other.appendingPathComponent("Marches")
        try writeTune("theirs", to: source.appendingPathComponent("March.abc"))
        try writeTune("deep", to: source.appendingPathComponent("Grade 4/Deep.abc"))
        try Data("x".utf8).write(to: source.appendingPathComponent("notes.txt"))
        let tune = other.appendingPathComponent("Reel.abc")
        try writeTune("Reel", to: tune)
        _ = try writeLooseSet("MSR", in: source, tune: tune)
        try writeTune("mine", to: root.appendingPathComponent("Marches/March.abc"))
        let before = try names(in: source)

        let result = try Importer.importFolder(at: source, into: root, library: root)
        #expect(result.problems.isEmpty)
        #expect(result.added.count == 3)
        #expect(try names(in: root) == ["Marches"])
        #expect(try names(in: root.appendingPathComponent("Marches")) == ["Grade 4", "MSR.pipepack", "March 2.abc", "March.abc"])
        #expect(try title(root.appendingPathComponent("Marches/March.abc")) == "mine")
        #expect(try names(in: source) == before)

        // Dropped again: nothing new.
        #expect(try Importer.importFolder(at: source, into: root, library: root).added.isEmpty)
        #expect(try names(in: root.appendingPathComponent("Marches")).count == 4)
    }

    /// One bad set doesn't stop the rest.
    @Test func aDroppedFolderSaysWhatCouldNotBeAdded() throws {
        let root = try scratchFolder(), other = try scratchFolder()
        let source = other.appendingPathComponent("Sets")
        let tune = other.appendingPathComponent("Gone.abc")
        try writeTune("x", to: tune)
        _ = try writeLooseSet("Broken", in: source, tune: tune)
        try fm.removeItem(at: tune)
        try writeTune("y", to: source.appendingPathComponent("Reel.abc"))
        let result = try Importer.importFolder(at: source, into: root, library: root)
        #expect(result.added.map(\.lastPathComponent) == ["Reel.abc"])
        #expect(result.problems.count == 1)
        #expect(result.problems.first?.contains("Broken") == true)
    }

    @Test func aFolderWithNoTunesIsRefused() throws {
        let root = try scratchFolder(), other = try scratchFolder()
        let source = other.appendingPathComponent("Photos")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: source.appendingPathComponent("a.jpg"))
        #expect(throws: Importer.ImportError.noTunes("Photos")) { try Importer.importFolder(at: source, into: root, library: root) }
        #expect(try names(in: root).isEmpty)
    }

    @Test func droppingAFolderThatHoldsTheLibraryIsRefused() throws {
        let outer = try scratchFolder()
        let root = outer.appendingPathComponent("Library")
        try writeTune("x", to: root.appendingPathComponent("Reel.abc"))
        for source in [outer, root] {
            #expect(throws: Importer.ImportError.holdsLibrary(source.lastPathComponent)) { try Importer.importFolder(at: source, into: root, library: root) }
        }
        #expect(try names(in: root) == ["Reel.abc"])
    }

    @Test func aFolderAlreadyInTheLibraryIsNotCopied() throws {
        let root = try scratchFolder()
        let marches = root.appendingPathComponent("Marches")
        try writeTune("x", to: marches.appendingPathComponent("March.abc"))
        #expect(try Importer.importFolder(at: marches, into: root, library: root).added.isEmpty)
        #expect(try names(in: root) == ["Marches"])
    }
}

@MainActor
struct LibraryWordingTests {
    @Test func theFolderTreeListsEachFolderUnderItsParent() throws {
        let root = try scratchFolder()
        for path in ["Marches/Grade 10", "Marches/Grade 4", "Jigs", "Marches 2"] {
            try fm.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let tree = Library(root: root).folderTree
        #expect(tree.map { "\($0.depth) \($0.folder.name)" } == ["0 Jigs", "0 Marches", "1 Grade 4", "1 Grade 10", "0 Marches 2"])
    }

    @Test func deletingSaysWhatGoes() {
        #expect(SpokenText.deleteQuestion("Reel", itemCount: nil) == "Delete “Reel”?")
        #expect(SpokenText.deleteQuestion("Jigs", itemCount: 0) == "Delete “Jigs” and everything in it?")
        #expect(SpokenText.deleteWarning(itemCount: 12, isInICloud: true) == "It has 12 tunes and sets in it. This removes them from all your devices.")
        #expect(SpokenText.deleteWarning(itemCount: 1, isInICloud: false) == "It has 1 tune or set in it. This removes it from this device.")
        #expect(SpokenText.deleteWarning(itemCount: nil, isInICloud: true) == "This removes it from all your devices.")
        #expect(SpokenText.deleteWarning(itemCount: 0, isInICloud: true) == "This removes it from all your devices.")
        #expect(SpokenText.deleteWarning(itemCount: 12, isInICloud: true, toTrash: true)
            == "It has 12 tunes and sets in it. This moves them to the Trash and removes them from all your devices.")
    }

    @Test func aFolderIsSpokenWithWhatItHolds() {
        #expect(SpokenText.folderRow("Jigs", itemCount: 12) == "Jigs, folder, 12 items")
        #expect(SpokenText.folderRow("Jigs", itemCount: 1) == "Jigs, folder, 1 item")
        #expect(SpokenText.folderRow("Jigs", itemCount: 0) == "Jigs, folder, empty")
    }

    // MARK: Other files

    @Test func filesPipePlayerCantOpenAreCounted() throws {
        let root = try scratchFolder(), folder = root.appendingPathComponent("Band")
        try writeTune("Reel", to: folder.appendingPathComponent("Reel.abc"))
        try writeTune("Jig", to: folder.appendingPathComponent("Jigs/Jig.abc"))
        for name in ["Music.pdf", "Jigs/Take 1.m4a", "Jigs/.Take 2.m4a.icloud", ".DS_Store"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let library = Library(root: root)
        #expect(library.itemCount(in: folder) == 2)
        #expect(library.otherFileCount(in: folder) == 3)
    }

    @Test func deletingSaysWhatElseGoes() {
        #expect(SpokenText.deleteWarning(itemCount: 12, otherFileCount: 3, isInICloud: true)
            == "It has 12 tunes and sets in it, and 3 files PipePlayer can't open. This removes them from all your devices.")
        #expect(SpokenText.deleteWarning(itemCount: 0, otherFileCount: 1, isInICloud: false)
            == "It has 1 file in it PipePlayer can't open. This removes it from this device.")
        #expect(SpokenText.deleteWarning(itemCount: 0, otherFileCount: 2, isInICloud: true, toTrash: true)
            == "It has 2 files in it PipePlayer can't open. This moves them to the Trash and removes them from all your devices.")
    }

    @Test func aFolderWithOnlyOtherFilesIsntCalledEmpty() {
        #expect(SpokenText.emptyFolder(otherFileCount: 0) == "Empty Folder")
        #expect(SpokenText.emptyFolder(otherFileCount: 1) == "1 File PipePlayer Can't Open")
        #expect(SpokenText.emptyFolder(otherFileCount: 3) == "3 Files PipePlayer Can't Open")
    }

    /// Finder leaves a .DS_Store in the folders it shows.
    @Test func aHiddenFileDoesntHideTheFolderAfterIt() throws {
        let root = try scratchFolder()
        for folder in ["Jigs", "Marches", "Reels"] {
            try writeTune("a", to: root.appendingPathComponent("\(folder)/Grade 4/A.abc"))
            try Data().write(to: root.appendingPathComponent("\(folder)/.DS_Store"))
        }
        try Data().write(to: root.appendingPathComponent(".DS_Store"))
        #expect(Library(root: root).items.count == 3)
    }

    // MARK: Names that differ only by case

    @Test func aFolderIsFoundHoweverItsNameIsCapitalized() throws {
        let root = try scratchFolder()
        try writeTune("a", to: root.appendingPathComponent("MSR/A.abc"))
        let library = Library(root: root)
        try #require(fm.fileExists(atPath: root.appendingPathComponent("msr").path))
        #expect(library.nearestExisting(root.appendingPathComponent("msr")).path == root.appendingPathComponent("MSR").path)
    }

    @Test func anAddedFolderJoinsOneCapitalizedDifferently() throws {
        let root = try scratchFolder(), outside = try scratchFolder().appendingPathComponent("marches")
        try writeTune("a", to: root.appendingPathComponent("Marches/A.abc"))
        try writeTune("b", to: outside.appendingPathComponent("B.abc"))
        let added = try Importer.importFolder(at: outside, into: root, library: root).added
        #expect(added.map(\.path) == [root.appendingPathComponent("Marches/B.abc").path])
        #expect(Library(root: root).items(in: root.appendingPathComponent("Marches")).count == 2)
    }

    // MARK: Two at once

    @Test func setsMadeAtTheSameMomentAreAllKept() async throws {
        let root = try scratchFolder()
        let making = (0..<12).map { _ in
            Task.detached { try Library.createSet(SetList(name: "MSR", entries: []), relativeTo: nil, in: root) }
        }
        var made: Set<String> = []
        for task in making { made.insert(try await task.value.lastPathComponent) }
        #expect(made.count == 12)
        #expect(Library(root: root).items.count == 12)
    }
}
