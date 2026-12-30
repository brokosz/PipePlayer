import Foundation
import PipePlayerCore

package struct LibraryItem: Identifiable, Equatable {
    package enum Kind { case tune, set }
    package var url: URL
    /// The file's name, without its extension.
    package var name: String
    /// The subfolder it's in, or nil at the top.
    package var folder: String?
    package var kind: Kind
    /// False while iCloud still has to bring it down.
    package var isDownloaded: Bool
    package var id: String { url.path }
}

/// Every tune and set in the library folder.
@MainActor
package final class Library: ObservableObject {
    package let root: URL
    @Published package private(set) var items: [LibraryItem] = []

    package init(root: URL) {
        self.root = root
        refresh()
    }

    nonisolated package static let fileExtensions = Set(TuneFileLoader.supportedExtensions + [SetList.fileExtension, SetPackage.fileExtension])

    package func refresh() {
        let found = Self.scan(root)
        if found != items { items = found }
    }

    private static func scan(_ root: URL) -> [LibraryItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]
        // Hidden files too: iCloud's stand-ins are ".Reel.bww.icloud".
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: .skipsPackageDescendants) else { return [] }
        let base = root.resolvingSymlinksInPath().pathComponents
        var found: [LibraryItem] = []
        for case let item as URL in files {
            let file = LibraryFolder.respelled(item, under: root)
            var url = file
            var isDownloaded = true
            let name = file.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                url = file.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                isDownloaded = false
            } else if name.hasPrefix(".") {
                files.skipDescendants()
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard fileExtensions.contains(ext) else { continue }
            let values = try? file.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            if let status = values?.ubiquitousItemDownloadingStatus, status == .notDownloaded { isDownloaded = false }
            if !isDownloaded { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
            // One that's been made into a pack (see `Importer`) is that pack.
            if ext == SetList.fileExtension,
               FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension(SetPackage.fileExtension).path) { continue }
            let folders = url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents.dropFirst(base.count)
            found.append(LibraryItem(
                url: url, name: url.deletingPathExtension().lastPathComponent,
                folder: folders.isEmpty ? nil : folders.joined(separator: " / "),
                kind: ext == SetPackage.fileExtension || ext == SetList.fileExtension ? .set : .tune,
                isDownloaded: isDownloaded
            ))
        }
        return found.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.url.path < $1.url.path : order == .orderedAscending
        }
    }

    package func matching(_ search: String) -> [LibraryItem] {
        let words = search.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return items }
        return items.filter { $0.name.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    package func delete(_ item: LibraryItem) throws {
        try FileAccess.write(item.url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
        refresh()
    }

    /// Saves `set` and copies of its tunes as a new pack, numbered if the
    /// name's taken.
    nonisolated package static func createSet(_ set: SetList, relativeTo setURL: URL?, in folder: URL) throws -> URL {
        let url = LibraryFolder.freeURL(for: "\(set.name).\(SetPackage.fileExtension)", in: folder)
        var named = set
        named.name = url.deletingPathExtension().lastPathComponent
        let missing = try SetPackage.create(from: named, relativeTo: setURL, at: url)
        guard missing.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            throw SetPackage.PackageError.missingTunes(missing)
        }
        return url
    }
}
