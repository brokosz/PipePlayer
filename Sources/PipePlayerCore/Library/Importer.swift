import Foundation

/// Brings a file from another app (Files, Dropbox, Mail, AirDrop) into the
/// library.
package enum Importer {
    package enum ImportError: LocalizedError, Equatable {
        case setWithoutTunes(String)
        case unsupported(String)
        case noTunes(String)
        case holdsLibrary(String)

        package var errorDescription: String? {
            switch self {
            case .setWithoutTunes(let name):
                #if os(macOS)
                return "“\(name)” only points to its tunes, and they can't be opened from here. Open the set, choose File → Export Set…, then add that file."
                #else
                return "“\(name)” only points to its tunes, and they aren't with it. On your Mac, open the set and choose File → Export Set…, then open that file here."
                #endif
            case .unsupported(let name):
                return "PipePlayer can't open “\(name)”. It opens .bww, .bmw, .abc, .musicxml, .xml, .mxl and .pipepack files."
            case .noTunes(let name):
                return "There are no tunes or sets in “\(name)”."
            case .holdsLibrary(let name):
                return "“\(name)” is, or holds, your library, so it can't be added to it."
            }
        }
    }

    /// Copies the file at `url` into `folder`, somewhere in the library at
    /// `library` (or the library itself), and returns the copy. A file
    /// already in the library, or one with the same contents, is used as it
    /// is. A different file of the same name gets a number. A `.pipeset`
    /// becomes a `.pipepack` holding its tunes.
    /// `inbox` is where iOS leaves files other apps send: ours to clear once
    /// the file is in the library.
    package static func importFile(at url: URL, into folder: URL, inbox: URL? = nil, library root: URL? = nil) throws -> URL {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        guard Library.fileExtensions.contains(ext) else { throw ImportError.unsupported(url.lastPathComponent) }
        let wasSent = inbox.map { LibraryFolder.isInside(url, $0) } ?? false
        let imported = try bringIn(url, ext, into: folder, library: root ?? folder, sentTo: wasSent ? inbox : nil)
        if wasSent { try? FileManager.default.removeItem(at: url) }
        return imported
    }

    /// Copies the tunes and sets in the folder at `url` into `folder`, laid
    /// out as they are, joining a folder of the same name. What's been
    /// copied before isn't again. Says which files couldn't be, and carries on.
    package static func importFolder(at url: URL, into folder: URL, library root: URL) throws -> (added: [URL], problems: [String]) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard !LibraryFolder.isInside(root, url) else { throw ImportError.holdsLibrary(url.lastPathComponent) }
        guard !LibraryFolder.isInside(url, root) else { return ([], []) }

        var found = false, added: [URL] = [], problems: [String] = []
        func copy(_ source: URL, into parent: URL) throws {
            // One that differs only by case is the same folder on most Macs.
            let name = source.lastPathComponent
            let there = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
            let same = there.contains(name) ? name : there.first { $0.lowercased() == name.lowercased() }
            let folder = parent.appendingPathComponent(same ?? name, isDirectory: true)
            let children = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsHiddenFiles)
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for child in children {
                do {
                    if LibraryFolder.isFolder(child) {
                        try copy(child, into: folder)
                        continue
                    }
                    let ext = child.pathExtension.lowercased()
                    guard Library.fileExtensions.contains(ext) else { continue }
                    found = true
                    if !FileManager.default.fileExists(atPath: folder.path) {
                        try FileAccess.write(folder) { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
                    }
                    // Only what's in the folder itself counts as the same file:
                    // one elsewhere in the library would leave a gap here.
                    let before = LibraryFolder.takenNames(in: folder)
                    let copy = ext == SetList.fileExtension
                        ? try importSet(at: child, into: folder, sameIn: folder, isShallow: true)
                        : try copyFile(child, ext, into: folder, sameIn: folder, isShallow: true)
                    if !before.contains(copy.lastPathComponent.lowercased()) { added.append(copy) }
                } catch {
                    problems.append(error.localizedDescription)
                }
            }
        }
        try copy(url, into: folder)
        guard found || !problems.isEmpty else { throw ImportError.noTunes(url.lastPathComponent) }
        return (added, problems)
    }

    private static func bringIn(_ url: URL, _ ext: String, into folder: URL, library root: URL, sentTo inbox: URL?) throws -> URL {
        let isInLibrary = inbox == nil && LibraryFolder.isInside(url, root)
        if ext == SetList.fileExtension {
            return try importSet(at: url, into: isInLibrary ? url.deletingLastPathComponent() : folder, sameIn: root)
        }
        return isInLibrary ? url : try copyFile(url, ext, into: folder, sameIn: root, inbox: inbox)
    }

    private static func copyFile(_ url: URL, _ ext: String, into folder: URL, sameIn place: URL, isShallow: Bool = false, inbox: URL? = nil) throws -> URL {
        let data = try FileAccess.read(url) { try Data(contentsOf: $0) }
        if let same = existing(ext, in: place, isShallow: isShallow, where: { file in
            !(inbox.map { LibraryFolder.isInside(file, $0) } ?? false) && (try? Data(contentsOf: file)) == data
        }) { return same }
        let copy = LibraryFolder.freeURL(for: url.lastPathComponent, in: folder)
        try FileAccess.write(copy) { try data.write(to: $0, options: .withoutOverwriting) }
        return copy
    }

    private static func importSet(at url: URL, into folder: URL, sameIn place: URL, isShallow: Bool = false) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        var set = try SetList.load(from: url)
        set.name = url.deletingPathExtension().lastPathComponent
        let gathered = staging.appendingPathComponent("gathered")
        guard try set.package(into: gathered, relativeTo: url).isEmpty else { throw ImportError.setWithoutTunes(set.name) }

        // Imported before, and not changed since: that one.
        if let same = existing(SetPackage.fileExtension, in: place, isShallow: isShallow, where: { pack in
            pack.deletingPathExtension().lastPathComponent == set.name
                && ((try? SetPackage.open(pack, cacheRoot: staging)).map { hasSameFiles(gathered, $0.deletingLastPathComponent()) } ?? false)
        }) { return same }

        return try Library.createSet(set, relativeTo: url, in: folder)
    }

    private static func existing(_ ext: String, in root: URL, isShallow: Bool, where matches: (URL) -> Bool) -> URL? {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: isShallow ? [.skipsHiddenFiles, .skipsSubdirectoryDescendants] : .skipsHiddenFiles) else { return nil }
        for case let file as URL in files where file.pathExtension.lowercased() == ext && matches(file) {
            return LibraryFolder.respelled(file, under: root)
        }
        return nil
    }

    private static func hasSameFiles(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: a.path).sorted(),
              names == (try? fm.contentsOfDirectory(atPath: b.path).sorted()) else { return false }
        return names.allSatisfy { fm.contentsEqual(atPath: a.appendingPathComponent($0).path, andPath: b.appendingPathComponent($0).path) }
    }
}
