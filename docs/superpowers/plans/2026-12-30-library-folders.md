# Mac Library and Folders Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One iCloud library on Mac, iPhone and iPad, kept in real folders.

**Architecture:** The library code moves from `PipePlayerMobile` to `PipePlayerCore` and gains folder operations, tested against ordinary folders. The iPhone/iPad screens and a new Mac window are thin views on it. Both Mac builds get the phone app's iCloud container.

**Tech Stack:** Swift 6 tools, SwiftUI, AppKit, Swift Testing, `NSFileCoordinator`, `NSMetadataQuery`.

**Spec:** `docs/superpowers/specs/2026-12-30-library-folders-design.md`

## Global Constraints

- macOS 13 and iOS 18 minimums; must build with Xcode 16.4 (CI, macos-15). Guard newer APIs as `Sources/PipePlayer/Views/Glass.swift` does.
- Container `iCloud.com.brokosz.pipeplayer`; bundle ID `com.brokosz.pipeplayer`; team `Y3452Q6ZZ5`.
- `PipePlayerCore` has no AppKit or UIKit.
- Every library write goes through `FileAccess`.
- Originals outside the library are never changed.
- Tests: `swift test --no-parallel`. Test copies of the app use another bundle ID and never replace `/Applications/PipePlayer.app`.
- An ad-hoc or test build can reach the real iCloud library. It must use a scratch folder: set by the `PIPEPLAYER_LIBRARY` environment variable, and by default for any bundle ID but `com.brokosz.pipeplayer`. Nothing in this plan is tried on real tunes.
- Making a provisioning profile, adding a GitHub secret, pushing, uploading and releasing each need Brad's yes.

## Review Focus

1. Moving or renaming the tune that's playing: it keeps playing, and its next save goes to the new place (Task 3).
2. Dropping a folder that's already in the library, or holds the library: nothing is duplicated and nothing loops (Task 2).
3. Renaming "msr" to "MSR": works on a disk that ignores case (Task 2).
4. The folder on screen is deleted or renamed on another device: the view goes to the nearest folder that still exists (Tasks 4 and 5).
5. Moving or deleting a folder with files iCloud hasn't brought down: the stand-ins go with it and none is lost (Task 2).

---

### Task 1: The library in the core

**Files:**
- Move: `Library.swift`, `LibraryFolder.swift`, `Importer.swift`, `TuneMemory.swift` from `Sources/PipePlayerMobile/Logic/` to `Sources/PipePlayerCore/Library/`
- Move: `Tests/PipePlayerMobileTests/LibraryTests.swift` to `Tests/PipePlayerTests/`

**Interfaces:**
- Produces: `Library`, `LibraryEntry`, `LibraryFolder`, `Importer`, `TuneMemory`, all `package`, unchanged in behaviour. `scratchFolder()`, `writeTune(_:to:)` and `scratchRecents()` stay usable from both test targets.

- [ ] Move the files with `git mv`; add `import PipePlayerCore` where it's now needed.
- [ ] Run `swift test --no-parallel`. Expected: the same tests pass as before the move.
- [ ] Build the "PipePlayer iOS" scheme as `ci.yml` does. Expected: `BUILD SUCCEEDED`.
- [ ] Commit.

### Task 2: Folder operations

**Files:**
- Modify: `Sources/PipePlayerCore/Library/Library.swift`, `Importer.swift`
- Test: `Tests/PipePlayerTests/LibraryFolderTests.swift`

**Interfaces:**
- Produces, on `Library`:
  - `struct LibrarySubfolder: Identifiable, Equatable { var url: URL; var name: String; var id: String }`
  - `func subfolders(of folder: URL) -> [LibrarySubfolder]` and `func items(in folder: URL) -> [LibraryEntry]`: direct children only, by name
  - `func createFolder(named: String, in folder: URL) throws -> URL`
  - `func rename(_ url: URL, to name: String) throws -> URL`: keeps the extension
  - `func move(_ urls: [URL], to folder: URL) throws -> [URL]`
  - `func delete(_ url: URL, toTrash: Bool) throws`
  - `func itemCount(in folder: URL) -> Int`: at any depth
  - `func nearestExisting(_ folder: URL) -> URL`
  - `var onMove: ((_ old: URL, _ new: URL) -> Void)?`: called once for each thing moved or renamed
  - `enum LibraryError: LocalizedError, Equatable { case emptyName, badCharacters, nameTaken(String), intoItself(String) }`
- Produces, on `Importer`: `static func importFolder(at: URL, into: URL) throws -> [URL]`, and `importFile(at:into:inbox:library:)`, where `library` is searched for the same contents and `into` receives the copy.

- [ ] Write failing tests:
  - `anEmptyFolderIsListed`, `foldersAndItemsAreDirectChildrenOnly`
  - `aNewFolderGetsANumberWhenTheNameIsTaken`: "Jigs" then "Jigs 2"
  - `renamingToATakenNameIsRefused`: throws `.nameTaken("Reel")`, both files unchanged
  - `renamingOnlyTheCaseWorks`: "msr.abc" to "MSR.abc"
  - `slashesColonsAndEmptyNamesAreRefused`
  - `movingToATakenNameGetsANumber`: "Reel 2.abc", both contents kept
  - `aFolderCannotGoInsideItself`: also its own subfolder
  - `aFileStillInICloudMovesWithItsFolder`: `.Reel.bww.icloud` is in the new place and listed as waiting
  - `aLooseSetBecomesAPackBeforeItMoves`: the tunes open from the new place
  - `aRenamedSetOpensUnderItsNewName`
  - `aDroppedFolderKeepsItsLayoutAndMerges`: the original is unchanged
  - `droppingAFolderTwiceAddsNothing`
  - `droppingAFolderThatHoldsTheLibraryIsRefused`
  - `deletingAFolderCountsWhatIsInside`
- [ ] Run them. Expected: they don't compile, for want of the new functions.
- [ ] Implement. Rename by way of a temporary name when only the case differs, as `AppState.renameSet` does.
- [ ] Run all tests. Expected: pass. Commit.

### Task 3: Open tunes follow

**Files:**
- Modify: `Sources/PipePlayerCore/AppState.swift`, `Library/TuneMemory.swift`
- Test: `Tests/PipePlayerTests/MovedFileTests.swift`

**Interfaces:**
- Consumes: `Library.onMove`
- Produces: `AppState.fileMoved(from: URL, to: URL)` and `TuneMemory.moved(from: URL, to: URL)`. Both also match when `from` is a folder holding the file. `AppState.isUsing(_ url: URL) -> Bool`: the open file, or a harmony, is `url` or inside it.

- [ ] Write failing tests:
  - `aPlayingTuneKeepsPlayingWhenItsFolderIsRenamed`: same `engine.currentTime`, new `currentURL`
  - `aChangeAfterAMoveIsSavedInTheNewPlace`: a pack's tempo; the old path stays empty
  - `anUnsavedChangeIsWrittenBeforeTheMove`
  - `harmoniesFollow`, `openRecentFollows`
  - `rememberedTempoMutesAndHarmoniesFollow`
  - `aRenamedOpenSetShowsItsNewName`
  - `aLockedSetCanMoveButNotBeRenamed`
- [ ] Run them, implement, run all tests. Expected: fail, then pass. Commit.

### Task 4: Folders on iPhone and iPad

**Files:**
- Create: `Sources/PipePlayerMobile/Views/FolderList.swift`: one folder's rows, used by the library and the tune picker; `Views/MoveToSheet.swift`
- Modify: `Views/LibraryScreen.swift`, `Views/RootView.swift`, `App/MobileModel.swift`

**Interfaces:**
- Consumes: Tasks 2 and 3
- Produces: `MobileModel.path: [URL]`, `currentFolder: URL`, `createFolder(named:)`, `rename(_:to:)`, `move(_:to:)`, `delete(_:)`

- [ ] Drill into folders from the top one; Recent shows only there. Search covers everything and names each result's folder.
- [ ] Add New Folder to +, and Rename, Move to… and Delete to the touch-and-hold menu. New sets and added files go into `currentFolder`.
- [ ] Deleting a folder says "Delete “Jigs” and the 12 tunes and sets in it?" and that it goes from every device, or this one when the library isn't in iCloud.
- [ ] The tune picker goes through folders and keeps its choices and their order.
- [ ] After each refresh, trim `path` with `nearestExisting`.
- [ ] Check in the simulator on iPhone, iPad and Duo: make, fill, rename, move and delete a folder; move the tune that's playing; VoiceOver labels read as "Jigs, folder, 12 items".
- [ ] Run all tests and the iOS build. Commit.

### Task 5: The Mac library window

**Files:**
- Create: `Sources/PipePlayer/Library/MacLibrary.swift`: finds the folder, watches it, holds the `Library`; `Library/LibraryWindow.swift`, `Library/LibraryList.swift`
- Modify: `Sources/PipePlayer/PipePlayerApp.swift`
- Test: `Tests/PipePlayerTests/MacLibraryTests.swift`

**Interfaces:**
- Consumes: Tasks 2 and 3, `TuneOpener.open(_:from:newTab:)`, `OpenTabs.shared`
- Produces: `@MainActor final class MacLibrary: ObservableObject { static let shared; enum Status { case looking, ready(Library), iCloudOff } ; @Published var status; func start(find: @escaping @Sendable () -> URL?) }`. `find` is replaced in tests.

- [ ] Write failing tests: `everyOpenTabIsToldOfAMove`, `deletingClosesTheTabsUsingIt`, `withoutICloudTheWindowSaysHowToTurnItOn`, `aTestCopyNeverUsesTheRealLibrary`.
- [ ] Implement `MacLibrary`, then the window: a `Window` scene "Library" opened by File → Library (⇧⌘L), folders on the left with All Tunes and Sets and Recent above them, the list on the right, and search.
- [ ] Double-click and Return open by `TuneOpener`'s rules. Right-click has Open, Rename, Move to…, Show in Finder and Delete, which goes to the Trash.
- [ ] Drags: from Finder copies in, within the window moves, out to a set in the player adds the tune.
- [ ] File → Add to Library copies in the open tune, or its set as a pack, and is off when it's already there.
- [ ] Run all tests. Look at the window in a scratch copy with an ordinary folder as the library, light and dark. Commit.

### Task 6: iCloud in both Mac builds

Done in its own session, on `claude/mac-icloud-signing-96166c`. Merge that
branch before Task 5. Still unproved: the release workflow and notarization
with the profile, and macOS older than 27.3.

### Task 7: Docs and the whole thing

**Files:**
- Modify: `README.md`, `DEVELOPMENT.md`, `ROADMAP.md`, `site/guide.html`

- [ ] Guide: the library, folders, and what is copied. Roadmap: take out what's built and keep the "After that" list. Development: the profile and secret.
- [ ] Between a real iPhone and the Mac: a folder made on one appears on the other; a tune moved on one while open on the other. Record anything that couldn't be checked.
- [ ] Run all tests, both Xcode builds, `./package_app.sh` and its check. Commit.
