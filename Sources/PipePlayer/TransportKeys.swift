import AppKit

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
/// controls has the focus: a clicked slider or button would otherwise keep
/// them. Only a tab's own window, so not the metronome's popover, a sheet,
/// Settings or a plugin's window.
@MainActor
enum TransportKeys {
    private static var monitor: Any?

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
    }

    static func handle(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool, windowNumber: Int) -> Bool {
        guard let tab = OpenTabs.shared.all.first(where: { $0.window?.windowNumber == windowNumber }),
              let window = tab.window, window.attachedSheet == nil,
              let key = TransportKey(keyCode: keyCode, modifiers: modifiers, isTyping: window.firstResponder is NSText),
              tab.engine.duration > 0, !tab.engine.isExporting else { return false }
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
