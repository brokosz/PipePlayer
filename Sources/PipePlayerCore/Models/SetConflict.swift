import Foundation

/// When the same set was changed in two places: both are kept, the second
/// as "MSR (from iPhone)" beside the first.
package enum SetConflict {
    /// A free name for `device`'s version of the set at `url`.
    package static func copyURL(for url: URL, from device: String) -> URL {
        let suffix = " (from \(device))"
        var name = url.deletingPathExtension().lastPathComponent
        // One that's already a copy doesn't say so twice.
        if name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        let folder = url.deletingLastPathComponent()
        let taken = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        // Not a "/" or ":" from a device's name.
        let file = "\(name)\(suffix).\(url.pathExtension)".replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
        return folder.appendingPathComponent(SetList.uniqueName(for: file, taken: Set(taken.map { $0.lowercased() })))
    }

    /// Saves the version of the set held in `version` beside `url`.
    @discardableResult
    package static func keepVersion(at version: URL, of url: URL, from device: String) throws -> URL {
        let copy = copyURL(for: url, from: device)
        let name = copy.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == SetPackage.fileExtension {
            let cached = try SetPackage.open(version)
            defer { try? FileManager.default.removeItem(at: cached.deletingLastPathComponent()) }
            var set = try SetList.load(from: cached)
            set.name = name
            try SetPackage.create(from: set, relativeTo: cached, at: copy)
        } else {
            var set = try SetList.load(from: version)
            set.name = name
            try set.write(to: copy)
        }
        return copy
    }

    /// Keeps every version iCloud couldn't merge into the file at `url`.
    package static func keepICloudConflicts(of url: URL) {
        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] {
            guard (try? keepVersion(at: version.url, of: url, from: version.localizedNameOfSavingComputer ?? "another device")) != nil else { continue }
            version.isResolved = true
            try? version.remove()
        }
    }
}
