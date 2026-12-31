#if os(iOS)
import Combine
import PipePlayerCore
import SwiftUI
import UIKit

/// The open tune or set and the library it came from. Lives above every
/// layout, so rotating, splitting or unfolding never touches playback.
@MainActor
final class MobileModel: ObservableObject {
    @Published private(set) var state = AppState()
    @Published private(set) var library: Library
    @Published var message: String?
    /// iCloud Drive is there and tunes are still only on this device.
    @Published var offersICloud = false
    /// The practice screen is showing, on a screen without a sidebar.
    @Published var showsPractice = false
    /// The sidebar shows the open set's tunes, not the library.
    @Published var sidebarShowsSet = false
    /// Asks for tunes as soon as a new set opens.
    @Published var isAddingTunes = false

    private var memory: TuneMemory
    private var interruptions: AudioInterruptions
    private let session = AudioSession()
    private var iCloudFolder: URL?
    /// Files opened before it's known where the library is. Nil once it is.
    private var waitingFiles: [URL]? = []
    private var query: NSMetadataQuery?
    private var watches: Set<AnyCancellable> = []
    private var stateWatches: Set<AnyCancellable> = []
    private static let declinedICloudKey = "PipePlayer.declinedICloud"
    private static let usedICloudKey = "PipePlayer.usedICloud"

    init() {
        AppState.deviceName = UIDevice.current.model
        SetPackage.clearCache()
        let library = Library(root: LibraryFolder.onDevice)
        let state = AppState()
        self.library = library
        self.state = state
        memory = TuneMemory(root: library.root)
        interruptions = AudioInterruptions(engine: state.engine)
        watch(library)
        adopt(state)
        session.start { [weak self] in self?.interruptions.handle($0) }
        session.onReset = { [weak self] in self?.rebuildAudio() }
        Task { [weak self] in
            let folder = await Task.detached(priority: .userInitiated) { LibraryFolder.iCloud() }.value
            self?.found(iCloud: folder)
        }
    }

    // MARK: - Opening

    var hasOpenItem: Bool { !state.isEmptyTab }
    var title: String { state.setList?.name ?? state.tune?.title ?? "PipePlayer" }

    func open(_ url: URL) {
        if state.currentURL?.path != url.path {
            memory.remember(state)
            // Straight over the old one, so a file that won't open leaves it.
            state.flushPendingSave()
            state.open(url: url)
            guard state.currentURL?.path == url.path else { return }
            if !state.isSet { state.engine.seek(to: 0) }
            memory.restore(state)
        }
        sidebarShowsSet = state.isSet
        showsPractice = true
    }

    func open(_ item: LibraryEntry) {
        guard item.isDownloaded else {
            message = "“\(item.name)” is still coming from iCloud."
            return
        }
        open(item.url)
    }

    /// Copies files into the library and opens the last.
    func importAndOpen(_ urls: [URL]) {
        if waitingFiles != nil {
            waitingFiles? += urls
            return
        }
        if let url = bringIn(urls).last { open(url) }
    }

    /// Copies files into the library, saying which couldn't be.
    func bringIn(_ urls: [URL]) -> [URL] {
        var copies: [URL] = []
        var problems: [String] = []
        let inbox = URL.documentsDirectory.appendingPathComponent(LibraryFolder.inboxName)
        for url in urls {
            do { copies.append(try Importer.importFile(at: url, into: library.root, inbox: inbox)) } catch { problems.append(error.localizedDescription) }
        }
        library.refresh()
        if !problems.isEmpty { message = problems.joined(separator: "\n\n") }
        return copies
    }

    func newSet() {
        attempt {
            let url = try Library.createSet(SetList(name: "Untitled Set", entries: []), relativeTo: nil, in: library.root)
            library.refresh()
            open(url)
            isAddingTunes = true
        }
    }

    /// A set of the open tune, with its harmonies and tempo.
    func makeSetFromTune() {
        guard !state.isSet, let url = state.currentURL else { return }
        attempt {
            var set = SetList(name: state.tune?.title ?? "Untitled Set", entries: [])
            // A file's name can't hold these.
            set.name = set.name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
            set.append(url, relativeTo: nil)
            set.entries[0].tempo = state.tempoOverride
            for harmony in state.harmonyURLs { set.addHarmony(harmony, toEntry: set.entries[0].id, relativeTo: nil) }
            let created = try Library.createSet(set, relativeTo: nil, in: library.root)
            library.refresh()
            open(created)
        }
    }

    func delete(_ item: LibraryEntry) {
        attempt {
            if state.currentURL?.path == item.url.path { close() }
            try library.delete(item.url, toTrash: false)
        }
    }

    func rename(to name: String) {
        attempt {
            try state.renameSet(to: name)
            library.refresh()
        }
    }

    private func close() {
        state.closeTune()
        showsPractice = false
        sidebarShowsSet = false
    }

    func attempt(_ work: () throws -> Void) {
        do { try work() } catch { message = error.localizedDescription }
    }

    // MARK: - Coming and going

    func becameActive() {
        library.refresh()
        state.checkForOutsideChanges()
    }

    func leftScreen() {
        state.flushPendingSave()
        memory.remember(state)
    }

    // MARK: - Audio

    private func adopt(_ state: AppState) {
        state.engine.willStartAudio = { try AudioSession.activate() }
        state.engine.onAudioProblem = { [weak self] text in MainActor.assumeIsolated { self?.message = text } }
        stateWatches = []
        state.$errorMessage.compactMap { $0 }.receive(on: DispatchQueue.main).sink { [weak self, weak state] text in
            self?.message = text
            state?.errorMessage = nil
        }.store(in: &stateWatches)
        // A set saved under a new name shows in the library.
        state.$currentURL.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.library.refresh() }
            .store(in: &stateWatches)
    }

    /// The system threw its audio away: the same tune, in the same place,
    /// on a new engine.
    private func rebuildAudio() {
        let old = state
        let engine = old.engine
        let time = engine.currentTime
        leftScreen()
        engine.pause()
        let new = AppState()
        if let url = old.currentURL {
            new.open(url: url, addToRecents: false)
            memory.restore(new)
            new.engine.isDroneEnabled = engine.isDroneEnabled
            new.engine.isLeadInEnabled = engine.isLeadInEnabled
            new.engine.isMetronomeOn = engine.isMetronomeOn
            new.engine.seek(to: time)
        }
        old.closeTune()
        NowPlayingController.shared.unregister(engine)
        interruptions = AudioInterruptions(engine: new.engine)
        adopt(new)
        state = new
    }

    // MARK: - iCloud

    private func watch(_ library: Library) {
        watches = []
        // The library's changes are this model's too.
        library.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watches)
    }

    private func found(iCloud folder: URL?) {
        iCloudFolder = folder
        let defaults = UserDefaults.standard
        library.refresh()
        switch LibraryFolder.Home.choose(
            foundICloud: folder != nil, usedICloud: defaults.bool(forKey: Self.usedICloudKey),
            hasTunesOnDevice: LibraryFolder.hasTunes(library), declined: defaults.bool(forKey: Self.declinedICloudKey)
        ) {
        case .onDevice: break
        case .ask: offersICloud = true
        // Any added while iCloud was away go with it.
        case .iCloud: moveToICloud()
        }
        let files = waitingFiles ?? []
        waitingFiles = nil
        if !files.isEmpty { importAndOpen(files) }
    }

    var isInICloud: Bool { library.root == iCloudFolder }

    /// iCloud Drive is there, but the library isn't in it.
    var canMoveToICloud: Bool { iCloudFolder != nil && library.root != iCloudFolder }

    func moveToICloud() {
        guard let folder = iCloudFolder else { return }
        attempt {
            leftScreen()
            close()
            try LibraryFolder.moveContents(of: library.root, to: folder, leaving: LibraryFolder.inboxName)
            use(folder)
        }
        library.refresh()
    }

    func declineICloud() {
        UserDefaults.standard.set(true, forKey: Self.declinedICloudKey)
    }

    private func use(_ folder: URL) {
        UserDefaults.standard.set(true, forKey: Self.usedICloudKey)
        library = Library(root: folder)
        memory = TuneMemory(root: folder)
        watch(library)
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        for name in [Notification.Name.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering] {
            NotificationCenter.default.publisher(for: name, object: query).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.becameActive() }
                .store(in: &watches)
        }
        query.start()
        self.query = query
    }
}
#endif
