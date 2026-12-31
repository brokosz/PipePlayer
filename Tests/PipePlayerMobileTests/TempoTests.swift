import Testing
@testable import PipePlayerMobile

struct TempoStepTests {
    @Test func holdingStepsFasterOverTime() {
        #expect(HoldRepeat.interval(afterStep: 1) == 0.4)
        #expect(HoldRepeat.interval(afterStep: 2) == 0.12)
        #expect(HoldRepeat.interval(afterStep: 20) == 0.05)
    }

    @Test func tempoStaysInRange() {
        #expect(TempoRange.clamp(12) == 20)
        #expect(TempoRange.clamp(500) == 248)
        #expect(TempoRange.parse(" 92 ") == 92)
        #expect(TempoRange.parse("fast") == nil)
    }
}
