import Foundation
import PipePlayerCore

/// Brings a file from another app (Files, Dropbox, Mail, AirDrop) into the
/// library.
package enum Importer {
    package enum ImportError: LocalizedError, Equatable {
        case setWithoutTunes(String)
        case unsupported(String)

        package var errorDescription: String? {
            switch self {
            case .setWithoutTunes(let name):
                return "“\(name)” only points to its tunes, and they aren't with it. On your Mac, open the set and choose File → Export Set…, then open that file here."
            case .unsupported(let name):
                return "PipePlayer can't open “\(name)”. It opens .bww, .bmw, .abc, .musicxml, .xml, .mxl and .pipepack files."
            }
        }
    }

    /// Copies the file at `url` into `root` and returns the copy. A file
    /// already in the library, or one with the same contents, is used as it
    /// is. A different file of the same name gets a number. A `.pipeset`
    /// becomes a `.pipepack` holding its tunes.
    /// `inbox` is where iOS leaves files other apps send: ours to clear once
    /// the file is in the library.
    package static func importFile(at url: URL, into root: URL, inbox: URL? = nil) throws -> URL {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        guard Library.fileExtensions.contains(ext) else { throw ImportError.unsupported(url.lastPathComponent) }
        let wasSent = inbox.map { isInside(url, $0) } ?? false
        let imported = try bringIn(url, ext, into: root, sentTo: wasSent ? inbox : nil)
        if wasSent { try? FileManager.default.removeItem(at: url) }
        return imported
    }

    private static func bringIn(_ url: URL, _ ext: String, into root: URL, sentTo inbox: URL?) throws -> URL {
        if ext == SetList.fileExtension { return try importSet(at: url, into: root, keepsPlace: inbox == nil) }
        if inbox == nil, isInside(url, root) { return url }

        let data = try FileAccess.read(url) { try Data(contentsOf: $0) }
        if let same = existing(ext, in: root, where: { file in
            !(inbox.map { isInside(file, $0) } ?? false) && (try? Data(contentsOf: file)) == data
        }) { return same }
        let copy = LibraryFolder.freeURL(for: url.lastPathComponent, in: root)
        try FileAccess.write(copy) { try data.write(to: $0, options: .withoutOverwriting) }
        return copy
    }

    private static func importSet(at url: URL, into root: URL, keepsPlace: Bool) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        var set = try SetList.load(from: url)
        set.name = url.deletingPathExtension().lastPathComponent
        let gathered = staging.appendingPathComponent("gathered")
        guard try set.package(into: gathered, relativeTo: url).isEmpty else { throw ImportError.setWithoutTunes(set.name) }

        // Imported before, and not changed since: that one.
        if let same = existing(SetPackage.fileExtension, in: root, where: { pack in
            pack.deletingPathExtension().lastPathComponent == set.name
                && ((try? SetPackage.open(pack, cacheRoot: staging)).map { hasSameFiles(gathered, $0.deletingLastPathComponent()) } ?? false)
        }) { return same }

        let folder = keepsPlace && isInside(url, root) ? url.deletingLastPathComponent() : root
        return try Library.createSet(set, relativeTo: url, in: folder)
    }

    private static func existing(_ ext: String, in root: URL, where matches: (URL) -> Bool) -> URL? {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return nil }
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

    private static func isInside(_ url: URL, _ root: URL) -> Bool {
        let base = root.resolvingSymlinksInPath().pathComponents
        return url.resolvingSymlinksInPath().pathComponents.starts(with: base)
    }
}
