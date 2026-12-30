import Foundation
import Testing
@testable import PipePlayerCore

/// A pretend sandbox: files under `blocked` can't be read until a bookmark
/// to them, or to a folder they're in, is opened.
@MainActor
final class PretendSandbox {
    let folder: URL
    let defaults = SoundSettingsTests.scratch()
    private(set) var opened: Set<String> = []
    private(set) var isBlocking = true

    init() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("FilePermissions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The user picked it in a panel: allowed until the app quits.
    func pick(_ url: URL) { opened.insert(url.path) }

    /// A relaunch forgets everything that was only allowed for that run.
    func relaunch() -> FilePermissions {
        opened = []
        return permissions()
    }

    func canUse(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        return opened.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    func permissions() -> FilePermissions {
        FilePermissions(
            isSandboxed: true, defaults: defaults,
            canRead: { [unowned self] in canUse($0) },
            canWrite: { [unowned self] in canUse($0) },
            makeBookmark: { [unowned self] url in
                guard canUse(url) else { throw CocoaError(.fileReadNoPermission) }
                return try url.bookmarkData()
            },
            openBookmark: { [unowned self] data in
                var isStale = false
                let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale).resolvingSymlinksInPath()
                opened.insert(url.path)
                return url
            }
        )
    }

    @discardableResult
    func file(_ name: String, _ text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

@MainActor
struct FilePermissionsTests {
    @Test func withoutASandboxEverythingIsAllowedAndNothingIsKept() throws {
        let box = try PretendSandbox()
        let tune = try box.file("a.bww")
        let p = FilePermissions(isSandboxed: false, defaults: box.defaults)
        p.remember(tune)
        #expect(p.unlock(tune))
        #expect(p.unlockForWriting(box.folder))
        #expect(box.defaults.object(forKey: FilePermissions.key) == nil)
        // The same bookmark the app has always saved.
        #expect(p.resolve(try p.bookmark(for: tune))?.isSameFile(as: tune) == true)
    }

    @Test func aRememberedFileOpensAfterARelaunch() throws {
        let box = try PretendSandbox()
        let tune = try box.file("a.bww")
        #expect(!box.permissions().unlock(tune))
        box.pick(tune)
        box.permissions().remember(tune)
        #expect(box.relaunch().unlock(tune))
    }

    @Test func aRememberedFolderOpensWhatIsInIt() throws {
        let box = try PretendSandbox()
        let tune = try box.file("Tunes/Reels/a.bww"), other = try box.file("Tunes 2/b.bww")
        let tunes = box.folder.appendingPathComponent("Tunes")
        box.pick(tunes)
        box.permissions().remember(tunes)
        let p = box.relaunch()
        #expect(p.unlock(tune))
        #expect(p.unlockForWriting(tunes))
        #expect(!p.unlock(other)) // "Tunes 2" isn't in "Tunes"
    }

    @Test func aFileThatIsGoneIsNotBlocked() throws {
        let box = try PretendSandbox()
        let gone = box.folder.appendingPathComponent("gone.bww")
        #expect(!box.permissions().isBlocked(gone))
        #expect(box.permissions().isBlocked(try box.file("a.bww")))
    }

    @Test func aTabsBookmarkSurvivesARenameAndARelaunch() throws {
        let box = try PretendSandbox()
        let tune = try box.file("a.bww")
        box.pick(tune)
        let saved = try box.permissions().bookmark(for: tune)
        let renamed = box.folder.appendingPathComponent("b.bww")
        try FileManager.default.moveItem(at: tune, to: renamed)
        #expect(box.relaunch().resolve(saved)?.lastPathComponent == "b.bww")
    }

    @Test func rememberingTheSameFileTwiceKeepsOne() throws {
        let box = try PretendSandbox()
        let tune = try box.file("a.bww")
        box.pick(tune)
        let p = box.permissions()
        p.remember(tune)
        p.remember(tune)
        #expect((box.defaults.dictionary(forKey: FilePermissions.key) ?? [:]).count == 1)
    }

    @Test func theFolderToAskForHoldsEveryBlockedFile() {
        func ask(_ paths: String...) -> String {
            FilePermissions.folder(holding: paths.map { URL(fileURLWithPath: $0) }, home: URL(fileURLWithPath: "/Users/x")).path
        }
        #expect(ask("/Users/x/Tunes/a.bww") == "/Users/x/Tunes")
        #expect(ask("/Users/x/Tunes/Reels/a.bww", "/Users/x/Tunes/Jigs/b.bww") == "/Users/x/Tunes")
        // Not the whole home folder, or the whole disk: one at a time.
        #expect(ask("/Users/x/Tunes/a.bww", "/Users/x/Desktop/b.bww") == "/Users/x/Tunes")
        #expect(ask("/Users/x/Tunes/a.bww", "/Volumes/USB/b.bww") == "/Users/x/Tunes")
    }

    @Test func recentTunesReopenAfterARelaunch() throws {
        let box = try PretendSandbox()
        let tune = try box.file("a.bww")
        box.pick(tune)
        RecentTunes(defaults: box.defaults, permissions: box.permissions()).add(tune)
        #expect(RecentTunes(defaults: box.defaults, permissions: box.relaunch()).urls.map(\.lastPathComponent) == ["a.bww"])
        #expect(box.canUse(tune))
    }
}
