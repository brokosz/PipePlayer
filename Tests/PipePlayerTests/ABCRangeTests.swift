import Testing
@testable import PipePlayer
@testable import PipePlayerCore

/// Session tunes go below low G and above high A. Those notes play in the
/// chanter's octave; dropping them would lose their time too.
struct ABCRangeTests {
    private func notes(_ body: String) throws -> [NoteEvent] {
        try ABCParser.parse("X:1\nT:T\nM:6/8\nL:1/8\nK:G\n\(body)\n").parts.flatMap(\.measures).flatMap(\.notes)
    }

    @Test func notesOffTheChanterPlayInItsOctave() throws {
        let all = try notes("C D E F G A|B c d e f g|a b|")
        #expect(all.map(\.pitch) == [.c, .d, .e, .f, .lowG, .lowA, .b, .c, .d, .e, .f, .highG, .highA, .b])
    }

    @Test func theyKeepTheirLength() throws {
        #expect(try notes("D2B BAG|").map(\.duration) == [1, 0.5, 0.5, 0.5, 0.5])
        #expect(try notes("D>E|").map(\.duration) == [0.75, 0.25])
    }

    @Test func everyBarOfOutOnTheOceanIsFull() throws {
        let tune = try ABCParser.parse("""
        X: 1
        T: Out On The Ocean
        R: jig
        M: 6/8
        L: 1/8
        K: Gmaj
        |:D2B BAG|BdB A2B|GED G2A|B2B AGE|
        D2B BAG|BdB A2B|GED G2A|1 BGE G2E:|2 BGE GBd||
        |:e2e edB|ege edB|d2B def|gfe dBA|
        G2A B2d|ege dBA|GED G2A|1 BGE GBd:|2 BGE G3||
        """)
        let bars = tune.parts.flatMap(\.measures)
        #expect(bars.count == 18)
        #expect(bars.allSatisfy { $0.notes.reduce(0) { $0 + $1.duration } == 3 })
        #expect(PlayOrder.passes(of: tune).map(\.measures.count) == [8, 8, 8, 8])
    }

    /// Chord names and labels aren't notes, though they're spelled like them.
    @Test func quotedTextIsNotPlayed() throws {
        #expect(try notes("\"Em\"e2 \"D7/F#\"A \"dbr\"B|\"C\"c3|").map(\.pitch) == [.e, .lowA, .b, .c])
        #expect(try notes("\"| D:\"A3|B3|").map(\.pitch) == [.lowA, .b])
        // Never closed: only the mark itself is skipped.
        #expect(try notes("\"A3|B3|").map(\.pitch) == [.lowA, .b])
    }

    @Test func decorationsAreNotPlayed() throws {
        #expect(try notes("!fermata!A !D.C.!B|").map(\.pitch) == [.lowA, .b])
        // Older files end a line with a lone "!".
        #expect(try notes("A B|!\nc d|!").map(\.pitch) == [.lowA, .b, .c, .d])
        #expect(try notes("A B|!c d|!").map(\.pitch) == [.lowA, .b, .c, .d])
    }
}
