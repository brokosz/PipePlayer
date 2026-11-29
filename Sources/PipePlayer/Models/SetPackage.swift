import Foundation

/// A `.pipepack`: a set and every tune and harmony it plays, in one file to
/// send to someone. Inside it's an ordinary zip of one folder, holding the
/// `.pipeset` with its files side by side (see `SetList.package`), so it
/// can still be unzipped by hand if renamed `.zip`. Its own extension is
/// what lets a double-click open it in PipePlayer.
///
/// An opened pack is the document: it's unpacked into a hidden cache (see
/// `open`) to play from, and edits are written back into it (`save`).
enum SetPackage {
    static let fileExtension = "pipepack"

    enum PackageError: LocalizedError {
        case zipFailed(String)
        case noSet(String)
        case missingTunes([String])

        var errorDescription: String? {
            switch self {
            case .zipFailed(let name): return "Couldn't write or unpack “\(name)”."
            case .noSet(let name): return "“\(name)” doesn't contain a PipePlayer set."
            case .missingTunes(let names): return "Couldn't save the set: can't find \(names.joined(separator: ", "))."
            }
        }
    }

    /// Writes `set` and its files to `packURL`. Returns the names of tunes
    /// that couldn't be found and were left out.
    @discardableResult
    static func create(from set: SetList, relativeTo setURL: URL?, at packURL: URL) throws -> [String] {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        let folder = staging.appendingPathComponent(packURL.deletingPathExtension().lastPathComponent)
        let missing = try set.package(into: folder, relativeTo: setURL)
        let zipped = staging.appendingPathComponent("out.zip")
        try ditto(["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, zipped.path], name: packURL.lastPathComponent)
        try? fm.removeItem(at: packURL)
        try fm.moveItem(at: zipped, to: packURL)
        return missing
    }

    /// Unpacks `packURL` into a fresh folder under `cacheRoot` and returns
    /// the `.pipeset` inside. The pack itself stays the document — nothing
    /// appears beside it — and edits go back into it via `save`.
    static func open(_ packURL: URL, cacheRoot: URL = defaultCacheRoot) throws -> URL {
        let fm = FileManager.default
        let top = cacheRoot.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: top, withIntermediateDirectories: true)
        do {
            try ditto(["-x", "-k", packURL.path, top.path], name: packURL.lastPathComponent)
            // Made by PipePlayer, the zip holds one folder; a pack zipped by
            // hand may hold the files loose.
            let items = try fm.contentsOfDirectory(at: top, includingPropertiesForKeys: [.isDirectoryKey])
                .filter { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != "__MACOSX" }
            var folder = top
            if items.count == 1, (try? items[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                folder = items[0]
            }
            guard let set = setFile(in: folder) else { throw PackageError.noSet(packURL.lastPathComponent) }
            return set
        } catch {
            try? fm.removeItem(at: top)
            throw error
        }
    }

    /// Writes an edited set back into `packURL`. `setURL` is where the set
    /// sits now (its cached copy); any tune added from elsewhere is copied
    /// in, so the pack stays self-contained. Returns the set as saved and
    /// its new cached location, which replaces the old one. Refuses rather
    /// than quietly dropping a tune that can't be found.
    static func save(_ set: SetList, relativeTo setURL: URL, to packURL: URL, cacheRoot: URL = defaultCacheRoot) throws -> (set: SetList, url: URL) {
        let fm = FileManager.default
        let top = cacheRoot.appendingPathComponent(UUID().uuidString)
        let folder = top.appendingPathComponent(packURL.deletingPathExtension().lastPathComponent)
        do {
            let missing = try set.package(into: folder, relativeTo: setURL)
            guard missing.isEmpty else { throw PackageError.missingTunes(missing) }
            let zipped = top.appendingPathComponent("pack.zip")
            try ditto(["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, zipped.path], name: packURL.lastPathComponent)
            if fm.fileExists(atPath: packURL.path) {
                _ = try fm.replaceItemAt(packURL, withItemAt: zipped)
            } else {
                try fm.moveItem(at: zipped, to: packURL)
            }
        } catch {
            try? fm.removeItem(at: top)
            throw error
        }
        if let old = cacheFolder(holding: setURL, cacheRoot: cacheRoot) { try? fm.removeItem(at: old) }
        let newSetURL = folder.appendingPathComponent("\(set.name).\(SetList.fileExtension)")
        return (try SetList.load(from: newSetURL), newSetURL)
    }

    /// Throws away every unpacked pack. Called at launch, before any tab
    /// opens one; each open unpacks afresh.
    static func clearCache(cacheRoot: URL = defaultCacheRoot) {
        try? FileManager.default.removeItem(at: cacheRoot)
    }

    static var defaultCacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PipePlayer/Packs", isDirectory: true)
    }

    /// The per-open folder under `cacheRoot` that `url` lives in, if any.
    private static func cacheFolder(holding url: URL, cacheRoot: URL) -> URL? {
        let root = cacheRoot.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let path = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard path.count > root.count, Array(path.prefix(root.count)) == root else { return nil }
        return URL(fileURLWithPath: NSString.path(withComponents: Array(path.prefix(root.count + 1))))
    }

    private static func setFile(in folder: URL) -> URL? {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension.lowercased() == SetList.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }

    private static func ditto(_ arguments: [String], name: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw PackageError.zipFailed(name) }
    }
}
