import AppKit
import Testing
@testable import PipePlayer

@MainActor
struct PlayingTabMarkTests {
    @Test func aPlayingTabShowsASpeakerSymbol() throws {
        let window = NSWindow()
        window.title = "Scotland the Brave"

        PlayingTabMark.show(true, in: window)
        let mark = try #require(window.tab.accessoryView as? NSImageView)
        #expect(mark.image?.isTemplate == true)
        #expect(mark.accessibilityLabel() == "Playing")
        #expect(window.title == "Scotland the Brave")

        // Still playing: the same view, not a new one each time.
        PlayingTabMark.show(true, in: window)
        #expect(window.tab.accessoryView === mark)

        PlayingTabMark.show(false, in: window)
        #expect(window.tab.accessoryView == nil)
    }

    @Test func eachTabHasItsOwnMark() {
        let (one, two) = (NSWindow(), NSWindow())
        PlayingTabMark.show(true, in: one)
        #expect(two.tab.accessoryView == nil)
        PlayingTabMark.show(true, in: two)
        PlayingTabMark.show(false, in: one)
        #expect(one.tab.accessoryView == nil)
        #expect(two.tab.accessoryView != nil)
    }
}
