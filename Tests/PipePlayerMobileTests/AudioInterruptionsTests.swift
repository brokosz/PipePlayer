import Foundation
import Testing
@testable import PipePlayerCore
@testable import PipePlayerMobile

@Suite(.serialized)
@MainActor
struct AudioInterruptionsTests {
    private func playing(tunes: Int = 1) throws -> AppState {
        let root = try scratchFolder()
        let state = AppState(recents: scratchRecents())
        let urls = try (1...tunes).map { n in
            let url = root.appendingPathComponent("Tune \(n).abc")
            try writeTune("Tune \(n)", to: url)
            return url
        }
        if tunes == 1 { state.open(url: urls[0]) } else { state.newSet(); state.addToSet(urls: urls) }
        state.engine.play()
        return state
    }

    @Test func aCallPausesAndResumesOnlyWhenAllowed() throws {
        let state = try playing()
        let rules = AudioInterruptions(engine: state.engine)
        rules.handle(.interruptionBegan)
        #expect(state.engine.state == .paused)
        rules.handle(.interruptionEnded(shouldResume: true))
        #expect(state.engine.state == .playing)
        rules.handle(.interruptionBegan)
        rules.handle(.interruptionEnded(shouldResume: false))
        #expect(state.engine.state == .paused)
        // An "ended" with no call before it starts nothing.
        rules.handle(.interruptionEnded(shouldResume: true))
        #expect(state.engine.state == .paused)
        state.engine.stop()
    }

    @Test func aPausedTuneStaysPausedAfterACall() throws {
        let state = try playing()
        state.engine.pause()
        let rules = AudioInterruptions(engine: state.engine)
        rules.handle(.interruptionBegan)
        rules.handle(.interruptionEnded(shouldResume: true))
        #expect(state.engine.state == .paused)
    }

    @Test func disconnectPausesAndNeverResumes() throws {
        let state = try playing()
        let rules = AudioInterruptions(engine: state.engine)
        rules.handle(.interruptionBegan)
        rules.handle(.outputDisconnected)
        rules.handle(.interruptionEnded(shouldResume: true))
        #expect(state.engine.state == .paused)
    }

    @Test func aCallDuringTheCountInStartsItAgain() throws {
        let state = try playing()
        state.engine.stop()
        state.engine.isLeadInEnabled = true
        state.engine.play()
        #expect(state.engine.playbackAnchorOffset < 0)
        let rules = AudioInterruptions(engine: state.engine)
        rules.handle(.interruptionBegan)
        rules.handle(.interruptionEnded(shouldResume: true))
        #expect(state.engine.playbackAnchorOffset < 0)
        state.engine.stop()
    }

    @Test func aChangeOfOutputCarriesOnFromTheSamePlace() throws {
        let state = try playing()
        state.engine.seek(to: 4)
        AudioInterruptions(engine: state.engine).handle(.outputChanged)
        #expect(state.engine.state == .playing)
        #expect(abs(state.engine.currentTime - 4) < 0.5)
        state.engine.stop()
    }

    @Test func nextAndPreviousTune() throws {
        let state = try playing(tunes: 3)
        let engine = state.engine, starts = state.engine.segmentStarts
        engine.pause()
        engine.seekToNextTune()
        #expect(engine.currentTime == starts[1])
        engine.seekToNextTune()
        engine.seekToNextTune() // nothing after the last
        #expect(engine.currentTime == starts[2])
        engine.seek(to: starts[2] + 5)
        engine.seekToPreviousTune() // this one's start first
        #expect(engine.currentTime == starts[2])
        engine.seekToPreviousTune()
        #expect(engine.currentTime == starts[1])
        engine.seekToPreviousTune()
        engine.seekToPreviousTune()
        #expect(engine.currentTime == 0)
    }
}
