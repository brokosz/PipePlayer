import Foundation

/// A set: tunes played straight through, each once, each at its own tempo
/// (a competition MSR, or three reels to hear how they sit together).
/// Saved as a `.pipeset` JSON file next to the tunes.
///
/// Each tune is stored by its path relative to the set file, so a folder
/// moved or copied with its set still opens; a bookmark is kept as a
/// fallback for a tune that moved on its own.
package struct SetList: Codable, Equatable {
    package var name: String
    package var entries: [Entry]
    /// Locked against edits: tunes, order, harmonies and name stay put, and
    /// tempo changes play but aren't saved. Travels with the file, so a set
    /// sent locked opens locked. A guard against slips, not protection.
    package var isLocked: Bool = false

    package struct Entry: Codable, Equatable, Identifiable {
        package var id: UUID = UUID()
        package var relativePath: String?
        package var bookmark: Data?
        /// The tempo this tune plays at in the set; nil uses the file's.
        package var tempo: Double?
        /// Harmony files played with this tune (band seconds).
        package var harmonies: [FileRef] = []

        package var ref: FileRef { FileRef(relativePath: relativePath, bookmark: bookmark) }

        package init(id: UUID = UUID(), relativePath: String? = nil, bookmark: Data? = nil, tempo: Double? = nil, harmonies: [FileRef] = []) {
            self.id = id
            self.relativePath = relativePath
            self.bookmark = bookmark
            self.tempo = tempo
            self.harmonies = harmonies
        }

        // Sets saved before harmonies existed have no `harmonies` key.
        package init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath)
            bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
            tempo = try c.decodeIfPresent(Double.self, forKey: .tempo)
            harmonies = try c.decodeIfPresent([FileRef].self, forKey: .harmonies) ?? []
        }
    }

    /// A file the set points at: its path relative to the set file, and a
    /// bookmark as fallback.
    package struct FileRef: Codable, Equatable {
        /// Stable across edits, so a harmony's voice (and its mute) keeps
        /// its identity when another harmony is removed.
        package var id: UUID = UUID()
        package var relativePath: String?
        package var bookmark: Data?

        package init(relativePath: String?, bookmark: Data?) {
            self.relativePath = relativePath
            self.bookmark = bookmark
        }

        package init(_ url: URL, relativeTo setURL: URL?) {
            relativePath = setURL.map { SetList.relativePath(of: url, from: $0) }
            bookmark = try? url.bookmarkData()
        }

        package init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath)
            bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
        }
    }

    package static let fileExtension = "pipeset"

    private enum CodingKeys: String, CodingKey { case name, entries, isLocked }

    package init(name: String, entries: [Entry], isLocked: Bool = false) {
        self.name = name
        self.entries = entries
        self.isLocked = isLocked
    }

    // Sets saved before locking existed have no `isLocked` key.
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        entries = try c.decode([Entry].self, forKey: .entries)
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
    }

    package func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(entries, forKey: .entries)
        // Left out when unlocked, so unlocked sets' files don't change.
        if isLocked { try c.encode(true, forKey: .isLocked) }
    }

    package mutating func append(_ url: URL, relativeTo setURL: URL?) {
        let ref = FileRef(url, relativeTo: setURL)
        entries.append(Entry(relativePath: ref.relativePath, bookmark: ref.bookmark))
    }

    package mutating func addHarmony(_ url: URL, toEntry id: UUID, relativeTo setURL: URL?) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var ref = FileRef(url, relativeTo: setURL)
        // The same file again replaces the earlier reference, keeping its id
        // (and so its mute), rather than doubling it.
        if let existing = entries[index].harmonies.firstIndex(where: {
            self.url(for: $0, relativeTo: setURL)?.isSameFile(as: url) ?? false
        }) {
            ref.id = entries[index].harmonies[existing].id
            entries[index].harmonies[existing] = ref
        } else {
            entries[index].harmonies.append(ref)
        }
    }

    package mutating func removeHarmony(at harmonyIndex: Int, fromEntry id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].harmonies.indices.contains(harmonyIndex) else { return }
        entries[index].harmonies.remove(at: harmonyIndex)
    }

    /// The tune's file: its relative path when that file exists, else
    /// wherever its bookmark leads.
    package func url(for entry: Entry, relativeTo setURL: URL?) -> URL? {
        url(for: entry.ref, relativeTo: setURL)
    }

    package func url(for ref: FileRef, relativeTo setURL: URL?) -> URL? {
        if let setURL, let path = ref.relativePath {
            let candidate = URL(fileURLWithPath: path, relativeTo: setURL.deletingLastPathComponent()).standardizedFileURL
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        if let bookmark = ref.bookmark {
            var isStale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale),
               FileManager.default.fileExists(atPath: url.path) { return url }
        }
        // Last resort: a file of the same name beside the set, for a set
        // whose tunes were gathered into its folder by hand.
        if let setURL, let name = ref.relativePath.map({ ($0 as NSString).lastPathComponent }) {
            let candidate = setURL.deletingLastPathComponent().appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Copies the set and every file it points at into `folder` (created
    /// if needed), side by side, and writes the set there as
    /// `<name>.pipeset` with plain relative paths and no bookmarks — a
    /// folder that opens on anyone's Mac. Returns the names of tunes that
    /// couldn't be found and were left out.
    @discardableResult
    package func package(into folder: URL, relativeTo setURL: URL?) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var copied: [(source: URL, name: String)] = []
        var missing: [String] = []

        func copy(_ ref: FileRef) throws -> FileRef? {
            guard let source = url(for: ref, relativeTo: setURL) else {
                missing.append(ref.relativePath.map { ($0 as NSString).lastPathComponent } ?? "Unknown file")
                return nil
            }
            var out = ref
            out.bookmark = nil
            if let done = copied.first(where: { $0.source.isSameFile(as: source) }) {
                out.relativePath = done.name
                return out
            }
            let name = Self.uniqueName(for: source.lastPathComponent, taken: Set(copied.map { $0.name.lowercased() }))
            try fm.copyItem(at: source, to: folder.appendingPathComponent(name))
            copied.append((source, name))
            out.relativePath = name
            return out
        }

        var packaged = self
        packaged.entries = []
        for entry in entries {
            guard let tune = try copy(entry.ref) else { continue }
            var e = entry
            e.relativePath = tune.relativePath
            e.bookmark = nil
            e.harmonies = try entry.harmonies.compactMap(copy)
            packaged.entries.append(e)
        }
        try packaged.write(to: folder.appendingPathComponent("\(name).\(Self.fileExtension)"))
        return missing
    }

    /// `name`, or `name 2`, `name 3`… — whichever isn't in `taken`
    /// (lowercased, since the default Mac file system ignores case).
    package static func uniqueName(for name: String, taken: Set<String>) -> String {
        guard taken.contains(name.lowercased()) else { return name }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !taken.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }

    /// Recomputes every relative path for a set saved to `newSetURL` —
    /// an untitled set's first save, or Save As somewhere else.
    package mutating func rebase(to newSetURL: URL, from oldSetURL: URL?) {
        for index in entries.indices {
            if let url = url(for: entries[index], relativeTo: oldSetURL) {
                entries[index].relativePath = Self.relativePath(of: url, from: newSetURL)
            }
            for h in entries[index].harmonies.indices {
                if let url = url(for: entries[index].harmonies[h], relativeTo: oldSetURL) {
                    entries[index].harmonies[h].relativePath = Self.relativePath(of: url, from: newSetURL)
                }
            }
        }
    }

    package static func load(from url: URL) throws -> SetList {
        try JSONDecoder().decode(SetList.self, from: Data(contentsOf: url))
    }

    package func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// `file`'s path from the folder holding `setURL`, with `..` as needed.
    package static func relativePath(of file: URL, from setURL: URL) -> String {
        let base = setURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let target = file.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        var common = 0
        while common < base.count, common < target.count, base[common] == target[common] { common += 1 }
        let ups = Array(repeating: "..", count: base.count - common)
        return (ups + target[common...]).joined(separator: "/")
    }
}
