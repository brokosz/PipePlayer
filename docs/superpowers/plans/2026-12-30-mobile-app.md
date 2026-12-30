# PipePlayer Mobile Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A universal iOS app that opens, plays, edits and syncs the same tunes and sets as the Mac app, from one codebase.

**Architecture:** The package splits into `PipePlayerCore` (no AppKit/UIKit), `PipePlayer` (Mac app, unchanged to the user) and `PipePlayerMobile` (iOS screens plus UI-free library, sync and layout rules). A small Xcode project wraps `PipePlayerMobile` as the app.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, MediaPlayer, Compression, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-30-mobile-app-design.md`

## Global Constraints

- Mac minimum stays macOS 13; iOS minimum is 18.0. Fold APIs are 27.1: guard with `#if compiler(...)` and `#available`.
- Must compile with Xcode 16.4 (CI). There, functions nested inside closures are not main-actor.
- Core has no `import AppKit` or `import UIKit`. iOS-only files are wrapped in `#if os(iOS)`.
- Cross-target access is `package`; only the mobile root scene is `public`.
- Bundle ID `com.brokosz.pipeplayer`. Bundle `FreesoundGHB.sf2` and `Clicks/click.wav` by name, never by wildcard.
- No new third-party dependencies. No Sparkle or Ko-fi link on iOS.
- No layout decision reads device type, orientation or hinge angle.
- Don't touch `site/`, the v1.11.0 tag, or the untracked files `ZZCepxProbeTests.swift`, `not enough to change.mp3`, `.superpowers/`. Stage by path. Never push.
- Every task ends with the full Mac suite passing: `swift build --build-tests && swift test --skip-build --no-parallel` (parallel runs crash in CoreAudio while loading a SoundFont during export; known before this work).

## Review Focus

- **A pack changed on another device while open and edited here** → both versions survive as two sets (Task 6).
- **A zip whose entries use `../` or an absolute path, or claim a huge size** → refused, nothing written outside the folder (Task 1).
- **A `.pipeset` opened without its tunes** → a clear message, never a set of blank rows (Task 5).
- **Headphones pulled out, or a call arriving, during a count-in** → pauses, and Play starts the count-in again (Task 7).
- **Two different files with the same name imported from two apps** → both kept, the second numbered (Task 5).

---

### Task 1: One zip reader and writer

**Files:** Create `Sources/PipePlayer/Models/ZipArchive.swift` (moves in Task 2). Modify `Parsers/MXLArchiveReader.swift`, `Parsers/TuneMetadataEditor.swift`, `Models/SetPackage.swift`. Test `Tests/PipePlayerTests/ZipArchiveTests.swift`.

**Interfaces — produces:**

```swift
struct ZipArchive {
    struct Entry { var path: String; var isDirectory: Bool }
    enum ZipError: LocalizedError { case notAZip, damaged, unsupported, unsafePath(String), tooLarge }
    static let maxUnpackedSize = 200 * 1024 * 1024
    init(data: Data) throws
    var entries: [Entry] { get }
    func contents(of path: String) throws -> Data      // checks CRC
    func extractAll(to folder: URL) throws
    func replacing(_ path: String, with data: Data) throws -> Data  // other entries copied byte for byte
    static func archive(folder: URL) throws -> Data    // one top-level folder, like ditto --keepParent
}
```

Raw deflate through `COMPRESSION_ZLIB`; methods 0 and 8; read sizes from the central directory, since `ditto` writes data descriptors. UTF-8 names. Skip `__MACOSX`.

- [ ] Failing tests: `readsWhatDittoWrites`, `readsWhatZipWrites`, `dittoReadsWhatWeWrite` (the tests may run the tools), `unicodeNamesRoundTrip`, `emptyFileRoundTrips`, `refusesParentPaths`, `refusesAbsolutePaths`, `refusesOversizedEntry`, `truncatedFileThrows`, `badChecksumThrows`, `replacingLeavesOtherEntriesIdentical`.
- [ ] Implement `ZipArchive`; tests pass.
- [ ] Switch the three callers over and delete every `Process` use in them. Existing `SetPackageTests`, `MusicXMLParserTests`, `TuneMetadataEditorTests` pass unchanged. `grep -rn "Process()" Sources` prints nothing.
- [ ] Commit.

### Task 2: Split out PipePlayerCore

**Files:** Modify `Package.swift`; move `Parsers/ Music/ Models/ SpokenText.swift RecentTunes.swift` and `Audio/*` except `MIDIOutputManager`, `AudioUnitCatalog` to `Sources/PipePlayerCore/`. Create Mac-side `AppState+Panels.swift`, `PlaybackEngine+Plugins.swift`, `NowPlaying+Window.swift`. Tests gain `@testable import PipePlayerCore`.

**Interfaces — produces:**

- `AppState.host: AnyObject?` (weak); the Mac app reads it as `window`. Panels become Mac extensions.
- `NowPlayingController.register(_ engine: PlaybackEngine)` and `broughtToFront(_ engine: PlaybackEngine)`; the Mac app observes key windows and calls the second.
- In the core, plugin hosting, MIDI Out and the General MIDI bank are inside `#if os(macOS)`. Files they need stay with them.
- `PlaybackEngine.startsAudioOnPlay: Bool` — true on iOS: `init` doesn't start `AVAudioEngine`, `play()` and `exportAudio` do.
- `SoundSettings` on iOS uses `Bundle.main`'s SoundFont in place.
- `AppState.setListItems` is not added; views keep reading `setList` and `segmentTitles`.

- [ ] Add the target, move the files, widen access. One commit per folder moved, suite green each time.
- [ ] Test `engineDoesNotStartUntilPlayWhenAsked`.
- [ ] `swift build --triple arm64-apple-ios18.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" --target PipePlayerCore` succeeds.
- [ ] `./package_app.sh && scripts/check_bundle.sh dist/PipePlayer.app` passes in the worktree, and the app opens and plays a tune.
- [ ] Commit.

### Task 3: An iOS app that launches and plays

**Files:** Create `Sources/PipePlayerMobile/MobileApp.swift`, `iOS/PipePlayer.xcodeproj` (shared scheme `PipePlayerMobile`), `iOS/App/{main.swift,Info.plist,PipePlayer.entitlements,PrivacyInfo.xcprivacy,Assets.xcassets}`. Modify `.gitignore` (`!iOS/PipePlayer.xcodeproj`), `Package.swift`, `.github/workflows/ci.yml`.

**Interfaces — produces:** `public struct PipePlayerScene: Scene { public init() }`.

Info.plist: the Mac's document types and type declarations, `UIBackgroundModes = audio`, `UILaunchScreen`, all four iPad orientations, `LSSupportsOpeningDocumentsInPlace = YES`, `UIFileSharingEnabled = YES`, `NSUbiquitousContainers` for `iCloud.com.brokosz.pipeplayer` (public, name "PipePlayer"). Privacy manifest: no tracking, no collection, reasons for UserDefaults and file timestamps. The iCloud entitlement applies to device builds only, so simulator builds need no signing.

- [ ] Script check `scripts/check_ios_bundle.sh <app>`: bundle ID, the keys above, exactly one `.sf2`, `Clicks/click.wav`, no Sparkle. Write it first; it fails.
- [ ] Create the project. It builds for the simulator and the check passes.
- [ ] Launch with a tune opened by URL; it plays (engine state and moving clock).
- [ ] CI step: build the scheme for `generic/platform=iOS Simulator`.
- [ ] Commit.

### Task 4: Which layout a space gets

**Files:** Create `Sources/PipePlayerMobile/Logic/PracticeLayout.swift`. Test `Tests/PipePlayerMobileTests/PracticeLayoutTests.swift`.

```swift
package enum FoldAxis { case horizontal, vertical }   // direction the fold line runs
package struct PracticeLayout: Equatable {
    package var showsSidebar: Bool
    package var split: Split            // .none, .topAndBottom, .sideBySide
    package var showsInlineSetList: Bool
    package static func forSpace(_ size: CGSize, fold: FoldAxis?, sidebarHidden: Bool) -> PracticeLayout
}
```

Rules: a sidebar needs width ≥ 700 and height ≥ 500, no active fold unless vertical, and not hidden. A horizontal fold gives `.topAndBottom`. A vertical fold with the sidebar hidden gives `.sideBySide`. Height < 500 with width > height gives `.sideBySide`. The inline set list needs one column, no split, height ≥ 760.

- [ ] Failing test, one case per spec row: 402×874; 466×678; 669×951 with horizontal fold; 951×669 flat, sidebar shown and hidden; 951×669 vertical fold, hidden; 874×402; 1032×1376; 1376×1032; 507×1032 (iPad split).
- [ ] Implement; pass; commit.

### Task 5: Library and importing

**Files:** Create `Sources/PipePlayerMobile/Logic/{LibraryFolder,Library,Importer,TuneMemory}.swift`. Tests beside them.

```swift
package enum LibraryItemKind { case tune, set }
package struct LibraryItem: Identifiable, Equatable { url, name, folder: String?, kind, isDownloaded }
@MainActor package final class Library: ObservableObject {
    package init(root: URL)
    @Published package private(set) var items: [LibraryItem]
    package func refresh()
    package func matching(_ search: String) -> [LibraryItem]
    package func delete(_ item: LibraryItem) throws
}
package enum Importer {
    enum ImportError: LocalizedError { case setWithoutTunes(String), unsupported(String) }
    static func importFile(at url: URL, into root: URL) throws -> URL
}
```

`LibraryFolder` returns the iCloud container's `Documents`, or the app's `Documents` when there isn't one. `TuneMemory` keeps tempo, mutes, harmonies and instrument per library path in `UserDefaults`.

- [ ] Failing tests: `listsSubfoldersWithTheirNames`, `ignoresOtherFiles`, `searchIgnoresCaseAndAccents`, `importCopies`, `importingTheSameContentsReturnsTheExistingFile`, `importingADifferentFileOfTheSameNameNumbersIt`, `aFileAlreadyInTheLibraryIsUsedInPlace`, `aPipesetWithItsTunesBecomesAPack`, `aPipesetWithoutItsTunesIsRefused` (message names Export Set…), `memoryRestoresTempoMutesAndHarmonies`.
- [ ] Implement; pass; commit.

### Task 6: A set changed in two places

**Files:** Create `Sources/PipePlayerCore/Models/FileVersion.swift`; modify `AppState.swift`; Mac app calls `checkForOutsideChanges()` when its window becomes key; mobile calls it on file change and on becoming active. Test `Tests/PipePlayerTests/OutsideChangeTests.swift`.

```swift
package struct FileVersion: Equatable { package static func of(_ url: URL) throws -> FileVersion }  // SHA-256 of contents
extension AppState {
    package func checkForOutsideChanges()          // reloads; waits while playing
    package static var deviceName: String          // "Mac", "iPhone", "iPad"
}
```

Reads and writes go through `NSFileCoordinator`. Copy name: `<set> (from <deviceName>)`, numbered if taken. iCloud's own unresolved versions become copies the same way.

- [ ] Failing tests: `outsideChangeReloadsAndKeepsThePlace`, `outsideChangeWaitsWhilePlaying`, `savingOverAnOutsideChangeKeepsBoth`, `ourOwnSaveIsNotAnOutsideChange`, `aSecondClashGetsItsOwnName`, `aLockedSetStillReloads`, `aDeletedFileIsNotRecreatedSilently`.
- [ ] Implement; pass, including every existing set test; commit.

### Task 7: Audio session, lock screen, interruptions

**Files:** Create `Sources/PipePlayerMobile/Logic/AudioInterruptions.swift` (UI-free rules) and `AudioSession.swift` (`#if os(iOS)`). Modify core `NowPlayingController`, `PlaybackEngine`.

```swift
package enum AudioEvent { case interruptionBegan, interruptionEnded(shouldResume: Bool), outputDisconnected, systemReset }
@MainActor package final class AudioInterruptions { package init(engine: PlaybackEngine); package func handle(_ event: AudioEvent) }
extension PlaybackEngine { package func restartAudio() ; package func seekToNextTune() ; package func seekToPreviousTune() }
```

Lock screen: a set enables next/previous tune, a single tune ±10 seconds, both allow dragging the position. The Mac's media keys keep their ±10 seconds.

- [ ] Failing tests: `interruptionPausesAndResumesOnlyWhenAllowed`, `aPausedTuneStaysPausedAfterACall`, `disconnectPausesAndNeverResumes`, `interruptionDuringCountInStartsItAgain`, `systemResetKeepsThePlace`, `nextTuneAtTheEndDoesNothing`, `previousTuneGoesToThisOnesStartFirst`.
- [ ] Implement; pass; commit.

### Task 8: Practice screen

**Files:** Create `Sources/PipePlayerMobile/Views/`: `PracticeScreen`, `PartsBar`, `TimeSlider`, `TempoControl`, `TransportRow`, `ModeToggles`, `VoiceMutes`, `SetTuneList`, `MetronomeOptions`, `MoreMenu`, `TuneDetailsForm`, `FoldLayout`. Test `HoldRepeat` and tempo clamping in `Tests/PipePlayerMobileTests/TempoStepTests.swift`.

`FoldLayout` reads the fold from `GeometryProxy.reservedRegions` and places content with `ArrangementView`; below iOS 27.1 it reports no fold.

- [ ] Failing tests: `holdStepsFasterOverTime`, `tempoStaysWithin20To248`.
- [ ] Build the views to the spec's Screens and Accessibility sections; touch-and-hold actions repeated in ⋯ and as VoiceOver actions.
- [ ] Look at it on iPhone with a tune and a set. Read the accessibility tree: every control has a name and value.
- [ ] Commit.

### Task 9: Library screen, sidebar and editing sets

**Files:** Create `Views/{RootView,LibraryScreen,ImportButton,ExportSheet}.swift`; wire `.onOpenURL`, `.fileImporter`, `ShareLink`, the iCloud move offer and the awake-while-playing setting.

`RootView` owns one `AppState` above every layout, so a size change never rebuilds the engine. The sidebar's hidden state is `@AppStorage("sidebarHidden")`.

- [ ] Build: search, recents, +, swipe to delete with "This removes it from every device.", set rows with reorder, remove, harmonies, rename, lock.
- [ ] Check in the simulator that the sidebar's edge meets the fold on the open Duo; set its width from the reserved region if not.
- [ ] Commit.

### Task 10: Check everything, update the docs

- [ ] Simulator, by looking: iPhone; Duo closed, half open, open; iPad. On each: open and play a tune and a set, sidebar shown and hidden, light and dark, largest text. Open and close the Duo mid-tune: the clock keeps moving. Put the Duo back as it was.
- [ ] Mac: full suite with `--no-parallel`, as CI runs it; `package_app.sh`; bundle check; open, play and export.
- [ ] Update `README.md`, `DEVELOPMENT.md`, `ROADMAP.md`. Not `site/`.
- [ ] Review the whole branch diff; fix what it finds.
- [ ] Commit. Report what still needs a real device. Don't push.
