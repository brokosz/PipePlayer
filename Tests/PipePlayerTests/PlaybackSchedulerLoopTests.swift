import Testing
import Foundation
@testable import PipePlayer
@testable import PipePlayerCore

struct PlaybackSchedulerLoopTests {

    private func on(_ t: TimeInterval, _ note: UInt8 = 69) -> ScheduledMIDIEvent {
        ScheduledMIDIEvent(time: t, kind: .noteOn, note: note, velocity: 100)
    }
    private func off(_ t: TimeInterval, _ note: UInt8 = 69) -> ScheduledMIDIEvent {
        ScheduledMIDIEvent(time: t, kind: .noteOff, note: note, velocity: 0)
    }

    /// Two notes per second-long beat across 0..<6; the loop is 0..<4.
    private var events: [ScheduledMIDIEvent] {
        (0..<6).flatMap { [on(Double($0)), off(Double($0) + 1)] }.sorted { $0.time < $1.time }
    }

    @Test func loopSliceKeepsNoteOffAtTheEndButNotNoteOn() {
        let slice = PlaybackScheduler.loopSlice(events, 0..<4)
        #expect(slice.contains(off(4)))
        #expect(!slice.contains(on(4)))
        #expect(slice.allSatisfy { $0.time <= 4 })
        #expect(slice.first == on(0))
    }

    @Test func firstPassStartsMidLoop() {
        let slice = PlaybackScheduler.loopSlice(events, 0..<4)
        let pass = PlaybackScheduler.loopPass(0, slice: slice, from: 1, loop: 0..<4)
        #expect(pass.first?.elapsed == 0)
        #expect(pass.first { $0.event.kind == .noteOn }?.event == on(1))
        #expect(pass.allSatisfy { $0.elapsed == $0.event.time - 1 })
    }

    @Test func laterPassesFollowWithoutAGap() {
        let slice = PlaybackScheduler.loopSlice(events, 0..<4)
        let second = PlaybackScheduler.loopPass(1, slice: slice, from: 1, loop: 0..<4)
        let third = PlaybackScheduler.loopPass(2, slice: slice, from: 1, loop: 0..<4)
        #expect(second.first?.elapsed == 3)
        #expect(second.first { $0.event.kind == .noteOn }?.event == on(0))
        #expect(third.first?.elapsed == 7)
        #expect(second.count == slice.count)
    }

    @Test func loopedTimeWraps() {
        #expect(PlaybackScheduler.loopedTime(elapsed: 0.5, from: 1, loop: 0..<4) == 1.5)
        #expect(PlaybackScheduler.loopedTime(elapsed: 3.5, from: 1, loop: 0..<4) == 0.5)
        #expect(PlaybackScheduler.loopedTime(elapsed: 7.5, from: 1, loop: 0..<4) == 0.5)
    }

    /// Event times and part boundaries are summed separately, so they can
    /// disagree in the last bits (seen in Raigmore: a note-off 2e-14 past
    /// the part's end). That mustn't drop the part's last note-off or pull
    /// in the next part's first note-on.
    @Test func loopSliceToleratesRoundingAtTheEdges() {
        let events = [on(-1e-12, 60), on(1, 61), off(4 + 1e-12, 61), on(4 - 1e-12, 62)]
        let slice = PlaybackScheduler.loopSlice(events, 0..<4)
        #expect(slice.contains(on(-1e-12, 60)))
        #expect(slice.contains(off(4 + 1e-12, 61)))
        #expect(!slice.contains(on(4 - 1e-12, 62)))
    }

    /// Seam cleanup happens when the pass ends, not when its last event
    /// plays, so a note held into the seam isn't cut short.
    @Test func passEndIsTheSeam() {
        #expect(PlaybackScheduler.loopPassEnd(0, from: 1, loop: 0..<4) == 3)
        #expect(PlaybackScheduler.loopPassEnd(1, from: 1, loop: 0..<4) == 7)
    }

    // MARK: - Clicks

    private func click(_ t: TimeInterval) -> ScheduledMIDIEvent {
        ScheduledMIDIEvent(click: TimedClick(time: t, click: Click(beat: 1, meter: .assumed, place: .beat)))
    }

    /// The downbeat on the seam belongs to the next time round: one click
    /// there, not none or two, whichever way the last bits fall.
    @Test func oneClickAtTheSeam() {
        for error in [-1e-12, 0, 1e-12] {
            let clicks = (0...4).map { click(Double($0) + error) }
            let slice = PlaybackScheduler.loopSlice(clicks, 0..<4)
            #expect(slice == Array(clicks.prefix(4)))
        }
    }

    @Test func leadInPlaysBeforeTheFirstPassOnly() {
        let slice = PlaybackScheduler.loopSlice((0..<4).map { click(Double($0)) }, 0..<4)
        let leadIn = [click(-2), click(-1)]
        let first = PlaybackScheduler.loopPass(0, slice: slice, leadIn: leadIn, from: -2, loop: 0..<4)
        let second = PlaybackScheduler.loopPass(1, slice: slice, leadIn: leadIn, from: -2, loop: 0..<4)
        #expect(first.map(\.elapsed) == [0, 1, 2, 3, 4, 5])
        #expect(second.map(\.elapsed) == [6, 7, 8, 9])
        #expect(PlaybackScheduler.loopPassEnd(0, from: -2, loop: 0..<4) == 6)
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func add(_ entry: String) { lock.withLock { entries.append(entry) } }
        var all: [String] { lock.withLock { entries } }
    }

    @Test func clicksGoToTheirOwnCallback() async throws {
        let scheduler = PlaybackScheduler()
        let log = Log()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            scheduler.start(
                events: [on(0), click(0.01), off(0.02)],
                leadIn: [click(-0.01)],
                from: -0.01,
                onNoteOn: { _, _, _ in log.add("on") },
                onNoteOff: { _, _ in log.add("off") },
                onClick: { _ in log.add("click") },
                onFinished: { done.resume() }
            )
        }
        #expect(log.all == ["click", "on", "click", "off"])
    }

    // MARK: - Starting partway, and falling behind

    private final class TimeLog: @unchecked Sendable {
        private let lock = NSLock()
        private var times: [Date] = []
        func add() { lock.withLock { times.append(Date()) } }
        var all: [Date] { lock.withLock { times } }
    }

    /// A part's start and its first note are summed separately, and can
    /// differ in the last bits (one part in three, in real files).
    @Test func startingAtAPartKeepsItsFirstNoteAndClick() async throws {
        let scheduler = PlaybackScheduler(), notes = TimeLog(), clicks = TimeLog()
        scheduler.start(events: [on(0), on(1 - 1e-12), click(1 - 1e-12), off(1.05)], from: 1,
                        onNoteOn: { _, _, _ in notes.add() }, onNoteOff: { _, _ in },
                        onClick: { _ in clicks.add() }, onFinished: {})
        try await Task.sleep(for: .milliseconds(150))
        scheduler.stop()
        #expect(notes.all.count == 1)
        #expect(clicks.all.count == 1)
    }

    /// A Mac that sleeps mid-loop must not wake to every pass it missed.
    @Test func aStallIsSkippedNotCaughtUpOn() async throws {
        let scheduler = PlaybackScheduler(), notes = TimeLog()
        let events = (0..<4).flatMap { [on(Double($0) * 0.05), off(Double($0) * 0.05 + 0.04)] }
        scheduler.start(events: events, from: 0, loop: 0..<0.2, onNoteOn: { _, _, _ in
            let isFirst = notes.all.isEmpty
            notes.add()
            if isFirst { Thread.sleep(forTimeInterval: 2) }
        }, onNoteOff: { _, _ in }, onFinished: {})
        try await Task.sleep(for: .milliseconds(2600))
        scheduler.stop()
        let first = try #require(notes.all.first)
        let after = notes.all.dropFirst().filter { $0.timeIntervalSince(first) < 2.1 }
        // Two or three are due in that tenth of a second; what's just missed
        // may add a few. The 40 from the stall may not.
        #expect(after.count < 16)
        #expect(notes.all.count > 6) // and it carries on
    }

    /// Whoever calls `stop` may be about to let go of everything the
    /// callbacks use. An engine whose last owner was a click still sounding
    /// was torn down on the scheduler's thread, which could crash CoreAudio.
    /// Not async: on a busy machine an `await` can come back so late that
    /// the next click has started too.
    @Test func stopWaitsForWhatIsSounding() {
        let scheduler = PlaybackScheduler(), started = TimeLog(), finished = TimeLog()
        let isSounding = DispatchSemaphore(value: 0)
        scheduler.start(events: [click(0), click(0.02), click(0.04)], from: 0, onNoteOn: { _, _, _ in }, onNoteOff: { _, _ in }, onClick: { _ in
            started.add()
            isSounding.signal()
            Thread.sleep(forTimeInterval: 0.2)
            finished.add()
        }, onFinished: {})
        #expect(isSounding.wait(timeout: .now() + 10) == .success)
        scheduler.stop()
        let startedByStop = started.all.count
        #expect(finished.all.count == startedByStop)
        Thread.sleep(forTimeInterval: 0.3)
        #expect(started.all.count == startedByStop) // and nothing after it
    }
}
