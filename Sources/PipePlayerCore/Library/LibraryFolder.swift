import Foundation

/// Where the library is: the app's iCloud Drive folder ("PipePlayer" in
/// Files and Finder), or a folder on the device without iCloud.
package enum LibraryFolder {
    /// Where the library should be, once it's known whether there's iCloud.
    package enum Home: Equatable {
        case onDevice, iCloud, ask

        package static func choose(foundICloud: Bool, usedICloud: Bool, hasTunesOnDevice: Bool, declined: Bool) -> Home {
            guard foundICloud else { return .onDevice }
            if usedICloud || !hasTunesOnDevice { return .iCloud }
            return declined ? .onDevice : .ask
        }
    }

    package static var onDevice: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Where iOS puts files other apps send, inside `onDevice`. Not part of
    /// the library: `Importer` brings them in.
    package static let inboxName = "Inbox"

    @MainActor
    package static func hasTunes(_ library: Library) -> Bool {
        library.items.contains { $0.folder != inboxName }
    }

    /// Nil without iCloud. Slow the first time, so call it off the main thread.
    package static func iCloud() -> URL? {
        guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { return nil }
        let documents = container.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        return documents
    }

    /// Moves every file across, folders and all. One whose name is taken
    /// there gets a number, so neither is lost. The one named `leaving` stays.
    package static func moveContents(of old: URL, to new: URL, leaving: String? = nil) throws {
        for file in try FileManager.default.contentsOfDirectory(at: old, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles) where file.lastPathComponent != leaving {
            if (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let folder = new.appendingPathComponent(file.lastPathComponent, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try moveContents(of: file, to: folder)
                try FileManager.default.removeItem(at: file)
            } else {
                try FileManager.default.moveItem(at: file, to: freeURL(for: file.lastPathComponent, in: new))
            }
        }
    }

    /// `file`, found by looking through `root`, spelled the way `root` is:
    /// the system may answer with /private/var for /var.
    package static func respelled(_ file: URL, under root: URL) -> URL {
        let base = root.resolvingSymlinksInPath().pathComponents
        let folder = file.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
        guard folder.starts(with: base) else { return file }
        return (folder.dropFirst(base.count) + [file.lastPathComponent]).reduce(root) { $0.appendingPathComponent($1) }
    }

    /// `name` in `folder`, numbered if it's taken.
    package static func freeURL(for name: String, in folder: URL, isFolder: Bool = false) -> URL {
        let taken = takenNames(in: folder)
        guard isFolder else { return folder.appendingPathComponent(SetList.uniqueName(for: name, taken: taken)) }
        // Whole: what follows a dot in a folder's name isn't an extension.
        var free = name, n = 2
        while taken.contains(free.lowercased()) { free = "\(name) \(n)"; n += 1 }
        return folder.appendingPathComponent(free, isDirectory: true)
    }

    /// Lowercased, and counting what iCloud hasn't brought down yet.
    package static func takenNames(in folder: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.map { name in
            name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(".icloud".count)) : name
        }.map { $0.lowercased() })
    }

    /// iCloud's stand-in for `url`, when that's all there is.
    package static func onDisk(_ url: URL) -> URL {
        let waiting = standIn(for: url)
        let fm = FileManager.default
        return !fm.fileExists(atPath: url.path) && fm.fileExists(atPath: waiting.path) ? waiting : url
    }

    package static func standIn(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
    }

    package static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    /// Whether `url` is `folder`, or in it at any depth.
    package static func isInside(_ url: URL, _ folder: URL) -> Bool {
        url.resolvingSymlinksInPath().pathComponents.starts(with: folder.resolvingSymlinksInPath().pathComponents)
    }
}
