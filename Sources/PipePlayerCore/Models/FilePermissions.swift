import Foundation

/// What the Mac App Store build may open. Its sandbox only allows files the
/// user picked, and forgets those when the app quits, so this keeps
/// bookmarks that carry the permission with them. The GitHub build and iOS
/// aren't limited this way: there, everything is allowed and nothing is kept.
@MainActor
package final class FilePermissions {
    package static let shared = FilePermissions()
    package static let key = "PipePlayer.fileAccess"

    #if os(macOS)
    package nonisolated static let isAppSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    #else
    package nonisolated static let isAppSandboxed = false
    #endif

    package let isSandboxed: Bool
    /// Asks the user for a folder, suggesting one and saying why. Returns
    /// what they chose, or nil. The Mac app sets it to a panel.
    package var askForFolder: ((_ folder: URL, _ reason: String) -> URL?)?

    private let defaults: UserDefaults
    private let canRead: (URL) -> Bool
    private let canWrite: (URL) -> Bool
    private let makeBookmark: (URL) throws -> Data
    private let openBookmark: @MainActor (Data) throws -> URL

    package init(
        isSandboxed: Bool = FilePermissions.isAppSandboxed,
        defaults: UserDefaults = .standard,
        canRead: @escaping (URL) -> Bool = { FileManager.default.isReadableFile(atPath: $0.path) },
        canWrite: @escaping (URL) -> Bool = { FileManager.default.isWritableFile(atPath: $0.path) },
        makeBookmark: @escaping (URL) throws -> Data = FilePermissions.scopedBookmark,
        openBookmark: @escaping @MainActor (Data) throws -> URL = FilePermissions.openScopedBookmark
    ) {
        self.isSandboxed = isSandboxed
        self.defaults = defaults
        self.canRead = canRead
        self.canWrite = canWrite
        self.makeBookmark = makeBookmark
        self.openBookmark = openBookmark
    }

    // MARK: - Bookmarks

    package func bookmark(for url: URL) throws -> Data {
        try isSandboxed ? makeBookmark(url) : url.bookmarkData()
    }

    /// Where a saved bookmark leads now, ready to open; nil when it leads
    /// nowhere.
    package func resolve(_ bookmark: Data) -> URL? {
        if isSandboxed, let url = try? openBookmark(bookmark) { return url }
        // Also one saved by the GitHub build, before its settings moved into
        // the sandbox. It says where the file is, but doesn't open it.
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return nil }
        return unlock(url) || !isBlocked(url) ? url : nil
    }

    // MARK: - Files and folders the user has chosen

    /// Keeps permission for `url`, a file or folder just chosen, for the next
    /// launch.
    package func remember(_ url: URL) {
        guard isSandboxed, let data = try? makeBookmark(url) else { return }
        saved[Self.path(url)] = data
    }

    /// Whether `url` can be read, using a remembered file or folder if it
    /// takes one.
    package func unlock(_ url: URL) -> Bool { unlock(url, canRead) }

    package func unlockForWriting(_ url: URL) -> Bool { unlock(url, canWrite) }

    /// There, but not allowed.
    package func isBlocked(_ url: URL) -> Bool {
        isSandboxed && FileManager.default.fileExists(atPath: url.path) && !canRead(url)
    }

    /// Permission to add and rename files in `folder`, asking for it if need be.
    package func allowChanges(in folder: URL, reason: String) -> Bool {
        if unlockForWriting(folder) { return true }
        guard let chosen = askForFolder?(folder, reason) else { return false }
        remember(chosen)
        return unlockForWriting(folder)
    }

    private func unlock(_ url: URL, _ allowed: (URL) -> Bool) -> Bool {
        guard isSandboxed, !allowed(url) else { return true }
        // The file's own, then the nearest folder's.
        var path = Self.path(url)
        let saved = saved
        while true {
            if let data = saved[path], (try? openBookmark(data)) != nil, allowed(url) { return true }
            guard path != "/" else { return false }
            path = (path as NSString).deletingLastPathComponent
        }
    }

    private var saved: [String: Data] {
        get { defaults.dictionary(forKey: Self.key) as? [String: Data] ?? [:] }
        set { defaults.set(newValue, forKey: Self.key) }
    }

    private static func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    /// The folder to ask for so `files` can be opened: the one that holds
    /// them all, unless that's the whole home folder or more. Then it's the
    /// first one's.
    package nonisolated static func folder(holding files: [URL], home: URL = realHome) -> URL {
        let folders = files.map { $0.standardizedFileURL.deletingLastPathComponent().pathComponents }
        guard let first = folders.first else { return home }
        let common = folders.dropFirst().reduce(first) { common, next in
            zip(common, next).prefix { $0 == $1 }.map(\.0)
        }
        let isTooMuch = home.standardizedFileURL.pathComponents.starts(with: common) || common.count < 3
        return URL(fileURLWithPath: NSString.path(withComponents: isTooMuch ? first : common), isDirectory: true)
    }

    /// The user's own home folder. In the sandbox, the usual ways of asking
    /// give the app's container.
    package nonisolated static var realHome: URL {
        #if os(macOS)
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        #endif
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    // MARK: - The real thing

    package nonisolated static func scopedBookmark(for url: URL) throws -> Data {
        #if os(macOS)
        try url.bookmarkData(options: .withSecurityScope)
        #else
        try url.bookmarkData()
        #endif
    }

    /// Opens a bookmark for as long as the app runs: a tab may save its set
    /// at any time.
    package static func openScopedBookmark(_ data: Data) throws -> URL {
        var isStale = false
        #if os(macOS)
        let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
        // Each start uses up a little of a fixed supply, so once per file.
        if !openedPaths.contains(url.path), url.startAccessingSecurityScopedResource() { openedPaths.insert(url.path) }
        #else
        let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale)
        #endif
        return url
    }

    private static var openedPaths: Set<String> = []
}
