import Foundation
import PipePlayerCore

/// Decides where a file the user asked to open should go. Every open path
/// — File → Open, Open Recent, drag and drop, Finder — goes through here so
/// they all behave the same:
///
/// 1. Already open in some tab → bring that tab forward. No duplicates.
/// 2. The tab it came from is empty → load it there.
/// 3. Otherwise → a new tab. A loaded tune is never replaced out from under
///    the user; Close Tune is how to empty a tab on purpose, and opening one
///    from the library is how to change it (`MacLibrary.open`).
///
/// "New tab" is `openWindow`, which becomes a tab or a window according to
/// the system's Prefer Tabs setting.
@MainActor
enum TuneOpener {
    static func open(_ url: URL, from target: AppState?, newTab: () -> Void) {
        if let existing = OpenTabs.shared.tab(showing: url) {
            existing.bringToFront()
            existing.recents.add(url)
            return
        }
        if let target, target.isEmptyTab {
            target.open(url: url)
            return
        }
        PendingTuneOpens.shared.enqueue(url)
        newTab()
    }
}

/// Files waiting for the tab opened for them to claim one. SwiftUI's
/// `openWindow(id:)` can't hand a value to the new window directly (that
/// would need a value-typed `WindowGroup`), so the opener parks the URL
/// here and the new tab's `ContentView` takes it on appear.
@MainActor
final class PendingTuneOpens {
    static let shared = PendingTuneOpens()
    private var urls: [URL] = []

    func enqueue(_ url: URL) { urls.append(url) }

    func takeNext() -> URL? {
        urls.isEmpty ? nil : urls.removeFirst()
    }

    /// File → New Set from a tab that already holds something opens a new
    /// tab, which picks this up on appear.
    private var newSetRequests = 0

    func enqueueNewSet() { newSetRequests += 1 }

    func takeNewSet() -> Bool {
        guard newSetRequests > 0 else { return false }
        newSetRequests -= 1
        return true
    }
}
