import AppKit
import PipePlayerCore

/// The keys that work the transport.
enum TransportKey: Equatable {
    case playPause, previousPart, nextPart

    init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isTyping: Bool) {
        guard !isTyping, modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return nil }
        switch keyCode {
        case 49: self = .playPause // space
        case 123: self = .previousPart // left arrow
        case 124: self = .nextPart // right arrow
        default: return nil
        }
    }
}

/// Sends those keys to the tab they were pressed in, whichever of its
/// controls has the focus: with keyboard navigation on, a new window gives
/// it to one nobody chose. Once Tab has picked a control, though, the keys
/// work that control, until a click. Only a tab's own window, so not the metronome's popover, a sheet,
/// Settings or a plugin's window.
@MainActor
enum TransportKeys {
    private static var monitor: Any?
    private static var clickMonitor: Any?
    /// macOS's Keyboard Navigation setting: Tab reaches every control, not
    /// only text fields and lists.
    static var isKeyboardNavigationOn: () -> Bool = { NSApp.isFullKeyboardAccessEnabled }
    /// Windows where Tab was pressed since the last click.
    private static var tabbedWindows: Set<Int> = []

    static func clicked(windowNumber: Int) { tabbedWindows.remove(windowNumber) }

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode, modifiers = event.modifierFlags
            let isRepeat = event.isARepeat, window = event.windowNumber
            let isHandled = MainActor.assumeIsolated {
                handle(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, windowNumber: window)
            }
            return isHandled ? nil : event
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            let window = event.windowNumber
            MainActor.assumeIsolated { clicked(windowNumber: window) }
            return event
        }
    }

    static func handle(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool, windowNumber: Int) -> Bool {
        if keyCode == 48, modifiers.isDisjoint(with: [.command, .option, .control]) { // tab
            tabbedWindows.insert(windowNumber)
            return false
        }
        guard let tab = OpenTabs.shared.all.first(where: { $0.window?.windowNumber == windowNumber }),
              let window = tab.window, window.attachedSheet == nil,
              let key = TransportKey(keyCode: keyCode, modifiers: modifiers, isTyping: window.firstResponder is NSText),
              tab.engine.duration > 0, !tab.engine.isExporting else { return false }
        if tabbedWindows.contains(windowNumber), isKeyboardNavigationOn(),
           window.firstResponder !== window { return false }
        // Held down, a key does its thing once.
        guard !isRepeat else { return true }
        switch key {
        case .playPause: tab.engine.togglePlayPause()
        case .previousPart: tab.engine.seekToPreviousPart()
        case .nextPart: tab.engine.seekToNextPart()
        }
        return true
    }
}
