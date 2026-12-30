import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

struct TuneMetadataEditorTests {
    typealias E = TuneMetadataEditor

    static let bww = "Bagpipe Reader:1.0\r\nTuneTempo,86\r\n\"Molly\",(T,L,0,0,Times New Roman,16,700,0,0,18,0,0,0)\r\n\"Reel.\",(Y,C,0,0,Times New Roman,14,400,0,0,18,0,0,0)\r\n\r\n& sharpf sharpc C_ LA_4 !t\r\n"

    @Test func bwwReplacesJustTheValue() throws {
        let out = try E.bww(Self.bww, field: .title, value: "Molly On The Shore")
        #expect(out == Self.bww.replacingOccurrences(of: "\"Molly\",", with: "\"Molly On The Shore\","))
    }

    @Test func bwwAddsAComposerAfterTheTypeWithTheFilesLineEndings() throws {
        let out = try E.bww(Self.bww, field: .composer, value: "Trad.")
        #expect(out.contains("\"Reel.\",(Y,C,0,0,Times New Roman,14,400,0,0,18,0,0,0)\r\n\"Trad.\",(M,R,"))
        #expect(!out.contains("\n\"Trad.\"") || out.contains("\r\n\"Trad.\""))
        let tune = try BWWParser.parse(out)
        #expect(tune.composer == "Trad.")
    }

    @Test func bwwRemovesTheType() throws {
        let out = try E.bww(Self.bww, field: .type, value: nil)
        #expect(!out.contains("(Y,"))
        #expect(try BWWParser.parse(out).typeText == nil)
    }

    @Test func bwwChangingTheTypeChangesTheRhythm() throws {
        let out = try E.bww(Self.bww, field: .type, value: "Jig")
        let tune = try BWWParser.parse(out)
        #expect(tune.typeText == "Jig")
        #expect(tune.rhythm == .jig)
    }

    static let abc = "X:1\nT:The Old Title\nM:2/4\nL:1/8\nK:HP\n|: A2 B2 :|\n"

    @Test func abcEditsAndAddsFields() throws {
        var out = try E.abc(Self.abc, field: .title, value: "New")
        #expect(out.contains("T:New\n") && !out.contains("Old Title"))
        out = try E.abc(out, field: .composer, value: "Trad")
        out = try E.abc(out, field: .type, value: "Reel")
        let tune = try ABCParser.parse(out)
        #expect(tune.title == "New")
        #expect(tune.composer == "Trad")
        #expect(tune.rhythm == .reel)
        out = try E.abc(out, field: .composer, value: nil)
        #expect(try ABCParser.parse(out).composer == nil)
    }

    @Test func abcWithSeveralTunesIsLeftAlone() {
        let two = Self.abc + "\nX:2\nT:Two\nK:HP\nA2|\n"
        #expect(throws: E.EditError.self) { try E.abc(two, field: .title, value: "X") }
    }

    static let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <score-partwise version="3.1">
      <work>
        <work-title>Old</work-title>
        </work>
      <identification>
        <encoding><software>MuseScore</software></encoding>
        </identification>
      <credit page="1"><credit-words justify="center">Old</credit-words></credit>
      <part-list><score-part id="P1"><part-name>Pipes</part-name></score-part></part-list>
      <part id="P1"><measure number="1"><attributes><divisions>1</divisions><time><beats>2</beats><beat-type>4</beat-type></time></attributes>
        <note><pitch><step>A</step><octave>4</octave></pitch><duration>2</duration></note></measure></part>
    </score-partwise>
    """

    @Test func musicXMLTitleUpdatesTheCreditToo() throws {
        let out = E.musicXML(Self.xml, field: .title, value: "R&B", old: "Old")
        #expect(out.contains("<work-title>R&amp;B</work-title>"))
        #expect(out.contains(">R&amp;B</credit-words>"))
        #expect(try MusicXMLParser.parseVoices(Data(out.utf8))[0].tune.title == "R&B")
    }

    @Test func musicXMLAddsComposerAndType() throws {
        var out = E.musicXML(Self.xml, field: .composer, value: "Skinner", old: nil)
        out = E.musicXML(out, field: .type, value: "Strathspey", old: nil)
        let tune = try MusicXMLParser.parseVoices(Data(out.utf8))[0].tune
        #expect(tune.composer == "Skinner")
        #expect(tune.typeText == "Strathspey")
        #expect(tune.rhythm == .strathspey)
        out = E.musicXML(out, field: .type, value: nil, old: "Strathspey")
        #expect(try MusicXMLParser.parseVoices(Data(out.utf8))[0].tune.typeText == nil)
    }

    @Test func musicXMLWithNoIdentificationGetsOne() throws {
        let bare = Self.xml.replacingOccurrences(of: "<identification>\n    <encoding><software>MuseScore</software></encoding>\n    </identification>\n", with: "")
        #expect(!bare.contains("identification"))
        let out = E.musicXML(bare, field: .composer, value: "Trad", old: nil)
        #expect(try MusicXMLParser.parseVoices(Data(out.utf8))[0].tune.composer == "Trad")
    }

    @Test func refusesQuotesInBWWAndEmptyTitles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bww")
        try Self.bww.write(to: url, atomically: true, encoding: .utf8)
        #expect(throws: E.EditError.self) { try E.set(.title, to: "A \"B\"", old: nil, in: url) }
        #expect(throws: E.EditError.self) { try E.set(.title, to: " ", old: nil, in: url) }
    }

    @Test func keepsALatin1FileLatin1() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bww")
        try Self.bww.replacingOccurrences(of: "Molly", with: "Mòlly").data(using: .isoLatin1)!.write(to: url)
        try E.set(.composer, to: "Trad.", old: nil, in: url)
        let data = try Data(contentsOf: url)
        #expect(String(data: data, encoding: .utf8) == nil)
        #expect(try TuneFileLoader.load(from: url).title == "Mòlly")
    }

    @Test func editsTheScoreInsideAnMXL() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try "application/vnd.recordare.musicxml".write(to: dir.appendingPathComponent("mimetype"), atomically: true, encoding: .utf8)
        try #"<?xml version="1.0"?><container><rootfiles><rootfile full-path="score.xml"/></rootfiles></container>"#
            .write(to: dir.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
        try Self.xml.write(to: dir.appendingPathComponent("score.xml"), atomically: true, encoding: .utf8)
        let mxl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mxl")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = dir
        zip.arguments = ["-q", "-X", "-r", mxl.path, "mimetype", "META-INF", "score.xml"]
        try zip.run(); zip.waitUntilExit()

        try E.set(.title, to: "Newer", old: "Old", in: mxl)
        #expect(try TuneFileLoader.load(from: mxl).title == "Newer")
    }
}
