import Testing
import AppKit
import SwiftUI
@testable import PipePlayer
@testable import PipePlayerCore

/// Space plays and pauses; the left and right arrows move between parts.
@MainActor
@Suite(.serialized)
struct TransportKeysTests {
    /// Four 4-second parts: 0–4, 4–8, 8–12, 12–16.
    private func fourPartEngine() -> PlaybackEngine {
        let parts = [Pitch.b, .c, .d, .e].map { pitch in
            TunePart(measures: [Measure(notes: Array(repeating: NoteEvent(pitch: pitch, duration: 2, embellishment: nil), count: 2))])
        }
        let engine = PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()))
        engine.load(voices: [Voice(id: "m", name: "M", tune: Tune(
            title: "T", composer: nil, tempo: 60, timeSignature: "4/4", parts: parts))])
        return engine
    }

    // MARK: - Which keys

    @Test func plainKeys() {
        #expect(TransportKey(keyCode: 49, modifiers: [], isTyping: false) == .playPause)
        // Arrow keys always carry these two.
        #expect(TransportKey(keyCode: 123, modifiers: [.function, .numericPad], isTyping: false) == .previousPart)
        #expect(TransportKey(keyCode: 124, modifiers: [.function, .numericPad], isTyping: false) == .nextPart)
        #expect(TransportKey(keyCode: 49, modifiers: .capsLock, isTyping: false) == .playPause)
        #expect(TransportKey(keyCode: 0, modifiers: [], isTyping: false) == nil)
    }

    @Test(arguments: [UInt16(49), 123, 124])
    func leftAloneWhileTypingOrWithAModifier(keyCode: UInt16) {
        #expect(TransportKey(keyCode: keyCode, modifiers: [], isTyping: true) == nil)
        for modifier in [NSEvent.ModifierFlags.command, .option, .control, .shift] {
            #expect(TransportKey(keyCode: keyCode, modifiers: modifier, isTyping: false) == nil)
        }
    }

    // MARK: - Moving between parts

    @Test func nextPartStopsAtTheLast() {
        let engine = fourPartEngine()
        engine.seek(to: 1)
        var starts: [TimeInterval] = []
        for _ in 0..<4 {
            engine.seekToNextPart()
            starts.append(engine.currentTime)
        }
        #expect(starts == [4, 8, 12, 12])
    }

    @Test func previousPartGoesToThisPartsStartFirst() {
        let engine = fourPartEngine()
        engine.seek(to: 11)
        engine.seekToPreviousPart()
        #expect(engine.currentTime == 8)
        engine.seekToPreviousPart()
        #expect(engine.currentTime == 4)
        // Pressed again while playing on, it still goes back a part.
        engine.seek(to: 5.5)
        engine.seekToPreviousPart()
        #expect(engine.currentTime == 0)
        engine.seekToPreviousPart()
        #expect(engine.currentTime == 0)
    }

    @Test func aLoopedPartMovesWithTheArrows() {
        let engine = fourPartEngine()
        engine.extendPartLoop(to: 0)
        engine.seekToNextPart()
        #expect(engine.loopedParts == 1...1)
    }

    @Test func partsRunOnThroughASet() {
        let engine = fourPartEngine()
        func segment(_ id: String) -> PlaybackSegment {
            PlaybackSegment(voices: [Voice(id: id, name: id, tune: Tune(
                title: id, composer: nil, tempo: 60, timeSignature: "4/4",
                parts: [TunePart(measures: [Measure(notes: [NoteEvent(pitch: .b, duration: 4, embellishment: nil)])])]))],
                tempo: 60, displayTempoScaleFactor: 1)
        }
        engine.load(segments: [segment("a"), segment("b")])
        engine.seekToNextPart()
        #expect(engine.currentTime == 4)
        engine.seekToPreviousPart()
        #expect(engine.currentTime == 0)
    }

    @Test func nothingLoadedDoesNothing() {
        let engine = PlaybackEngine(settings: SoundSettings(defaults: SoundSettingsTests.scratch()))
        engine.seekToNextPart()
        engine.seekToPreviousPart()
        engine.togglePlayPause()
        #expect(engine.currentTime == 0)
        #expect(engine.state == .stopped)
    }

    @Test func playPauseToggles() {
        let engine = fourPartEngine()
        engine.togglePlayPause()
        #expect(engine.state == .playing)
        engine.togglePlayPause()
        #expect(engine.state == .paused)
    }

    // MARK: - In a window

    private func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { textField(in: $0) }.first
    }

    /// The real controls: keys work until the tempo box has the cursor, and
    /// again after Return.
    @Test func theTempoBoxKeepsItsKeysUntilReturn() async throws {
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.engine.load(voices: fourPartEngine().voices)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TransportControlsView(exportName: "T", engine: state.engine))
        window.orderFront(nil)
        state.window = window
        OpenTabs.shared.register(state)
        defer { OpenTabs.shared.unregister(state); window.close() }
        try await eventually { window.contentView.flatMap { textField(in: $0) } != nil }
        func press(_ keyCode: UInt16, isRepeat: Bool = false) -> Bool {
            TransportKeys.handle(keyCode: keyCode, modifiers: [], isRepeat: isRepeat, windowNumber: window.windowNumber)
        }

        window.makeFirstResponder(nil)
        #expect(press(124))
        #expect(state.engine.currentTime == 4)
        #expect(press(124, isRepeat: true))
        #expect(state.engine.currentTime == 4)

        let content = try #require(window.contentView)
        let field = try #require(textField(in: content))
        #expect(window.makeFirstResponder(field))
        #expect(!press(124))
        #expect(!press(49))
        #expect(state.engine.currentTime == 4)

        (window.firstResponder as? NSTextView)?.insertNewline(nil)
        try await eventually { !(window.firstResponder is NSTextView) }
        #expect(press(124))
        #expect(state.engine.currentTime == 8)

        #expect(!TransportKeys.handle(keyCode: 124, modifiers: [], isRepeat: false, windowNumber: -5))
    }

    /// Tab to a control and Space and the arrows work it. Having the focus
    /// isn't enough: with keyboard navigation on, a new window gives it to
    /// its first control.
    @Test func afterTabTheKeysWorkTheHighlightedControl() async throws {
        let wasOn = TransportKeys.isKeyboardNavigationOn
        defer { TransportKeys.isKeyboardNavigationOn = wasOn }
        TransportKeys.isKeyboardNavigationOn = { true }
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.engine.load(voices: fourPartEngine().voices)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let button = NSButton(title: "Stop", target: nil, action: nil)
        window.contentView?.addSubview(button)
        window.orderFront(nil)
        state.window = window
        OpenTabs.shared.register(state)
        defer { OpenTabs.shared.unregister(state); window.close() }
        func press(_ keyCode: UInt16) -> Bool {
            TransportKeys.handle(keyCode: keyCode, modifiers: [], isRepeat: false, windowNumber: window.windowNumber)
        }

        #expect(window.makeFirstResponder(button))
        #expect(press(124))
        #expect(!press(48), "Tab itself always goes through")
        #expect(!press(124))
        #expect(!press(49))
        // Nothing highlighted: back to the transport.
        window.makeFirstResponder(nil)
        #expect(press(124))
        // So does a click.
        window.makeFirstResponder(button)
        #expect(!press(124))
        TransportKeys.clicked(windowNumber: window.windowNumber)
        #expect(press(124))
        // Without keyboard navigation Tab highlights no buttons.
        TransportKeys.isKeyboardNavigationOn = { false }
        #expect(!press(48))
        #expect(press(123))
    }
}
