import Foundation
import Combine
import SwiftUI // for moving a list's rows

/// One tab's tune and `PlaybackEngine` — shared between `ContentView` and
/// the File menu commands (which live at the Scene level, outside the view
/// hierarchy, so they need a reference to the same state rather than
/// view-local `@State`). The recent-files list is app-wide: `RecentTunes`.
@MainActor
package final class AppState: ObservableObject {
    @Published package private(set) var voices: [Voice] = []
    @Published package var errorMessage: String?
    /// The file this window's tune came from — what `ContentView` persists
    /// so the tab can reopen it after a relaunch.
    /// The file this tab shows: a tune, a `.pipeset`, or a `.pipepack`.
    @Published package private(set) var currentURL: URL?
    /// For a `.pipepack`, where its set is unpacked (see `SetPackage`).
    private var cachedSetURL: URL?
    /// What a set's relative paths are relative to: the unpacked copy of a
    /// pack, else the set file itself.
    private var setBaseURL: URL? { cachedSetURL ?? currentURL }
    package var isPack: Bool { currentURL?.pathExtension.lowercased() == SetPackage.fileExtension }

    /// The primary voice's tune — drives the window title. For a multi-voice
    /// MusicXML harmony arrangement this is the first `<part>` (conventionally
    /// the melody); every voice still contributes audio via `engine`,
    /// independent of what's shown here.
    package var tune: Tune? { voices.first?.tune }

    /// What's showing this state: on the Mac, its window (see `window`).
    package weak var host: AnyObject?

    package let engine = PlaybackEngine()
    package let recents: RecentTunes
    private let permissions: FilePermissions

    package init(recents: RecentTunes = .shared, permissions: FilePermissions = .shared) {
        self.recents = recents
        self.permissions = permissions
        OpenTabs.shared.register(self)
        NowPlayingController.shared.register(engine)
        engine.onSegmentTempoChange = { [weak self] index, tempo in
            MainActor.assumeIsolated { self?.segmentTempoChanged(index, tempo) }
        }
        // `$state` announces before the change, so look on the next turn.
        stateWatch = engine.$state.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isReloadWaiting, self.engine.state != .playing else { return }
                self.checkForOutsideChanges()
            }
        }
    }

    /// True for a tab with nothing in it — no tune and no set — which a
    /// newly opened file may take over.
    package var isEmptyTab: Bool { tune == nil && !isSet }

    /// A set with tunes in it that isn't in any file, so it's nowhere but here.
    package var isUnsavedSet: Bool { currentURL == nil && setList?.entries.isEmpty == false }

    /// `addToRecents: false` is for restoring a tab's tune on relaunch —
    /// reopening every restored tab shouldn't reshuffle Open Recent into
    /// whatever order the windows happened to come back in.
    package func open(url: URL, addToRecents: Bool = true) {
        if url.pathExtension.lowercased() == SetList.fileExtension {
            openSet(url: url, addToRecents: addToRecents)
            return
        }
        if url.pathExtension.lowercased() == SetPackage.fileExtension {
            openPack(url: url, addToRecents: addToRecents)
            return
        }
        do {
            let loadedVoices = try TuneFileLoader.loadVoices(from: url)
            let alignedVoices = VoiceAligner.align(loadedVoices)
            setList = nil
            setHarmonyOwners = [:]
            melodyVoices = alignedVoices
            harmonies = []
            nextHarmonyNumber = 0
            voices = alignedVoices
            engine.load(voices: alignedVoices)
            cachedSetURL = nil
            currentURL = url
            if addToRecents { recents.add(url) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Tune details

    /// Changes the open tune's title, composer or type in its file (see
    /// `TuneMetadataEditor`) and reloads it, carrying on from the same
    /// place at the same tempo. Single tunes only: a tune in a set may be
    /// in other sets too.
    package func setTuneInfo(_ field: TuneMetadataEditor.Field, to value: String) throws {
        guard !isSet, let url = currentURL, let tune = melodyVoices.first?.tune else { return }
        let old: String?
        switch field {
        case .title: old = tune.title
        case .composer: old = tune.composer
        case .type: old = tune.typeText
        }
        let new = value.trimmingCharacters(in: .whitespaces)
        guard new != (old ?? "") else { return }
        try TuneMetadataEditor.set(field, to: new, old: old, in: url)
        melodyVoices = VoiceAligner.align(try TuneFileLoader.loadVoices(from: url))
        reloadVoices()
    }

    /// The library gave the tune at `url` a new title.
    package func titleChanged(in url: URL) {
        guard !isSet, currentURL?.isSameFile(as: url) == true else { return }
        rereadTuneInfo()
    }

    /// Loads the tune again if its title, composer or type isn't what's in
    /// its file now.
    private func rereadTuneInfo() {
        guard let url = currentURL, let tune = melodyVoices.first?.tune, let loaded = try? TuneFileLoader.loadVoices(from: url),
              let now = loaded.first?.tune, (now.title, now.composer, now.typeText) != (tune.title, tune.composer, tune.typeText) else { return }
        melodyVoices = VoiceAligner.align(loaded)
        reloadVoices()
    }

    // MARK: - Harmony

    /// The tune's own voices, before any added harmony.
    private var melodyVoices: [Voice] = []
    /// Harmony files added to this tab, each with the voices it produced.
    private var harmonies: [(url: URL, voices: [Voice])] = [] {
        didSet { harmonyURLs = harmonies.map(\.url) }
    }
    private var nextHarmonyNumber = 0

    /// The files added as harmony, in order — what `ContentView` persists.
    @Published package private(set) var harmonyURLs: [URL] = []

    /// Adds each file's voices to the tune, fitted to the melody part by
    /// part (`VoiceAligner.fit`). Playback carries on from the same place,
    /// at the same tempo, with existing mutes kept. A file that won't load
    /// is reported and skipped.
    package func addHarmony(urls: [URL]) {
        if isSet {
            let index = engine.currentSegmentIndex
            if segmentEntryIDs.indices.contains(index) {
                addHarmony(urls: urls, toEntry: segmentEntryIDs[index])
            }
            return
        }
        guard let melody = melodyVoices.first?.tune else { return }
        var added = false
        for url in urls {
            do {
                let loaded = try TuneFileLoader.loadVoices(from: url)
                let fileName = url.deletingPathExtension().lastPathComponent
                let number = nextHarmonyNumber
                nextHarmonyNumber += 1
                let voices = loaded.map { voice in
                    Voice(
                        id: "harmony-\(number)-\(voice.id)",
                        name: loaded.count > 1 ? "\(fileName) – \(voice.name)" : fileName,
                        tune: VoiceAligner.fit(voice.tune, to: melody)
                    )
                }
                // The same file again replaces it (picks up any edits)
                // rather than doubling it.
                if let existing = harmonies.firstIndex(where: { $0.url.isSameFile(as: url) }) {
                    harmonies[existing] = (url, voices)
                } else {
                    harmonies.append((url, voices))
                }
                added = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        if added { reloadVoices() }
    }

    /// Removes the harmony file `voiceID` came from — all of its voices.
    package func removeHarmony(voiceID: String) {
        if let owner = setHarmonyOwners[voiceID] {
            guard unlocked() else { return }
            setList?.removeHarmony(at: owner.index, fromEntry: owner.entry)
            setChanged()
            return
        }
        guard let index = harmonies.firstIndex(where: { $0.voices.contains { $0.id == voiceID } }) else { return }
        harmonies.remove(at: index)
        reloadVoices()
    }

    package func isHarmony(_ voiceID: String) -> Bool {
        setHarmonyOwners[voiceID] != nil || harmonies.contains { $0.voices.contains { $0.id == voiceID } }
    }

    private func reloadVoices() {
        let tempo = engine.tempo
        let mutes = engine.mutedVoiceIDs
        let time = engine.currentTime
        let wasPlaying = engine.state == .playing
        let combined = melodyVoices + harmonies.flatMap(\.voices)
        voices = combined
        engine.load(voices: combined)
        if engine.tempo != tempo { engine.tempo = tempo }
        // With the harmony gone there's no mute row to undo a muted melody
        // with — it would leave a silent tab — so mutes go with the last one.
        for id in mutes where !harmonies.isEmpty && combined.contains(where: { $0.id == id }) {
            engine.setVoiceMuted(id: id, muted: true)
        }
        engine.seek(to: time)
        if wasPlaying { engine.play() }
    }

    // MARK: - Sets

    /// The set this tab holds, if it holds one rather than a single tune.
    @Published package private(set) var setList: SetList?
    package var isSet: Bool { setList != nil }
    /// The set is locked against edits (`SetList.isLocked`).
    package var isSetLocked: Bool { setList?.isLocked == true }

    /// Locks or unlocks the set and saves that. Tempo changes made while
    /// locked weren't saved and still aren't: unlocking doesn't keep them.
    package func setSetLocked(_ locked: Bool) {
        guard setList != nil, setList?.isLocked != locked else { return }
        setList?.isLocked = locked
        writeSet()
    }

    /// False, with a message, when the set is locked. Backs up the
    /// disabled controls for routes that aren't (drops, the menu bar).
    private func unlocked() -> Bool {
        guard isSetLocked else { return true }
        errorMessage = "The set is locked. Click the padlock to unlock it."
        return false
    }
    /// What an export is called: the set (it holds every tune), or the tune.
    package var exportName: String { setList?.name ?? engine.currentTitle ?? "Export" }
    /// Why an entry isn't playing (file missing, won't parse), by entry id.
    @Published package private(set) var entryProblems: [UUID: String] = [:]
    /// The set's files that are there but that the sandbox won't open yet
    /// (see `FilePermissions`).
    @Published package private(set) var blockedFiles: [URL] = []

    /// Asks for the folder the blocked files are in, and tries them again.
    package func allowAccess() {
        guard !blockedFiles.isEmpty, let set = setList else { return }
        let folder = FilePermissions.folder(holding: blockedFiles)
        guard let chosen = permissions.askForFolder?(
            folder, "PipePlayer needs permission to open the tunes in “\(set.name)”. Choose the folder they're in."
        ) else { return }
        permissions.remember(chosen)
        reloadSet()
    }

    /// Titles of the tunes that loaded, in play order — one per segment.
    @Published package private(set) var segmentTitles: [String] = []
    /// The entry behind each loaded segment (problem entries are skipped).
    private var segmentEntryIDs: [UUID] = []
    /// Which entry, and which of its harmonies, each set harmony voice is.
    private var setHarmonyOwners: [String: (entry: UUID, index: Int)] = [:]
    /// Harmony names per entry, for the list ("(missing)" when not found).
    private var entryHarmonyNames: [UUID: [String]] = [:]

    /// Removes one of a tune's harmonies by position — also how a harmony
    /// whose file has gone missing (and so has no voice) gets cleared.
    package func removeHarmony(at index: Int, fromEntry id: UUID) {
        guard unlocked() else { return }
        setList?.removeHarmony(at: index, fromEntry: id)
        setChanged()
    }

    package func harmonyNames(ofEntry id: UUID) -> [String] {
        entryHarmonyNames[id] ?? []
    }

    /// Adds harmony files to one tune of the set and saves. A file that
    /// won't load is reported and not added.
    package func addHarmony(urls: [URL], toEntry id: UUID) {
        guard isSet, unlocked() else { return }
        var added = false
        for url in urls {
            do {
                _ = try TuneFileLoader.loadVoices(from: url)
                permissions.remember(url)
                setList?.addHarmony(url, toEntry: id, relativeTo: setBaseURL)
                added = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        if added { setChanged() }
    }

    /// Saves this tune and its harmonies as a one-tune set — a pairing that
    /// reopens together — and turns the tab into that set.
    package func saveTuneAsSet(to url: URL) throws {
        guard !isSet, let tuneURL = currentURL else { return }
        var set = SetList(name: url.deletingPathExtension().lastPathComponent, entries: [])
        set.append(tuneURL, relativeTo: url)
        set.entries[0].tempo = tempoOverride
        for harmony in harmonyURLs {
            set.addHarmony(harmony, toEntry: set.entries[0].id, relativeTo: url)
        }
        for file in [tuneURL] + harmonyURLs { permissions.remember(file) }
        try set.write(to: url)
        openSet(url: url, addToRecents: true)
    }

    /// Turns this tune tab into an untitled set holding the tune — with its
    /// harmonies and tempo — followed by `urls`. Nothing is saved until the
    /// set is (⌘S).
    package func makeSet(adding urls: [URL] = []) {
        guard !isSet, let tuneURL = currentURL else { return }
        var set = SetList(name: "Untitled Set", entries: [])
        set.append(tuneURL, relativeTo: nil)
        set.entries[0].tempo = tempoOverride
        for harmony in harmonyURLs {
            set.addHarmony(harmony, toEntry: set.entries[0].id, relativeTo: nil)
        }
        for url in urls { set.append(url, relativeTo: nil) }
        for file in [tuneURL] + harmonyURLs + urls { permissions.remember(file) }
        resetForSet(set, url: nil)
    }

    /// A new, empty, untitled set in this tab.
    package func newSet() {
        resetForSet(SetList(name: "Untitled Set", entries: []), url: nil)
    }

    /// Restores an untitled set (from the tab's saved state).
    package func restoreUntitledSet(_ set: SetList) {
        resetForSet(set, url: nil)
    }

    private func openSet(url: URL, addToRecents: Bool) {
        do {
            resetForSet(try SetList.load(from: url), url: url)
            guard addToRecents else { return }
            recents.add(url)
            // Next turn: the panel would hold up whatever is opening this.
            if !blockedFiles.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.allowAccess() }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Opens a `.pipepack` from its unpacked copy; the pack stays the
    /// document, so edits are saved back into it.
    private func openPack(url: URL, addToRecents: Bool) {
        do {
            let cached = try SetPackage.open(url)
            resetForSet(try Self.set(inPack: url, cached: cached), url: url, cachedSetURL: cached)
            if addToRecents { recents.add(url) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Named after the pack, which may have been renamed without being opened.
    private static func set(inPack url: URL, cached: URL) throws -> SetList {
        var set = try SetList.load(from: cached)
        set.name = url.deletingPathExtension().lastPathComponent
        return set
    }

    private func resetForSet(_ set: SetList, url: URL?, cachedSetURL: URL? = nil) {
        flushPendingSave()
        engine.stop()
        voices = []
        melodyVoices = []
        harmonies = []
        setList = set
        self.cachedSetURL = cachedSetURL
        currentURL = url
        noteVersion()
        reloadSet()
    }

    package func addToSet(urls: [URL]) {
        guard setList != nil, unlocked() else { return }
        for url in urls {
            permissions.remember(url)
            setList?.append(url, relativeTo: setBaseURL)
        }
        setChanged()
    }

    package func removeFromSet(id: UUID) {
        guard unlocked() else { return }
        setList?.entries.removeAll { $0.id == id }
        setChanged()
    }

    package func moveSetEntries(from source: IndexSet, to destination: Int) {
        guard unlocked() else { return }
        setList?.entries.move(fromOffsets: source, toOffset: destination)
        setChanged()
    }

    /// Move Up (-1) and Move Down (1): reordering without dragging.
    package func canMoveSetEntry(_ id: UUID, by offset: Int) -> Bool {
        guard !isSetLocked, let entries = setList?.entries,
              let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        return entries.indices.contains(index + offset)
    }

    package func moveSetEntry(_ id: UUID, by offset: Int) {
        guard canMoveSetEntry(id, by: offset),
              let index = setList?.entries.firstIndex(where: { $0.id == id }) else { return }
        // `move` counts places before the entry is lifted out.
        moveSetEntries(from: [index], to: offset > 0 ? index + offset + 1 : index + offset)
    }

    /// Saves the set to `url` — the first save of an untitled set, or a
    /// save elsewhere. Later edits save there automatically.
    package func saveSet(to url: URL) throws {
        guard var set = setList else { return }
        set.rebase(to: url, from: setBaseURL)
        set.name = url.deletingPathExtension().lastPathComponent
        try set.write(to: url)
        setList = set
        currentURL = url
        cachedSetURL = nil
        noteVersion()
        recents.add(url)
    }

    package enum RenameError: LocalizedError {
        case emptyName
        case badCharacters
        case nameTaken(String)
        case notAllowed(String)

        package var errorDescription: String? {
            switch self {
            case .emptyName: return "A set needs a name."
            case .badCharacters: return "A set's name can't contain “/” or “:”."
            case .nameTaken(let name): return "There's already a set called “\(name)” in that folder."
            case .notAllowed(let folder): return "PipePlayer needs permission to change the folder “\(folder)” to rename the set."
            }
        }
    }

    /// Renames the set, and its file when it has one: `Name.pipeset` (or
    /// `Name.pipepack`) in the same folder, so the tunes' relative paths
    /// still hold. An untitled
    /// set just takes the name, which its first save then offers.
    package func renameSet(to newName: String) throws {
        guard var set = setList else { return }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw RenameError.emptyName }
        guard !name.contains("/"), !name.contains(":") else { throw RenameError.badCharacters }
        guard name != set.name else { return }
        guard unlocked() else { return }

        if let oldURL = currentURL {
            let newURL = oldURL.deletingLastPathComponent().appendingPathComponent("\(name).\(oldURL.pathExtension)")
            let fm = FileManager.default
            let folder = oldURL.deletingLastPathComponent()
            guard permissions.allowChanges(in: folder, reason: "PipePlayer needs permission to rename “\(set.name)”. Choose the folder it's in.") else {
                throw RenameError.notAllowed(folder.lastPathComponent)
            }
            let caseOnly = newURL.path.lowercased() == oldURL.path.lowercased()
            if fm.fileExists(atPath: newURL.path), !caseOnly, !newURL.isSameFile(as: oldURL) {
                throw RenameError.nameTaken(name)
            }
            try FileAccess.move(oldURL, to: newURL)
            set.name = name
            setList = set
            currentURL = newURL
            recents.replace(oldURL, with: newURL)
            writeSet()
        } else {
            set.name = name
            setList = set
        }
    }

    /// Whether the open file, or a harmony, is `url` or somewhere in it.
    package func isUsing(_ url: URL) -> Bool {
        ([currentURL].compactMap { $0 } + harmonyURLs).contains { $0.moved(from: url, to: url) != nil }
    }

    /// The library moved or renamed a file or folder. Whatever's open from
    /// it carries on from the new place.
    package func fileMoved(from old: URL, to new: URL) {
        recents.moved(from: old, to: new)
        let harmonies = harmonies.map { (url: $0.url.moved(from: old, to: new) ?? $0.url, voices: $0.voices) }
        if harmonies.map(\.url) != self.harmonies.map(\.url) { self.harmonies = harmonies }
        guard let url = currentURL?.moved(from: old, to: new) else { return }
        let wasLoose = isSet && !isPack
        currentURL = url
        guard isSet else { return }
        setList?.name = url.deletingPathExtension().lastPathComponent
        guard wasLoose else { return }
        // The library wrote this file: a loose set's name is in it, and
        // moving one to another folder makes it a pack.
        if isPack, let cached = try? SetPackage.open(url), let set = try? Self.set(inPack: url, cached: cached) {
            cachedSetURL = cached
            setList = set
            reloadSet()
        }
        noteVersion()
    }

    /// Writes the set and all its tunes and harmonies to a `.pipepack`
    /// (see `SetPackage`), ready to send; double-clicking it opens the set.
    package func exportSetPackage(to url: URL) throws {
        guard let set = setList else { return }
        let missing = try SetPackage.create(from: set, relativeTo: setBaseURL, at: url)
        if !missing.isEmpty {
            errorMessage = "Exported without these, which couldn't be found: \(missing.joined(separator: ", "))"
        }
    }

    /// The segment an entry plays as, or nil when it has a problem.
    package func segmentIndex(ofEntry id: UUID) -> Int? {
        segmentEntryIDs.firstIndex(of: id)
    }

    private func setChanged() {
        reloadSet()
        writeSet()
    }

    private func writeSet() {
        let known = fileVersion
        if known != nil, isSet, let old = currentURL, !FileManager.default.fileExists(atPath: old.path), let now = whereFileWent() {
            fileMoved(from: old, to: now)
        }
        guard var set = setList, var url = currentURL else { return }
        var message: String?
        if let known {
            if !FileManager.default.fileExists(atPath: url.path) {
                message = "“\(set.name)” had been deleted or moved somewhere else. It's saved again here, with your change."
            } else if let now = try? FileVersion(of: url), now != known {
                let original = set.name
                _ = permissions.allowChanges(
                    in: url.deletingLastPathComponent(),
                    reason: "“\(original)” was also changed somewhere else. To save yours beside it, choose the folder it's in."
                )
                url = SetConflict.copyURL(for: url, from: Self.deviceName)
                set.name = url.deletingPathExtension().lastPathComponent
                message = "“\(original)” was also changed somewhere else. That version is untouched, and yours is saved as “\(set.name)”."
            }
        }
        do {
            // Its folder may have gone with it.
            let folder = url.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileAccess.write(folder) { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
            }
            try FileAccess.write(url, options: .forReplacing) { url in
                if isPack, let cached = cachedSetURL {
                    let saved = try SetPackage.save(set, relativeTo: cached, to: url)
                    set = saved.set
                    cachedSetURL = saved.url
                } else {
                    try set.write(to: url)
                }
            }
            setList = set
            if currentURL != url {
                currentURL = url
                recents.add(url)
            }
            isReloadWaiting = false
            noteVersion()
            if let message { errorMessage = message }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Changes made somewhere else

    /// What this device's copy is called when a set was changed in two
    /// places. The iPhone and iPad app sets its own.
    package static var deviceName = "Mac"

    /// What the set's file held when it was last read or written here.
    private var fileVersion: FileVersion?
    /// The file changed while a tune was playing.
    private var isReloadWaiting = false
    private var stateWatch: AnyCancellable?

    /// Finds the set's file if it, or its folder, is moved or renamed.
    private var fileBookmark: Data?

    private func noteVersion() {
        fileVersion = currentURL.flatMap { try? FileVersion(of: $0) }
        fileBookmark = currentURL.flatMap { try? $0.bookmarkData() }
    }

    /// Where Finder or another device moved the set's file. Nil when it's
    /// been deleted, which the Trash counts as.
    private func whereFileWent() -> URL? {
        var isStale = false
        guard let fileBookmark, let old = currentURL,
              let url = try? URL(resolvingBookmarkData: fileBookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &isStale),
              url.pathExtension.lowercased() == old.pathExtension.lowercased(),
              !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        // Without the /private the system puts before /var.
        return url.resolvingSymlinksInPath()
    }

    /// Loads the set again if something else has changed its file, keeping
    /// the place. While it's playing, that waits for a pause. Changes made
    /// here and not yet saved become a second set (see `writeSet`). A single
    /// tune's title, composer and type are looked at again the same way.
    package func checkForOutsideChanges() {
        guard let url = currentURL else { return }
        guard isSet else {
            isReloadWaiting = engine.state == .playing
            if !isReloadWaiting { rereadTuneInfo() }
            return
        }
        SetConflict.keepICloudConflicts(of: url)
        guard let now = try? FileVersion(of: url), now != fileVersion else {
            isReloadWaiting = false
            return
        }
        if pendingPackSave != nil {
            flushPendingSave()
            return
        }
        guard engine.state != .playing else {
            isReloadWaiting = true
            return
        }
        isReloadWaiting = false
        do {
            // One that's only half arrived won't load: keep what's here, and
            // look again next time.
            if isPack {
                let cached = try SetPackage.open(url)
                setList = try Self.set(inPack: url, cached: cached)
                cachedSetURL = cached
            } else {
                setList = try SetList.load(from: url)
            }
            fileVersion = now
            reloadSet()
        } catch {}
    }

    /// Rebuilds the engine's segments from the set. Playback stays at the
    /// same spot in the tune that was playing if that tune is still there;
    /// otherwise it goes back to the start.
    private func reloadSet() {
        guard let set = setList else { return }
        let wasPlaying = engine.state == .playing
        let index = engine.currentSegmentIndex
        let playingID = segmentEntryIDs.indices.contains(index) ? segmentEntryIDs[index] : nil
        let offset = engine.segmentStarts.indices.contains(index) ? engine.currentTime - engine.segmentStarts[index] : 0

        var segments: [PlaybackSegment] = []
        var ids: [UUID] = []
        var titles: [String] = []
        var problems: [UUID: String] = [:]
        var owners: [String: (entry: UUID, index: Int)] = [:]
        var harmonyNames: [UUID: [String]] = [:]
        var blocked: [URL] = []
        for entry in set.entries {
            guard let url = set.url(for: entry, relativeTo: setBaseURL) else {
                problems[entry.id] = "File not found"
                continue
            }
            guard permissions.unlock(url) else {
                blocked.append(url)
                problems[entry.id] = "PipePlayer needs permission to open this"
                continue
            }
            do {
                // Ids carry the entry so mutes stay with one tune of the set.
                let melody = VoiceAligner.align(try TuneFileLoader.loadVoices(from: url)).map {
                    Voice(id: "\(entry.id)-\($0.id)", name: $0.name, tune: $0.tune, displayTempoScaleFactor: $0.displayTempoScaleFactor)
                }
                guard let first = melody.first else { throw TuneFileLoaderError.unsupportedExtension(url.pathExtension) }
                var voices = melody
                var names: [String] = []
                for (h, ref) in entry.harmonies.enumerated() {
                    let fallbackName = ref.relativePath.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? "Harmony"
                    // A harmony that's gone doesn't stop the tune.
                    let harmonyURL = set.url(for: ref, relativeTo: setBaseURL)
                    if let harmonyURL, !permissions.unlock(harmonyURL) { blocked.append(harmonyURL) }
                    guard let harmonyURL, let loaded = try? TuneFileLoader.loadVoices(from: harmonyURL) else {
                        names.append("\(fallbackName) (missing)")
                        continue
                    }
                    let fileName = harmonyURL.deletingPathExtension().lastPathComponent
                    names.append(fileName)
                    for voice in loaded {
                        let id = "\(entry.id)-h\(ref.id)-\(voice.id)"
                        owners[id] = (entry.id, h)
                        voices.append(Voice(
                            id: id,
                            name: loaded.count > 1 ? "\(fileName) – \(voice.name)" : fileName,
                            tune: VoiceAligner.fit(voice.tune, to: first.tune)
                        ))
                    }
                }
                harmonyNames[entry.id] = names
                segments.append(PlaybackSegment(
                    voices: voices,
                    tempo: entry.tempo ?? first.tune.tempo,
                    displayTempoScaleFactor: first.displayTempoScaleFactor
                ))
                ids.append(entry.id)
                titles.append(first.tune.title.isEmpty ? url.deletingPathExtension().lastPathComponent : first.tune.title)
            } catch {
                problems[entry.id] = error.localizedDescription
            }
        }
        let previousIDs = segmentEntryIDs
        segmentEntryIDs = ids
        segmentTitles = titles
        entryProblems = problems
        if blockedFiles != blocked { blockedFiles = blocked }
        setHarmonyOwners = owners
        entryHarmonyNames = harmonyNames
        engine.load(segments: segments, keepingMutes: true)
        if let playingID, let newIndex = ids.firstIndex(of: playingID) {
            engine.seek(to: engine.segmentStarts[newIndex] + offset)
            if wasPlaying { engine.play() }
        } else if playingID != nil, let playingEntry = previousIDs.firstIndex(of: playingID!),
                  let next = previousIDs[(playingEntry + 1)...].first(where: { ids.contains($0) }),
                  let nextIndex = ids.firstIndex(of: next) {
            // The playing tune was removed: carry on from the next one.
            engine.seek(to: engine.segmentStarts[nextIndex])
            if wasPlaying { engine.play() }
        }
    }

    private func segmentTempoChanged(_ index: Int, _ tempo: Double) {
        guard segmentEntryIDs.indices.contains(index),
              let entryIndex = setList?.entries.firstIndex(where: { $0.id == segmentEntryIDs[index] }) else { return }
        // Locked: the tune plays at the new tempo, but the set keeps its own.
        guard !isSetLocked else { return }
        setList?.entries[entryIndex].tempo = tempo
        if isPack {
            // Saving a pack re-zips it: wait for the slider to settle.
            pendingPackSave?.cancel()
            let save = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.flushPendingSave() }
            }
            pendingPackSave = save
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: save)
        } else {
            writeSet()
        }
    }

    private var pendingPackSave: DispatchWorkItem?

    /// Saves a pack's tempo change now rather than when the slider
    /// settles — called as its tab closes.
    package func flushPendingSave() {
        guard let pending = pendingPackSave else { return }
        pending.cancel()
        pendingPackSave = nil
        writeSet()
    }

    // MARK: - Per-tab playback settings

    /// The tempo this tab plays at, when it isn't the file's own — what
    /// `ContentView` persists per tab. Raw playback tempo, not the
    /// meter-scaled number the tempo field shows.
    package var tempoOverride: Double? {
        guard let fileTempo = tune?.tempo, engine.tempo != fileTempo else { return nil }
        return engine.tempo
    }

    /// Puts back a restored tab's tempo and voice mutes once its tune is
    /// loaded (loading resets both). Voice IDs the file no longer has are
    /// ignored — it may have been edited since.
    package func applyPlaybackSettings(tempoOverride: Double?, mutedVoiceIDs: Set<String>) {
        guard let tune else { return }
        let target = tempoOverride ?? tune.tempo
        if engine.tempo != target { engine.tempo = target }
        for voice in voices {
            let shouldMute = mutedVoiceIDs.contains(voice.id)
            if engine.mutedVoiceIDs.contains(voice.id) != shouldMute {
                engine.setVoiceMuted(id: voice.id, muted: shouldMute)
            }
        }
    }

    package func closeTune() {
        flushPendingSave()
        engine.stop()
        voices = []
        melodyVoices = []
        harmonies = []
        setList = nil
        setHarmonyOwners = [:]
        entryHarmonyNames = [:]
        segmentEntryIDs = []
        segmentTitles = []
        entryProblems = [:]
        cachedSetURL = nil
        currentURL = nil
        fileVersion = nil
        isReloadWaiting = false
    }
}
