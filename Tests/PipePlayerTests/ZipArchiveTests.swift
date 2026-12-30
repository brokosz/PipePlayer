import Foundation
import Testing
@testable import PipePlayer
@testable import PipePlayerCore

/// The app's own zip code against the tools it replaced, and against files
/// that are broken or hostile.
struct ZipArchiveTests {
    private func tmp() throws -> URL { try SetPackageTests.tmp() }

    private func run(_ tool: String, _ arguments: [String], in folder: URL? = nil) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.currentDirectoryURL = folder
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        try #require(p.terminationStatus == 0)
    }

    /// `Band/` holding a long file, an empty one, an accented one and a folder.
    private func sampleFolder() throws -> URL {
        let folder = try tmp().appendingPathComponent("Band")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Seconds"), withIntermediateDirectories: true)
        try long.write(to: folder.appendingPathComponent("Reel.bww"))
        try Data().write(to: folder.appendingPathComponent("Empty.abc"))
        try Data("port".utf8).write(to: folder.appendingPathComponent("Cailín Óg.abc"))
        try Data("low".utf8).write(to: folder.appendingPathComponent("Seconds/Reel.bww"))
        return folder
    }
    private let long = Data(String(repeating: "LA_4 B_8 !t ", count: 5000).utf8)

    private func expectSample(in folder: URL) throws {
        #expect(try Data(contentsOf: folder.appendingPathComponent("Reel.bww")) == long)
        #expect(try Data(contentsOf: folder.appendingPathComponent("Empty.abc")).isEmpty)
        #expect(try Data(contentsOf: folder.appendingPathComponent("Cailín Óg.abc")) == Data("port".utf8))
        #expect(try Data(contentsOf: folder.appendingPathComponent("Seconds/Reel.bww")) == Data("low".utf8))
    }

    /// A zip of one stored file, built by hand so its fields can lie.
    private func handmade(path: String, contents: Data = Data("x".utf8), claimedSize: Int? = nil, crc: UInt32? = nil) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xffff) + le16(v >> 16 & 0xffff) }
        let name = [UInt8](path.utf8)
        let size = claimedSize ?? contents.count
        let method = claimedSize == nil ? 0 : 8
        // Lists, not long sums: Xcode 16 gives up working out their types.
        let shared: [[UInt8]] = [
            le16(20), le16(0x800), le16(method), le32(0), le32(Int(crc ?? ZipArchive.crc32(contents))),
            le32(contents.count), le32(size), le16(name.count), le16(0),
        ]
        let sharedBytes: [UInt8] = Array(shared.joined())
        let localParts: [[UInt8]] = [[0x50, 0x4b, 3, 4], sharedBytes, name, [UInt8](contents)]
        let local: [UInt8] = Array(localParts.joined())
        let centralParts: [[UInt8]] = [
            [0x50, 0x4b, 1, 2], le16(20), sharedBytes, le16(0), le16(0), le16(0), le32(0), le32(0), name,
        ]
        let central: [UInt8] = Array(centralParts.joined())
        let endParts: [[UInt8]] = [
            [0x50, 0x4b, 5, 6], le16(0), le16(0), le16(1), le16(1), le32(central.count), le32(local.count), le16(0),
        ]
        let end: [UInt8] = Array(endParts.joined())
        return Data(local + central + end)
    }

    @Test func readsWhatDittoWrites() throws {
        let folder = try sampleFolder()
        let zip = try tmp().appendingPathComponent("a.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, zip.path])
        let out = try tmp()
        try ZipArchive(data: Data(contentsOf: zip)).extractAll(to: out)
        try expectSample(in: out.appendingPathComponent("Band"))
    }

    @Test func readsWhatZipWrites() throws {
        let folder = try sampleFolder()
        let zip = try tmp().appendingPathComponent("a.zip")
        try run("/usr/bin/zip", ["-q", "-r", zip.path, "Band"], in: folder.deletingLastPathComponent())
        let out = try tmp()
        try ZipArchive(data: Data(contentsOf: zip)).extractAll(to: out)
        try expectSample(in: out.appendingPathComponent("Band"))
    }

    /// Older copies of the app, and people who rename a pack to .zip.
    @Test func dittoAndUnzipReadWhatWeWrite() throws {
        let zip = try tmp().appendingPathComponent("a.zip")
        try ZipArchive.archive(folder: sampleFolder()).write(to: zip)
        #expect(try Data(contentsOf: zip).count < long.count / 4)
        let out = try tmp()
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
        try expectSample(in: out.appendingPathComponent("Band"))
        try run("/usr/bin/unzip", ["-tq", zip.path])
    }

    @Test func roundTrips() throws {
        let out = try tmp()
        try ZipArchive(data: ZipArchive.archive(folder: sampleFolder())).extractAll(to: out)
        try expectSample(in: out.appendingPathComponent("Band"))
    }

    @Test(arguments: ["../out.bww", "a/../../out.bww", "/tmp/out.bww"])
    func refusesPathsOutsideTheFolder(path: String) throws {
        let out = try tmp().appendingPathComponent("in")
        #expect(throws: ZipArchive.ZipError.self) { try ZipArchive(data: handmade(path: path)).extractAll(to: out) }
        #expect(!FileManager.default.fileExists(atPath: out.deletingLastPathComponent().appendingPathComponent("out.bww").path))
    }

    @Test func refusesAnOversizedEntry() throws {
        let zip = try ZipArchive(data: handmade(path: "big.bww", claimedSize: ZipArchive.maxUnpackedSize + 1))
        #expect(throws: ZipArchive.ZipError.self) { try zip.contents(of: "big.bww") }
        #expect(throws: ZipArchive.ZipError.self) { try zip.extractAll(to: try tmp()) }
    }

    @Test func refusesABadChecksum() throws {
        let zip = try ZipArchive(data: handmade(path: "a.bww", crc: 1))
        #expect(throws: ZipArchive.ZipError.self) { try zip.contents(of: "a.bww") }
    }

    /// Cut off anywhere, it throws; it never crashes.
    @Test func refusesATruncatedFile() throws {
        let whole = try ZipArchive.archive(folder: sampleFolder())
        for length in stride(from: 0, to: whole.count, by: 7) {
            #expect(throws: (any Error).self) { try ZipArchive(data: whole.prefix(length)).extractAll(to: try tmp()) }
        }
        #expect(throws: ZipArchive.ZipError.self) { try ZipArchive(data: Data("not a zip at all, honest".utf8)) }
    }

    /// Any one byte wrong: an error or the right answer, never a crash.
    @Test func survivesDamage() throws {
        let whole = try ZipArchive.archive(folder: sampleFolder())
        for index in whole.indices {
            var damaged = whole
            damaged[index] ^= 0xff
            guard let zip = try? ZipArchive(data: damaged) else { continue }
            for entry in zip.entries { _ = try? zip.contents(of: entry.path) }
        }
    }

    @Test func replacingLeavesOtherEntriesAsTheyWere() throws {
        let folder = try sampleFolder()
        let url = try tmp().appendingPathComponent("a.zip")
        try run("/usr/bin/zip", ["-q", "-r", url.path, "Band"], in: folder.deletingLastPathComponent())
        let before = try ZipArchive(data: Data(contentsOf: url))
        let after = try ZipArchive(data: before.replacing("Band/Reel.bww", with: Data("new".utf8)))
        #expect(after.entries.map(\.path) == before.entries.map(\.path))
        #expect(try after.contents(of: "Band/Reel.bww") == Data("new".utf8))
        for path in before.entries.map(\.path) where path != "Band/Reel.bww" {
            #expect(after.storedRecord(of: path) == before.storedRecord(of: path))
        }
        try before.replacing("Band/Reel.bww", with: long).write(to: url)
        try run("/usr/bin/unzip", ["-tq", url.path])
    }

    @Test func aMissingEntryThrows() throws {
        #expect(throws: ZipArchive.ZipError.self) { try ZipArchive(data: handmade(path: "a")).contents(of: "b") }
    }
}
