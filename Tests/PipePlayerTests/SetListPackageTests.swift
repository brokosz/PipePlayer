import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

struct SetListPackageTests {
    private func tmp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func packagesTunesFlatBesideTheSet() throws {
        let fm = FileManager.default
        let src = try tmp()
        try fm.createDirectory(at: src.appendingPathComponent("x"), withIntermediateDirectories: true)
        try fm.createDirectory(at: src.appendingPathComponent("y"), withIntermediateDirectories: true)
        try "a".write(to: src.appendingPathComponent("x/Tune.bww"), atomically: true, encoding: .utf8)
        try "b".write(to: src.appendingPathComponent("y/Tune.bww"), atomically: true, encoding: .utf8)
        try "h".write(to: src.appendingPathComponent("y/Seconds.bww"), atomically: true, encoding: .utf8)
        let setURL = src.appendingPathComponent("deep/set.pipeset")
        var set = SetList(name: "MSR", entries: [])
        set.append(src.appendingPathComponent("x/Tune.bww"), relativeTo: setURL)
        set.append(src.appendingPathComponent("y/Tune.bww"), relativeTo: setURL)
        set.append(src.appendingPathComponent("x/Tune.bww"), relativeTo: setURL)
        set.entries[0].tempo = 86
        set.addHarmony(src.appendingPathComponent("y/Seconds.bww"), toEntry: set.entries[0].id, relativeTo: setURL)

        let out = try tmp().appendingPathComponent("MSR")
        let missing = try set.package(into: out, relativeTo: setURL)
        #expect(missing.isEmpty)

        let files = try fm.contentsOfDirectory(atPath: out.path).sorted()
        #expect(files == ["MSR.pipeset", "Seconds.bww", "Tune 2.bww", "Tune.bww"])

        let packaged = try SetList.load(from: out.appendingPathComponent("MSR.pipeset"))
        #expect(packaged.entries.map(\.relativePath) == ["Tune.bww", "Tune 2.bww", "Tune.bww"])
        #expect(packaged.entries.allSatisfy { $0.bookmark == nil })
        #expect(packaged.entries[0].harmonies.map(\.relativePath) == ["Seconds.bww"])
        #expect(packaged.entries[0].harmonies.allSatisfy { $0.bookmark == nil })
        #expect(packaged.entries[0].tempo == 86)

        // Moved somewhere else, it still opens.
        let moved = try tmp().appendingPathComponent("Elsewhere")
        try fm.moveItem(at: out, to: moved)
        let url = packaged.url(for: packaged.entries[1], relativeTo: moved.appendingPathComponent("MSR.pipeset"))
        #expect(try String(contentsOf: #require(url), encoding: .utf8) == "b")
    }

    @Test func leavesOutMissingTunesAndSaysSo() throws {
        let set = SetList(name: "S", entries: [.init(relativePath: "nowhere/Gone.bww")])
        let out = try tmp().appendingPathComponent("S")
        let missing = try set.package(into: out, relativeTo: try tmp().appendingPathComponent("s.pipeset"))
        #expect(missing == ["Gone.bww"])
        #expect(try SetList.load(from: out.appendingPathComponent("S.pipeset")).entries.isEmpty)
    }

    @Test func findsATuneByNameBesideTheSet() throws {
        let dir = try tmp()
        try "a".write(to: dir.appendingPathComponent("Tune.bww"), atomically: true, encoding: .utf8)
        let set = SetList(name: "S", entries: [.init(relativePath: "../somewhere/else/Tune.bww")])
        let url = set.url(for: set.entries[0], relativeTo: dir.appendingPathComponent("s.pipeset"))
        #expect(url?.lastPathComponent == "Tune.bww")
    }

    @Test func uniqueNameIgnoresCase() {
        #expect(SetList.uniqueName(for: "a.bww", taken: ["a.bww", "a 2.bww"]) == "a 3.bww")
        #expect(SetList.uniqueName(for: "A.bww", taken: ["a.bww"]) == "A 2.bww")
        #expect(SetList.uniqueName(for: "b.bww", taken: ["a.bww"]) == "b.bww")
    }
}
