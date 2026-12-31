import AppKit
import Combine
import PipePlayerCore

/// The Mac's side of the library the iPhone and iPad use: finds it, watches
/// it for changes from other devices and Finder, and keeps open tabs in step
/// with what's moved or deleted. One for the app, behind the pane every tab shows.
@MainActor
final class MacLibrary: ObservableObject {
    static let shared = MacLibrary()

    enum Status { case looking, ready(Library), iCloudOff }

    @Published private(set) var status: Status = .looking
    @Published var message: String?
    /// The folder gone into, by path; nil for the top. A folder's URL may or
    /// may not end in a slash, and the two aren't equal.
    @Published var folderPath: String?
    /// As in `Row.id`.
    @Published var selection: Set<String> = []
    @Published var search = ""
    /// Copying files in, which can take a while.
    @Published private(set) var isAdding = false

    /// Whether the pane is open, in every tab.
    @Published var isShown: Bool { didSet { defaults.set(isShown, forKey: Self.shownKey) } }
    private static let shownKey = "PipePlayer.showsLibrary"
    /// How wide it is, and can be.
    @Published var width: CGFloat { didSet { defaults.set(Double(width), forKey: Self.widthKey) } }
    private static let widthKey = "PipePlayer.libraryWidth"
    static let widths: ClosedRange<CGFloat> = 200...420
    private let defaults: UserDefaults
    private let recents: RecentTunes
    private var memory: TuneMemory?

    /// False only in tests, which would fill the Trash.
    private let usesTrash: Bool
    private var watches: Set<AnyCancellable> = []
    private var query: NSMetadataQuery?
    private var lookup: Task<Void, Never>?

    static let iCloudOffAdvice = "The library lives in iCloud Drive, so your Mac, iPhone and iPad all have the same one. In System Settings, sign in to iCloud, turn on iCloud Drive, and make sure PipePlayer is allowed to use it."

    init(usesTrash: Bool = true, defaults: UserDefaults = .standard, recents: RecentTunes = .shared) {
        self.usesTrash = usesTrash
        self.defaults = defaults
        self.recents = recents
        isShown = defaults.bool(forKey: Self.shownKey)
        width = (defaults.object(forKey: Self.widthKey) as? Double).map { min(max($0, Self.widths.lowerBound), Self.widths.upperBound) } ?? 250
    }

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
                    memory = TuneMemory(root: folder, defaults: defaults)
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
        library.onTitleChange = { url in OpenTabs.shared.all.forEach { $0.titleChanged(in: url) } }
        library.onMove = { [weak self] old, new in
            self?.recents.moved(from: old, to: new)
            OpenTabs.shared.all.forEach { $0.fileMoved(from: old, to: new) }
            guard let self else { return }
            memory?.moved(from: old, to: new)
            func now(_ path: String) -> String { URL(fileURLWithPath: path).moved(from: old, to: new)?.path ?? path }
            folderPath = folderPath.map(now)
            selection = Set(selection.map { Row.id(now(Row.path(of: $0)), isRecent: $0.hasPrefix(Row.recentMark)) })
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
        guard let library, let path = folderPath else { return }
        let left = library.nearestExisting(URL(fileURLWithPath: path))
        if left.path != path { enter(left) }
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
        /// Listed under Recent, and maybe again below.
        var isRecent = false
        var id: String { Self.id(url.path, isRecent: isRecent) }
        var isFolder: Bool { kind == nil }

        static let recentMark = "recent:"
        static func id(_ path: String, isRecent: Bool = false) -> String { isRecent ? recentMark + path : path }
        static func path(of id: String) -> String { id.hasPrefix(recentMark) ? String(id.dropFirst(recentMark.count)) : id }

        init(_ entry: LibraryEntry, showsPlace: Bool, isRecent: Bool = false) {
            url = entry.url
            name = entry.name
            place = showsPlace ? entry.folder : nil
            kind = entry.kind
            isDownloaded = entry.isDownloaded
            self.isRecent = isRecent
        }

        @MainActor init(_ folder: LibrarySubfolder, in library: Library) {
            url = folder.url
            name = folder.name
            itemCount = library.itemCount(in: folder.url)
        }
    }

    struct Group: Identifiable, Equatable {
        /// Empty for what a search found.
        var title: String
        var rows: [Row]
        var id: String { title }
    }

    var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// As on the iPad: what's recent, at the top only and once there's enough
    /// to look through; then folders; then tunes and sets.
    var groups: [Group] {
        guard let library, let folder = currentFolder else { return [] }
        if isSearching {
            return [Group(title: "", rows: library.matching(search).map { Row($0, showsPlace: true) })].filter { !$0.rows.isEmpty }
        }
        var recent: [Row] = []
        if folderPath == nil, library.items.count > 5 {
            recent = recents.urls.prefix(5).compactMap { url in library.items.first { $0.url.isSameFile(as: url) } }
                .map { Row($0, showsPlace: true, isRecent: true) }
        }
        return [
            Group(title: "Recent", rows: recent),
            Group(title: "Folders", rows: library.subfolders(of: folder).map { Row($0, in: library) }),
            Group(title: "Tunes and Sets", rows: library.items(in: folder).map { Row($0, showsPlace: false) }),
        ].filter { !$0.rows.isEmpty }
    }

    /// The rows with these IDs, each file once.
    func rows(_ ids: Set<String>) -> [Row] {
        var seen: Set<String> = []
        return groups.flatMap(\.rows).filter { ids.contains($0.id) && seen.insert($0.url.path).inserted }
    }

    /// Where something new goes: the folder being looked at.
    var currentFolder: URL? { folderPath.map { URL(fileURLWithPath: $0) } ?? library?.root }

    /// What the back button goes to; nil at the top.
    var parentFolder: URL? { folderPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent() } }

    func enter(_ folder: URL) {
        search = ""
        selection = []
        folderPath = folder.path == library?.root.path ? nil : folder.path
    }

    /// Back out, leaving the folder selected.
    func goBack() {
        guard let left = folderPath, let parentFolder else { return }
        enter(parentFolder)
        selection = [left]
    }

    private func reveal(_ urls: [URL]) {
        guard let first = urls.first else { return }
        enter(first.deletingLastPathComponent())
        selection = Set(urls.map(\.path))
    }

    // MARK: - Opening

    /// In `tab`, in place of what's there, as on the iPad. Never over a set
    /// that hasn't been saved, and a tab that already has it comes forward.
    func open(_ url: URL, in tab: AppState, newTab: () -> Void) {
        guard OpenTabs.shared.tab(showing: url) == nil, !tab.isUnsavedSet else {
            TuneOpener.open(url, from: nil, newTab: newTab)
            return
        }
        memory?.remember(tab)
        // Straight over the old one, so a file that won't open leaves it.
        tab.flushPendingSave()
        tab.open(url: url)
        guard tab.currentURL?.isSameFile(as: url) == true else { return }
        if !tab.isSet { tab.engine.seek(to: 0) }
        memory?.restore(tab)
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
                selection = selection.filter { Row.path(of: $0) != url.path }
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
        // The list of a folder is that folder. The top one also lists what's
        // recent, from anywhere, and a search finds things everywhere: letting
        // go of one of those where it was mustn't move it.
        let target = folder ?? (isSearching || folderPath == nil ? nil : currentFolder)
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
