import Foundation

package struct LibraryEntry: Identifiable, Equatable {
    package enum Kind { case tune, set }
    package var url: URL
    /// A tune's title. The file's name, without its extension, for a set,
    /// and for a tune until its title has been read, or if it hasn't one.
    package var name: String
    /// The subfolder it's in, or nil at the top.
    package var folder: String?
    package var kind: Kind
    /// False while iCloud still has to bring it down.
    package var isDownloaded: Bool
    package var id: String { url.path }
    package var fileName: String { url.deletingPathExtension().lastPathComponent }
}

package struct LibrarySubfolder: Identifiable, Equatable {
    package var url: URL
    package var name: String
    package var id: String { url.path }
}

/// Every folder, tune and set in the library.
@MainActor
package final class Library: ObservableObject {
    package let root: URL
    @Published package private(set) var items: [LibraryEntry] = []
    @Published package private(set) var folders: [LibrarySubfolder] = []
    /// Before a file or folder moves, to save what's waiting to be saved.
    package var onWillMove: ((_ url: URL) -> Void)?
    /// A tune was given a new title here.
    package var onTitleChange: ((_ url: URL) -> Void)?
    /// Once for each file or folder moved or renamed.
    package var onMove: ((_ old: URL, _ new: URL) -> Void)?

    package init(root: URL) {
        self.root = root
        refresh()
    }

    nonisolated package static let fileExtensions = Set(TuneFileLoader.supportedExtensions + [SetList.fileExtension, SetPackage.fileExtension])

    package func refresh() {
        let found = Self.scan(root)
        let named = self.named(found.items)
        if named != items { items = named }
        if found.folders != folders { folders = found.folders }
        unread = found.stamps
        readTitles()
    }

    // MARK: - Titles

    /// Tells whether a file has changed since its title was read.
    private struct Stamp: Equatable, Sendable {
        var date: Date?
        var size: Int?
    }

    /// By the file's path. A nil title is one that isn't there.
    private var titles: [String: (stamp: Stamp, title: String?)] = [:]
    /// What was in the library's tunes at the last look, by path.
    private var unread: [String: Stamp] = [:]
    private var reading: Task<Void, Never>?

    /// In the background: a big library takes a moment the first time.
    private func readTitles() {
        guard reading == nil else { return }
        reading = Task { [weak self] in
            while let batch = self?.nextUnread(), !batch.isEmpty {
                let read = await Task.detached(priority: .userInitiated) {
                    batch.map { (path: $0.key, stamp: $0.value, title: Self.title(of: URL(fileURLWithPath: $0.key))) }
                }.value
                self?.keep(read)
            }
            self?.reading = nil
        }
    }

    private func nextUnread() -> [String: Stamp] {
        unread = unread.filter { titles[$0.key]?.stamp != $0.value }
        return unread
    }

    private func keep(_ read: [(path: String, stamp: Stamp, title: String?)]) {
        for tune in read { titles[tune.path] = (tune.stamp, tune.title) }
        let named = self.named(items)
        if named != items { items = named }
    }

    /// Once every title there is to read has been.
    package func titlesRead() async {
        while let reading { await reading.value }
    }

    private func named(_ items: [LibraryEntry]) -> [LibraryEntry] {
        items.map { item in
            var item = item
            if item.kind == .tune { item.name = titles[item.url.path]?.title ?? item.fileName }
            return item
        }.sorted { Self.inOrder(($0.name, $0.url), ($1.name, $1.url)) }
    }

    /// Nil for a file with no title, or with several tunes, each its own.
    nonisolated private static func title(of url: URL) -> String? {
        guard let title = try? TuneFileLoader.load(from: url).title.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, title != "Untitled", !TuneMetadataEditor.holdsSeveralTunes(url) else { return nil }
        return title
    }

    private static func scan(_ root: URL) -> (items: [LibraryEntry], folders: [LibrarySubfolder], stamps: [String: Stamp]) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isDirectoryKey, .isPackageKey, .ubiquitousItemDownloadingStatusKey]
        // Hidden files too: iCloud's stand-ins are ".Reel.bww.icloud".
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: .skipsPackageDescendants) else { return ([], [], [:]) }
        let base = root.resolvingSymlinksInPath().pathComponents
        var found: [LibraryEntry] = []
        var folders: [LibrarySubfolder] = []
        var stamps: [String: Stamp] = [:]
        for case let item as URL in files {
            let file = LibraryFolder.respelled(item, under: root)
            var url = file
            var isDownloaded = true
            let name = file.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                url = file.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                isDownloaded = false
            } else if name.hasPrefix(".") {
                // Only for a folder: after a file, such as Finder's .DS_Store,
                // it's the next folder that would be skipped.
                if (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { files.skipDescendants() }
                continue
            }
            let values = try? file.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true, values?.isPackage != true {
                let isInbox = name == LibraryFolder.inboxName && file.deletingLastPathComponent().path == LibraryFolder.onDevice.path
                if !isInbox { folders.append(LibrarySubfolder(url: file, name: name)) }
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard fileExtensions.contains(ext) else { continue }
            guard values?.isRegularFile == true else { continue }
            if let status = values?.ubiquitousItemDownloadingStatus, status == .notDownloaded { isDownloaded = false }
            if !isDownloaded { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
            // One that's been made into a pack (see `Importer`) is that pack.
            if ext == SetList.fileExtension,
               FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension(SetPackage.fileExtension).path) { continue }
            let isSet = Self.isSet(url)
            if isDownloaded, !isSet { stamps[url.path] = Stamp(date: values?.contentModificationDate, size: values?.fileSize) }
            let folders = url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents.dropFirst(base.count)
            found.append(LibraryEntry(
                url: url, name: url.deletingPathExtension().lastPathComponent,
                folder: folders.isEmpty ? nil : folders.joined(separator: " / "),
                kind: isSet ? .set : .tune,
                isDownloaded: isDownloaded
            ))
        }
        return (
            found,
            folders.sorted { inOrder(($0.name, $0.url), ($1.name, $1.url)) },
            stamps
        )
    }

    private static func isSet(_ url: URL) -> Bool {
        [SetList.fileExtension, SetPackage.fileExtension].contains(url.pathExtension.lowercased())
    }

    private static func inOrder(_ a: (name: String, url: URL), _ b: (name: String, url: URL)) -> Bool {
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.url.path < b.url.path : order == .orderedAscending
    }

    // MARK: - Folders

    /// The folders directly in `folder`.
    package func subfolders(of folder: URL) -> [LibrarySubfolder] {
        folders.filter { $0.url.deletingLastPathComponent().path == folder.path }
    }

    /// Every folder, each followed by those in it, and how deep it is.
    package var folderTree: [(folder: LibrarySubfolder, depth: Int)] {
        func below(_ folder: URL, _ depth: Int) -> [(folder: LibrarySubfolder, depth: Int)] {
            subfolders(of: folder).flatMap { [($0, depth)] + below($0.url, depth + 1) }
        }
        return below(root, 0)
    }

    /// The tunes and sets directly in `folder`.
    package func items(in folder: URL) -> [LibraryEntry] {
        items.filter { $0.url.deletingLastPathComponent().path == folder.path }
    }

    /// How many tunes and sets are in `folder`, at any depth.
    package func itemCount(in folder: URL) -> Int {
        items.count { LibraryFolder.isInside($0.url, folder) }
    }

    /// How many files in `folder`, at any depth, aren't listed: sheet music,
    /// recordings and so on. Looks on the disk, so not for every row.
    package func otherFileCount(in folder: URL) -> Int {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsPackageDescendants) else { return 0 }
        var count = 0
        for case let file as URL in files {
            let isFolder = LibraryFolder.isFolder(file), name = file.lastPathComponent
            if name.hasPrefix("."), !name.hasSuffix(".icloud") {
                if isFolder { files.skipDescendants() }
            } else if !isFolder {
                count += 1
            }
        }
        return max(0, count - itemCount(in: folder))
    }

    /// `folder`, or if it's gone, the nearest one above it that's left.
    /// Spelled as it's listed: most Macs' disks take "msr" for "MSR".
    package func nearestExisting(_ folder: URL) -> URL {
        var folder = folder
        while folder.path != root.path, LibraryFolder.isInside(folder, root) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return folders.first { $0.url.path == folder.path }?.url
                    ?? folders.first { $0.url.path.lowercased() == folder.path.lowercased() }?.url ?? folder
            }
            folder.deleteLastPathComponent()
        }
        return root
    }

    // MARK: - Changes

    package enum LibraryError: LocalizedError, Equatable {
        case emptyName, badCharacters
        case nameTaken(String), intoItself(String), locked(String), notDownloaded(String)

        package var errorDescription: String? {
            switch self {
            case .emptyName: return "The name can't be empty."
            case .badCharacters: return "A name can't contain “/” or “:”, or start with a dot."
            case .nameTaken(let name): return "There's already something called “\(name)” in this folder."
            case .intoItself(let name): return "“\(name)” can't go inside itself."
            case .locked(let name): return "“\(name)” is locked. Unlock it to rename it."
            case .notDownloaded(let name): return "“\(name)” is still coming from iCloud."
            }
        }
    }

    private static func checked(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LibraryError.emptyName }
        guard !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else { throw LibraryError.badCharacters }
        return name
    }

    /// Makes a folder, numbered if the name's taken.
    package func createFolder(named name: String, in folder: URL) throws -> URL {
        let url = LibraryFolder.freeURL(for: try Self.checked(name), in: folder, isFolder: true)
        try FileAccess.write(url) { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: false) }
        refresh()
        return url
    }

    /// Gives a tune a new title, leaving its file where it is, or renames a
    /// folder or a set's file. Returns where it is now.
    @discardableResult
    package func rename(_ url: URL, to newName: String) throws -> URL {
        let isFolder = LibraryFolder.isFolder(url)
        if !isFolder, !Self.isSet(url), try retitle(url, to: newName) { return url }
        let name = try Self.checked(newName)
        let folder = url.deletingLastPathComponent()
        let new = folder.appendingPathComponent(isFolder ? name : "\(name).\(url.pathExtension)")
        guard new.lastPathComponent != url.lastPathComponent else { return url }
        if new.lastPathComponent.lowercased() != url.lastPathComponent.lowercased(),
           LibraryFolder.takenNames(in: folder).contains(new.lastPathComponent.lowercased()) { throw LibraryError.nameTaken(name) }
        if !isFolder, try Self.isLockedSet(url) { throw LibraryError.locked(url.deletingPathExtension().lastPathComponent) }
        defer { refresh() }
        try relocate(url, to: new) {
            // A loose set says its own name; a pack goes by its file's.
            guard new.pathExtension.lowercased() == SetList.fileExtension, var set = try? SetList.load(from: new) else { return }
            set.name = name
            try FileAccess.write(new, options: .forReplacing) { try set.write(to: $0) }
        }
        return new
    }

    /// False if there's no one title in the file to change.
    private func retitle(_ url: URL, to newTitle: String) throws -> Bool {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw LibraryError.emptyName }
        let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        guard LibraryFolder.onDisk(url).path == url.path, status != .notDownloaded else {
            throw LibraryError.notDownloaded(url.deletingPathExtension().lastPathComponent)
        }
        guard let old = try? TuneFileLoader.load(from: url).title, !TuneMetadataEditor.holdsSeveralTunes(url) else { return false }
        guard old != title else { return true }
        try FileAccess.write(url, options: .forReplacing) { try TuneMetadataEditor.set(.title, to: title, old: old, in: $0) }
        refresh()
        onTitleChange?(url)
        return true
    }

    /// Moves folders, tunes and sets into `folder`, numbered where the
    /// name's taken. Returns where they are now.
    @discardableResult
    package func move(_ urls: [URL], to folder: URL) throws -> [URL] {
        // What's inside a folder that's also moving goes with it.
        let urls = urls.filter { url in !urls.contains { $0.path != url.path && LibraryFolder.isInside(url, $0) } }
        for url in urls where LibraryFolder.isInside(folder, url) { throw LibraryError.intoItself(url.lastPathComponent) }
        defer { refresh() }
        return try urls.map { url in
            guard url.deletingLastPathComponent().path != folder.path else { return url }
            if url.pathExtension.lowercased() == SetList.fileExtension {
                onWillMove?(url)
                let pack = try Self.pack(url, in: folder)
                try FileAccess.write(url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
                onMove?(url, pack)
                return pack
            }
            let isFolder = LibraryFolder.isFolder(url)
            if isFolder { try packSetsReachingOutside(url) }
            let new = LibraryFolder.freeURL(for: url.lastPathComponent, in: folder, isFolder: isFolder)
            try relocate(url, to: new)
            return new
        }
    }

    private func relocate(_ url: URL, to new: URL, then finish: () throws -> Void = {}) throws {
        onWillMove?(url)
        try FileAccess.move(url, to: new)
        for (path, read) in titles where path == url.path || path.hasPrefix(url.path + "/") {
            titles[path] = nil
            titles[new.path + path.dropFirst(url.path.count)] = read
        }
        defer { onMove?(url, new) }
        try finish()
    }

    /// A pack in `folder` of the loose set at `url`, with its tunes.
    private static func pack(_ url: URL, in folder: URL) throws -> URL {
        var set = try SetList.load(from: url)
        set.name = url.deletingPathExtension().lastPathComponent
        return try createSet(set, relativeTo: url, in: folder)
    }

    /// Loose sets find their tunes by where they are, so one whose tunes
    /// aren't moving along with it is made into a pack first.
    private func packSetsReachingOutside(_ folder: URL) throws {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return }
        let loose = files.compactMap { $0 as? URL }.filter { $0.pathExtension.lowercased() == SetList.fileExtension }
        for found in loose {
            let url = LibraryFolder.respelled(found, under: root)
            guard let set = try? SetList.load(from: url) else { continue }
            let tunes = set.entries.flatMap { [$0.ref] + $0.harmonies }.map { set.url(for: $0, relativeTo: url) }
            // One with a tune missing already is left as it is.
            guard !tunes.contains(where: { $0 == nil }), !tunes.compactMap({ $0 }).allSatisfy({ LibraryFolder.isInside($0, folder) }) else { continue }
            onWillMove?(url)
            let pack = try Self.pack(url, in: url.deletingLastPathComponent())
            try FileAccess.write(url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
            onMove?(url, pack)
        }
    }

    private static func isLockedSet(_ url: URL) throws -> Bool {
        // One iCloud hasn't brought down yet can't say.
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        switch url.pathExtension.lowercased() {
        case SetList.fileExtension: return try SetList.load(from: url).isLocked
        case SetPackage.fileExtension:
            let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: cache) }
            return try SetList.load(from: SetPackage.open(url, cacheRoot: cache)).isLocked
        default: return false
        }
    }

    /// By title, or by the file's name.
    package func matching(_ search: String) -> [LibraryEntry] {
        let words = search.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return items }
        return items.filter { item in
            [item.name, item.fileName].contains { $0.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// Deletes a tune, a set, or a folder and everything in it.
    package func delete(_ url: URL, toTrash: Bool) throws {
        defer { refresh() }
        try FileAccess.write(url, options: .forDeleting) { url in
            let file = LibraryFolder.onDisk(url)
            if toTrash { try FileManager.default.trashItem(at: file, resultingItemURL: nil) } else { try FileManager.default.removeItem(at: file) }
        }
    }

    /// Saves `set` and copies of its tunes as a new pack, numbered if the
    /// name's taken.
    nonisolated package static func createSet(_ set: SetList, relativeTo setURL: URL?, in folder: URL) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        var attempts = 0
        while true {
            let url = LibraryFolder.freeURL(for: "\(set.name).\(SetPackage.fileExtension)", in: folder)
            var named = set
            named.name = url.deletingPathExtension().lastPathComponent
            let made = staging.appendingPathComponent(url.lastPathComponent)
            let missing = try SetPackage.create(from: named, relativeTo: setURL, at: made)
            guard missing.isEmpty else { throw SetPackage.PackageError.missingTunes(missing) }
            do {
                try FileAccess.write(url) { try fm.moveItem(at: made, to: $0) }
                return url
            } catch CocoaError.fileWriteFileExists where attempts < 50 {
                // Something else, iCloud perhaps, took the name meanwhile.
                attempts += 1
            }
        }
    }
}
