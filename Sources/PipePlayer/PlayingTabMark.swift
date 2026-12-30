import AppKit

/// The speaker on the tab that's playing. A tab's title is plain text, so
/// the symbol goes in the tab's accessory view instead.
@MainActor
enum PlayingTabMark {
    static func show(_ isPlaying: Bool, in window: NSWindow?) {
        guard let tab = window?.tab else { return }
        guard isPlaying else {
            tab.accessoryView = nil
            return
        }
        guard tab.accessoryView == nil else { return }
        let image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Playing")?
            .withSymbolConfiguration(.init(textStyle: .caption1))
        let mark = NSImageView(image: image ?? NSImage())
        mark.contentTintColor = .controlAccentColor
        mark.setAccessibilityLabel("Playing")
        tab.accessoryView = mark
    }
}
