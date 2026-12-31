import CryptoKit
import Foundation

/// Reading and writing files another device may be changing: iCloud waits
/// its turn instead of handing over, or taking, half a file.
package enum FileAccess {
    package static func read<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { url in
            result = Result { try body(url) }
        }
        if let result { return try result.get() }
        throw error ?? CocoaError(.fileReadUnknown)
    }

    package static func write<T>(_ url: URL, options: NSFileCoordinator.WritingOptions = [], _ body: (URL) throws -> T) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &error) { url in
            result = Result { try body(url) }
        }
        if let result { return try result.get() }
        throw error ?? CocoaError(.fileWriteUnknown)
    }
}

extension FileAccess {
    /// Moves or renames a file or folder. One iCloud hasn't brought down
    /// moves as its stand-in.
    package static func move(_ old: URL, to new: URL) throws {
        var error: NSError?
        var result: Result<Void, Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: old, options: .forMoving, writingItemAt: new, options: [], error: &error) { old, new in
            result = Result {
                let fm = FileManager.default
                let source = LibraryFolder.onDisk(old)
                let target = source.path == old.path ? new : LibraryFolder.standIn(for: new)
                if source.path.lowercased() == target.path.lowercased() {
                    // "msr" to "MSR": a disk that ignores case sees the same
                    // name, so go by way of another.
                    let between = source.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                    try fm.moveItem(at: source, to: between)
                    do { try fm.moveItem(at: between, to: target) } catch {
                        try? fm.moveItem(at: between, to: source)
                        throw error
                    }
                } else {
                    try fm.moveItem(at: source, to: target)
                }
                coordinator.item(at: old, didMoveTo: new)
            }
        }
        if let result { return try result.get() }
        throw error ?? CocoaError(.fileWriteUnknown)
    }
}

/// What a file held at some moment, to tell later whether something else
/// has changed it. By contents: dates change when iCloud copies a file.
package struct FileVersion: Equatable {
    private let hash: SHA256.Digest

    package init(of url: URL) throws {
        hash = SHA256.hash(data: try Data(contentsOf: url))
    }
}
