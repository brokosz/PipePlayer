import AppKit
import PipePlayerCore

/// Tells `NowPlayingController` which tab was brought to the front, so the
/// media keys go to it, and has a set look for changes from elsewhere.
@MainActor
final class FrontTabObserver {
    static let shared = FrontTabObserver()
    private var observer: NSObjectProtocol?

    /// Safe to call more than once.
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let window, let tab = OpenTabs.shared.all.first(where: { $0.window === window }) else { return }
                NowPlayingController.shared.broughtToFront(tab.engine)
                tab.checkForOutsideChanges()
            }
        }
    }
}
