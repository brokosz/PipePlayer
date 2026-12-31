import AppKit
import Combine
import PipePlayerCore

/// The Mac's side of the library the iPhone and iPad use: finds it, watches
/// it for changes from other devices and Finder, and keeps open tabs in step
/// with what's moved or deleted. One for the app, behind its one window.
@MainActor
final class MacLibrary: ObservableObject {
    static let shared = MacLibrary()

    enum Status { case looking, ready(Library), iCloudOff }

    /// What the window's list shows. By path: a folder's URL may or may not
    /// end in a slash, and the two aren't equal.
    enum Shown: Hashable {
        case all, recent, folder(path: String)

        static func folder(_ url: URL) -> Shown { .folder(path: url.path) }
    }

    @Published private(set) var status: Status = .looking
    @Published var message: String?
    @Published var shown: Shown = .all
    /// Paths, as in `Row.id`.
    @Published var selection: Set<String> = []
    @Published var search = ""
    /// Copying files in, which can take a while.
    @Published private(set) var isAdding = false

    /// False only in tests, which would fill the Trash.
    private let usesTrash: Bool
    private var watches: Set<AnyCancellable> = []
    private var query: NSMetadataQuery?
    private var lookup: Task<Void, Never>?

    static let iCloudOffAdvice = "The library lives in iCloud Drive, so your Mac, iPhone and iPad all have the same one. In System Settings, sign in to iCloud, turn on iCloud Drive, and make sure PipePlayer is allowed to use it."

    init(usesTrash: Bool = true) { self.usesTrash = usesTrash }

    var library: Library? {
        if case .ready(let library) = status { return library }
        return nil
    }

    // MARK: - Finding it

    enum Place: Equatable { case iCloud, folder(URL) }

    /// Only the app people have uses the library in iCloud. An app being
    /// worked on would be trying things out on real tunes, so it gets a folder
    /// of its own: the one PIPEPLAYER_LIBRARY names, or a scratch one.
    nonisolated static func place(environment: [String: String], bundleID: String?, isDebug: Bool) -> Place {
        if let path = environment["PIPEPLAYER_LIBRARY"], !path.isEmpty {
            return .folder(URL(fileURLWithPath: path, isDirectory: true))
        }
        guard bundleID == "com.brokosz.pipeplayer", !isDebug else {
            return .folder(FileManager.default.temporaryDirectory.appendingPathComponent("PipePlayer Test Library", isDirectory: true))
        }
        return .iCloud
    }

    private nonisolated static var thisPlace: Place {
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        return place(environment: ProcessInfo.processInfo.environment, bundleID: Bundle.main.bundleIdentifier, isDebug: isDebug)
    }

    nonisolated static func findFolder() -> URL? {
        switch thisPlace {
        case .iCloud: return LibraryFolder.iCloud()
        case .folder(let folder):
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.resolvingSymlinksInPath()
        }
    }

    /// Not at launch: finding it makes the folder in iCloud Drive and brings
    /// down what's in it, for people who may never open the library.
    func start() {
        Task { await look(MacLibrary.findFolder) }
    }

    func look(_ find: @escaping @Sendable () -> URL?) async {
        guard library == nil else { return }
        // Asked again meanwhile, both wait for the same answer.
        if lookup == nil {
            lookup = Task {
                // Slow the first time.
                let folder = await Task.detached(priority: .userInitiated) { find() }.value
                if let folder {
                    let library = Library(root: folder)
                    status = .ready(library)
                    watch(library)
                } else {
                    status = .iCloudOff
                }
                lookup = nil
            }
        }
        await lookup?.value
    }

    private func watch(_ library: Library) {
        library.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watches)
        library.onWillMove = { url in
            for tab in OpenTabs.shared.all where tab.isUsing(url) { tab.flushPendingSave() }
        }
        library.onMove = { [weak self] old, new in
            RecentTunes.shared.moved(from: old, to: new)
            OpenTabs.shared.all.forEach { $0.fileMoved(from: old, to: new) }
            guard let self else { return }
            func now(_ path: String) -> String { URL(fileURLWithPath: path).moved(from: old, to: new)?.path ?? path }
            if case .folder(let path) = shown { shown = .folder(path: now(path)) }
            selection = Set(selection.map(now))
        }
        library.$folders.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.leaveMissingFolder() }.store(in: &watches)

        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        for name in [Notification.Name.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering] {
            NotificationCenter.default.publisher(for: name, object: query)
                .throttle(for: .seconds(0.5), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &watches)
        }
        query.start()
        self.query = query
    }

    func refresh() {
        guard let library else { return }
        library.refresh()
        for tab in OpenTabs.shared.all where tab.isUsing(library.root) { tab.checkForOutsideChanges() }
    }

    private func leaveMissingFolder() {
        guard let library, case .folder(let path) = shown else { return }
        let left = library.nearestExisting(URL(fileURLWithPath: path))
        if left.path != path { shown = left.path == library.root.path ? .all : .folder(left) }
    }

    // MARK: - What's listed

    struct Row: Identifiable, Equatable {
        var url: URL
        var name: String
        /// The folder it's in, where the list is of more than one.
        var place: String?
        /// Nil for a folder.
        var kind: LibraryEntry.Kind?
        var itemCount = 0
        var isDownloaded = true
        var id: String { url.path }
        var isFolder: Bool { kind == nil }

        init(_ entry: LibraryEntry, showsPlace: Bool) {
            url = entry.url
            name = entry.name
            place = showsPlace ? entry.folder : nil
            kind = entry.kind
            isDownloaded = entry.isDownloaded
        }

        @MainActor init(_ folder: LibrarySubfolder, in library: Library) {
            url = folder.url
            name = folder.name
            itemCount = library.itemCount(in: folder.url)
        }
    }

    var rows: [Row] {
        guard let library else { return [] }
        guard search.trimmingCharacters(in: .whitespaces).isEmpty else {
            return library.matching(search).map { Row($0, showsPlace: true) }
        }
        switch shown {
        case .all: return library.items.map { Row($0, showsPlace: true) }
        case .recent:
            return RecentTunes.shared.urls.compactMap { url in library.items.first { $0.url.isSameFile(as: url) } }
                .map { Row($0, showsPlace: true) }
        case .folder(let path):
            let folder = URL(fileURLWithPath: path)
            return library.subfolders(of: folder).map { Row($0, in: library) } + library.items(in: folder).map { Row($0, showsPlace: false) }
        }
    }

    struct SidebarFolder: Identifiable, Equatable {
        var folder: LibrarySubfolder
        /// Nil with none, so it has no triangle to open.
        var children: [SidebarFolder]?
        var name: String { folder.name }
        /// What choosing it shows.
        var id: Shown { .folder(folder.url) }
    }

    var sidebar: [SidebarFolder] {
        guard let library else { return [] }
        func inside(_ folder: URL) -> [SidebarFolder] {
            library.subfolders(of: folder).map { sub in
                let children = inside(sub.url)
                return SidebarFolder(folder: sub, children: children.isEmpty ? nil : children)
            }
        }
        return inside(library.root)
    }

    /// Where something new goes: the folder being looked at, else the top.
    var currentFolder: URL? {
        if case .folder(let path) = shown { return URL(fileURLWithPath: path) }
        return library?.root
    }

    private func reveal(_ urls: [URL]) {
        search = ""
        selection = Set(urls.map(\.path))
        guard let library, let first = urls.first, !rows.contains(where: { $0.id == first.path }) else { return }
        let folder = first.deletingLastPathComponent()
        shown = folder.path == library.root.path ? .all : .folder(folder)
    }

    // MARK: - Changes

    private func attempt<T>(_ action: (Library) throws -> T) -> T? {
        guard let library else { return nil }
        do { return try action(library) } catch { message = error.localizedDescription }
        return nil
    }

    func createFolder(named name: String, in folder: URL) -> URL? {
        attempt { try $0.createFolder(named: name, in: folder) }
    }

    func rename(_ url: URL, to name: String) {
        _ = attempt { try $0.rename(url, to: name) }
    }

    func move(_ urls: [URL], to folder: URL) {
        _ = attempt { try $0.move(urls, to: folder) }
    }

    /// To the Trash, and out of any tab playing it.
    func delete(_ urls: [URL]) {
        _ = attempt { library in
            // What's inside a folder that's also going goes with it.
            for url in urls where !urls.contains(where: { $0.path != url.path && LibraryFolder.isInside(url, $0) }) {
                let tabs = OpenTabs.shared.all.filter { $0.currentURL?.moved(from: url, to: url) != nil }
                // Now, or closing the tab would save the file back.
                tabs.forEach { $0.flushPendingSave() }
                try library.delete(url, toTrash: usesTrash)
                tabs.forEach { $0.closeTune() }
                selection.remove(url.path)
            }
            leaveMissingFolder()
        }
    }

    func newSet() -> URL? {
        guard let folder = currentFolder else { return nil }
        let set = attempt { library in
            defer { library.refresh() }
            return try Library.createSet(SetList(name: "Untitled Set", entries: []), relativeTo: nil, in: folder)
        }
        if let set { reveal([set]) }
        return set
    }

    // MARK: - Bringing things in

    /// Files and folders dropped on `folder`, or on the list, when it's nil.
    /// What's in the library already moves; the rest is copied in.
    func take(_ urls: [URL], into folder: URL?) async {
        guard let library else { return }
        let ours = urls.filter { LibraryFolder.isInside($0, library.root) }
        // The list of a folder is that folder. One of everything, or of what
        // a search found, isn't anywhere, so there's nowhere to move to.
        var target = folder
        if target == nil, search.isEmpty, case .folder(let path) = shown { target = URL(fileURLWithPath: path) }
        if let target, !ours.isEmpty { move(ours.map { LibraryFolder.respelled($0, under: library.root) }, to: target) }
        let others = urls.filter { !LibraryFolder.isInside($0, library.root) }
        if !others.isEmpty { await add(others, to: target ?? currentFolder ?? library.root) }
    }

    func add(_ urls: [URL], to folder: URL) async {
        guard let root = library?.root else { return }
        await bringIn {
            var added: [URL] = [], problems: [String] = []
            for url in urls {
                do {
                    if LibraryFolder.isFolder(url) {
                        let result = try Importer.importFolder(at: url, into: folder, library: root)
                        added += result.added
                        problems += result.problems
                    } else {
                        added.append(try Importer.importFile(at: url, into: folder, library: root))
                    }
                } catch {
                    problems.append(error.localizedDescription)
                }
            }
            return (added, problems)
        }
    }

    /// Whether `state` has a tune or set that isn't in the library yet. True
    /// before the library's been looked for: adding looks for it.
    func canAdd(_ state: AppState?) -> Bool {
        guard let state, !state.isEmptyTab, !isAdding else { return false }
        if let set = state.setList, set.entries.isEmpty { return false }
        guard let url = state.currentURL, let library else { return true }
        return !LibraryFolder.isInside(url, library.root)
    }

    /// Copies in the open tune, or its set with the set's tunes.
    func add(_ state: AppState, find: @escaping @Sendable () -> URL? = MacLibrary.findFolder) async {
        await look(find)
        guard library != nil, let folder = currentFolder else { return }
        state.flushPendingSave()
        if let url = state.currentURL {
            await add([url], to: folder)
        } else if let set = state.setList {
            await bringIn {
                do { return ([try Library.createSet(set, relativeTo: nil, in: folder)], []) } catch { return ([], [error.localizedDescription]) }
            }
        }
    }

    /// Off the main thread: a big folder, or a file iCloud has to bring down
    /// first, would hold up playback's controls.
    private func bringIn(_ work: @escaping @Sendable () -> (added: [URL], problems: [String])) async {
        isAdding = true
        let result = await Task.detached(priority: .userInitiated) { work() }.value
        isAdding = false
        library?.refresh()
        if !result.problems.isEmpty { message = result.problems.joined(separator: "\n") }
        if !result.added.isEmpty { reveal(result.added) }
    }
}
