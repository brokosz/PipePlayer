import Foundation

/// The Open Recent list, shared by every tab. Was a per-`AppState` copy
/// loaded once at init, so a file opened in one tab didn't show up in
/// another tab's menu until relaunch.
///
/// Stored as bookmarks rather than paths, same as each tab's own tune, so a
/// file moved or renamed since it was opened stays on the list.
@MainActor
package final class RecentTunes: ObservableObject {
    package static let shared = RecentTunes()

    @Published package private(set) var urls: [URL] = []

    private let defaults: UserDefaults
    private let permissions: FilePermissions
    private let maxCount = 10
    package static let bookmarksKey = "PipePlayer.recentFileBookmarks"
    /// Pre-bookmark versions stored plain paths here. Read once to migrate.
    package static let legacyPathsKey = "PipePlayer.recentFileURLs"

    package init(defaults: UserDefaults = .standard, permissions: FilePermissions = .shared) {
        self.defaults = defaults
        self.permissions = permissions
        load()
    }

    package func add(_ url: URL) {
        var list = urls.filter { !$0.isSameFile(as: url) }
        list.insert(url, at: 0)
        if list.count > maxCount { list.removeLast(list.count - maxCount) }
        urls = list
        save()
    }

    /// A file renamed or moved by the app itself: takes the old entry's
    /// place rather than leaving a dead one behind.
    package func replace(_ old: URL, with new: URL) {
        guard let index = urls.firstIndex(where: { $0.path == old.path }) else {
            add(new)
            return
        }
        var list = urls
        list[index] = new
        list = list.enumerated().filter { $0.offset == index || !$0.element.isSameFile(as: new) }.map(\.element)
        urls = list
        save()
    }

    /// Moved in the library: `old` may be a folder holding some of these.
    package func moved(from old: URL, to new: URL) {
        let list = urls.map { $0.moved(from: old, to: new) ?? $0 }
        guard list != urls else { return }
        urls = list
        save()
    }

    package func clear() {
        urls = []
        save()
    }

    private func load() {
        if let bookmarks = defaults.array(forKey: Self.bookmarksKey) as? [Data] {
            urls = bookmarks.compactMap { data in
                guard let url = permissions.resolve(data),
                      FileManager.default.fileExists(atPath: url.path) else { return nil }
                return url
            }
        } else if let paths = defaults.array(forKey: Self.legacyPathsKey) as? [String] {
            urls = paths
                .map { URL(fileURLWithPath: $0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            defaults.removeObject(forKey: Self.legacyPathsKey)
        }
        // Re-saving refreshes any stale bookmarks and drops dead entries.
        save()
    }

    private func save() {
        defaults.set(urls.compactMap { try? permissions.bookmark(for: $0) }, forKey: Self.bookmarksKey)
    }
}

extension URL {
    /// Where this is once `old`, a file or a folder it's in, has moved to
    /// `new`. Nil if it's neither.
    package func moved(from old: URL, to new: URL) -> URL? {
        for (path, base) in [
            (Self.plainComponents(standardizedFileURL), Self.plainComponents(old.standardizedFileURL)),
            (Self.plainComponents(resolvingSymlinksInPath()), Self.plainComponents(old.resolvingSymlinksInPath())),
        ] where path.starts(with: base) {
            return path.dropFirst(base.count).reduce(new) { $0.appendingPathComponent($1) }
        }
        return nil
    }

    /// Without the /private that /var and /tmp are really in. The system
    /// answers either way, and only takes it off itself while the file's
    /// there, which one that has moved isn't.
    private static func plainComponents(_ url: URL) -> [String] {
        let parts = url.pathComponents
        guard parts.count > 2, parts[1] == "private", ["var", "tmp", "etc"].contains(parts[2]) else { return parts }
        return [parts[0]] + parts.dropFirst(2)
    }

    /// By file identity, not path string — a resolved bookmark can come
    /// back spelled differently (symlinks, case) than the URL it was made
    /// from.
    package func isSameFile(as other: URL) -> Bool {
        if let a = currentFileIdentifier, let b = other.currentFileIdentifier {
            return a.isEqual(b)
        }
        return resolvingSymlinksInPath().path == other.resolvingSymlinksInPath().path
    }

    /// Read from the disk each time. A URL remembers its identifier until the
    /// run loop next turns, and an atomic save puts a new file at the path,
    /// so a URL asked before and after a save would stop matching itself.
    private var currentFileIdentifier: (any NSCopying & NSSecureCoding & NSObjectProtocol)? {
        var url = self
        url.removeCachedResourceValue(forKey: .fileResourceIdentifierKey)
        return try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    }
}
