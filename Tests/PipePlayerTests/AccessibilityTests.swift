import Testing
import AppKit
import SwiftUI
@testable import PipePlayer
@testable import PipePlayerCore

/// The words, without a window.
struct SpokenTextTests {
    @Test func parts() {
        #expect(SpokenText.part(2, of: 4, isRepeated: true) == "Part 2 of 4, repeated")
        #expect(SpokenText.part(1, of: 2, isRepeated: false, tune: "Alpha") == "Part 1 of 2, Alpha")
        #expect(SpokenText.partState(isCurrent: true, isLooping: true) == "current, looping")
        #expect(SpokenText.partState(isCurrent: false, isLooping: false) == "")
    }

    @Test func times() {
        #expect(SpokenText.time(51, of: 214) == "51 seconds of 3 minutes, 34 seconds")
        #expect(SpokenText.time(0, of: 60) == "0 seconds of 1 minute")
    }

    @Test func loops() {
        #expect(SpokenText.loop(.off, isSet: true, partCount: 0) == "off")
        #expect(SpokenText.loop(.tune, isSet: false, partCount: 0) == "tune")
        #expect(SpokenText.loop(.tune, isSet: true, partCount: 0) == "set")
        #expect(SpokenText.loop(.tuneInSet, isSet: true, partCount: 0) == "this tune")
        #expect(SpokenText.loop(.part, isSet: false, partCount: 1) == "current part")
        #expect(SpokenText.loop(.part, isSet: false, partCount: 3) == "3 parts")
    }

    @Test func setRows() {
        #expect(SpokenText.setRow(1, title: "Alpha", harmonies: ["Seconds"], problem: nil, tempo: 90, state: "playing")
                == "1, Alpha, with Seconds, 90 beats per minute, playing")
        #expect(SpokenText.setRow(2, title: "Beta", harmonies: [], problem: "File not found", tempo: nil)
                == "2, Beta, File not found")
    }
}

/// The main window, read the way VoiceOver reads it.
@MainActor
@Suite(.serialized)
struct AccessibilityTests {
    private static let twoParts = """
    X:1
    T:Alpha
    M:4/4
    L:1/4
    Q:1/4=60
    K:HP
    |:ABcd|efga:|
    |:aaaa|eeee:|
    """

    private func file(_ title: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".abc")
        try Self.twoParts.replacingOccurrences(of: "Alpha", with: title).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func withWindow(set isSet: Bool, _ body: (AppState, NSWindow) async throws -> Void) async throws {
        AccessibilityTree.turnOn()
        let state = AppState(recents: AppStateTests.scratchRecents())
        let alpha = try file("Alpha"), beta = try file("Beta")
        if isSet {
            state.newSet()
            state.addToSet(urls: [alpha, beta])
        } else {
            state.open(url: alpha)
            state.addHarmony(urls: [beta])
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(state: state))
        window.orderFront(nil)
        defer { window.close() }
        try await eventually { AccessibilityTree(window).first(labelled: "Instrument") != nil }
        try await settle()
        try await body(state, window)
    }

    /// Not nested in the test: Xcode 16 doesn't put a function inside a
    /// closure on the main actor.
    private func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for child in view.subviews {
            if let found = table(in: child) { return found }
        }
        return nil
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(500)) }

    /// Add a control and forget to name it, and this fails.
    @Test(arguments: [false, true])
    func everyControlHasAName(isSet: Bool) async throws {
        try await withWindow(set: isSet) { _, window in
            let roles: [NSAccessibility.Role] = [.button, .checkBox, .radioButton, .menuButton, .popUpButton, .slider, .textField, .incrementor]
            let controls = AccessibilityTree(window).elements.filter { element in
                roles.contains { $0.rawValue == element.role } && element.parentRole != NSAccessibility.Role.incrementor.rawValue
            }
            #expect(controls.count > 15)
            #expect(controls.filter { $0.label.isEmpty }.map(\.summary) == [])
            // The names macOS gives a bare symbol, when we give none.
            let symbolNames: Set = ["Repeat", "Repeat 1", "Audio Waveform", "Share", "Close", "Add", "Remove", "Volume Lower", "Volume Higher"]
            #expect(controls.map(\.label).filter(symbolNames.contains) == [])
        }
    }

    @Test func theLibraryPaneIsInTheWindowAndItsControlsAreNamed() async throws {
        AccessibilityTree.turnOn()
        let root = try scratchFolder()
        try writeTune("Air", to: root.appendingPathComponent("Air.abc"))
        try writeTune("Reel", to: root.appendingPathComponent("Reels/Reel.abc"))
        let library = MacLibrary(usesTrash: false, defaults: UserDefaults(suiteName: UUID().uuidString)!, recents: scratchRecents())
        await library.look { root }
        library.enter(root.appendingPathComponent("Reels"))
        let state = AppState(recents: scratchRecents())
        state.open(url: root.appendingPathComponent("Air.abc"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(state: state, library: library))
        window.orderFront(nil)
        defer { window.close() }
        try await eventually { AccessibilityTree(window).first(labelled: "Instrument") != nil }
        try await settle()
        #expect(AccessibilityTree(window).first(labelled: "Search the library") == nil)
        library.isShown = true
        try await eventually { AccessibilityTree(window).first(labelled: "Back to Library") != nil }
        let tree = AccessibilityTree(window)
        for name in ["Search the library", "Add to the library", "Back to Library", "Play"] {
            #expect(tree.first(labelled: name) != nil, "no \(name)")
        }
        let content = try #require(window.contentView)
        let list = try #require(table(in: content))
        // Under its heading.
        let row = try #require(list.rowView(atRow: 1, makeIfNecessary: true))
        #expect(AccessibilityTree(under: row).elements.contains { $0.label + $0.value == "Reel, tune" })
        #expect(tree.first(labelled: "Back to Library")?.press() == true)
        #expect(library.folderPath == nil)
        // As narrow as it can be, the player still has what it needs.
        #expect(content.fittingSize.width >= 480 + library.width)

        guard let screen = window.screen?.visibleFrame, screen.width > 1200 else { return }
        window.setFrame(NSRect(x: screen.maxX - 850, y: screen.minY, width: 800, height: 600), display: false)
        library.show(false)
        try await settle()
        #expect(window.frame.width == 800 - library.width && window.frame.maxX == screen.maxX - 50)
        library.show(true)
        #expect(window.frame.width == 800 && window.frame.maxX == screen.maxX - 50)
    }

    @Test func theTransportSaysWhatItIsAndHowItIsSet() async throws {
        try await withWindow(set: false) { state, window in
            let tree = AccessibilityTree(window)
            for name in ["Stop", "Play", "Loop", "Drone", "Lead-in", "Metronome", "Metronome Options", "Volume", "Export", "MIDI Out", "Time", "Tempo", "Instrument"] {
                #expect(tree.first(labelled: name) != nil, "no \(name)")
            }
            #expect(tree.first(labelled: "Loop")?.value == "off")
            #expect(tree.first(.slider, labelled: "Volume")?.value.hasSuffix("%") == true)
            #expect(tree.first(labelled: "Time")?.value == "0 seconds of 32 seconds")

            #expect(tree.first(labelled: "Loop")?.press() == true)
            #expect(state.engine.loopMode == .tune)
            // Not the result: macOS 15 moves the slider and still says no.
            let time = try #require(tree.first(.slider, labelled: "Time"))
            _ = time.increment()
            #expect(state.engine.currentTime == 5)
            _ = time.increment()
            #expect(state.engine.currentTime == 10)
            _ = time.decrement()
            #expect(state.engine.currentTime == 5)
        }
    }

    @Test func partsAreButtonsThatJumpAndLoop() async throws {
        try await withWindow(set: false) { state, window in
            var tree = AccessibilityTree(window)
            #expect(tree.first(.button, labelled: "Part 1 of 2, repeated")?.value == "current")
            let second = try #require(tree.first(.button, labelled: "Part 2 of 2, repeated"))
            #expect(second.press())
            #expect(state.engine.currentTime == state.engine.partTimeline[1].start)

            state.engine.seek(to: 0)
            #expect(second.perform("Loop up to here"))
            #expect(state.engine.loopedParts == 0...1)
            try await eventually { AccessibilityTree(window).first(labelled: "Loop")?.value == "2 parts" }
            tree = AccessibilityTree(window)
            #expect(tree.first(.button, labelled: "Part 1 of 2, repeated")?.value == "current, looping")
            #expect(tree.first(labelled: "Loop")?.value == "2 parts")
        }
    }

    @Test func titlesAreButtonsThatEdit() async throws {
        try await withWindow(set: false) { _, window in
            let tree = AccessibilityTree(window)
            #expect(tree.first(.button, labelled: "Title")?.value == "Alpha")
            let composer = try #require(tree.first(.button, labelled: "Composer"))
            #expect(composer.value == "none")
            #expect(composer.press())
            try await eventually { AccessibilityTree(window).first(.textField, labelled: "Composer") != nil }
            #expect(AccessibilityTree(window).first(.textField, labelled: "Composer") != nil)
        }
    }

    /// A long composer's name gets cut off; the time signature doesn't.
    @Test func theTimeSignatureComesBeforeTheComposer() async throws {
        try await withWindow(set: false) { _, window in
            let labels = AccessibilityTree(window).elements.map { $0.label.isEmpty ? $0.value : $0.label }
            let meter = try #require(labels.firstIndex { $0.hasPrefix("Time signature") })
            let composer = try #require(labels.firstIndex(of: "Composer"))
            #expect(meter < composer)
        }
    }

    @Test func aSetsTuneNamesJump() async throws {
        try await withWindow(set: true) { state, window in
            let tree = AccessibilityTree(window)
            #expect(tree.first(.button, labelled: "Set Name") != nil)
            let beta = try #require(tree.first(.button, labelled: "Jump to Beta"))
            #expect(beta.press())
            #expect(state.engine.currentTime == state.engine.segmentStarts[1])
        }
    }

    @Test func aSetsRowsReadAsOneSentenceAndCanMove() async throws {
        try await withWindow(set: true) { state, window in
            let content = try #require(window.contentView)
            let list = try #require(table(in: content))
            let row = try #require(list.rowView(atRow: 0, makeIfNecessary: true))
            let elements = AccessibilityTree(under: row).elements
            let spoken = try #require(elements.first { ($0.label + $0.value).hasPrefix("1, Alpha") })
            #expect(spoken.label + spoken.value == "1, Alpha, 60 beats per minute, current")
            #expect(spoken.perform("Move Down"))
            #expect(state.segmentTitles == ["Beta", "Alpha"])
        }
    }

    // MARK: - Reordering without dragging

    @Test func moveUpAndDown() throws {
        let state = AppState(recents: AppStateTests.scratchRecents())
        state.newSet()
        state.addToSet(urls: [try file("A"), try file("B"), try file("C")])
        let ids = try #require(state.setList).entries.map(\.id)
        func order() -> [Int] { state.setList!.entries.map { ids.firstIndex(of: $0.id)! } }

        #expect(!state.canMoveSetEntry(ids[0], by: -1))
        #expect(!state.canMoveSetEntry(ids[2], by: 1))
        state.moveSetEntry(ids[0], by: 1)
        #expect(order() == [1, 0, 2])
        state.moveSetEntry(ids[2], by: -1)
        #expect(order() == [1, 2, 0])
        state.moveSetEntry(ids[0], by: 1)
        #expect(order() == [1, 2, 0])
        state.setSetLocked(true)
        #expect(!state.canMoveSetEntry(ids[0], by: -1))
    }
}
