import Foundation

/// Every live tab's `AppState`, so an open can find a tab already showing
/// the file. Held weakly — a closed tab drops out on its own.
@MainActor
package final class OpenTabs {
    package static let shared = OpenTabs()

    private struct WeakRef { weak var state: AppState? }
    private var refs: [WeakRef] = []

    package func register(_ state: AppState) {
        refs.removeAll { $0.state == nil }
        refs.append(WeakRef(state: state))
    }

    /// Called when a tab's window closes. SwiftUI can keep a closed tab's
    /// state alive for a while; left registered, a file opened from Finder
    /// could be "focused" in, or loaded into, a window that's gone.
    package func unregister(_ state: AppState) {
        refs.removeAll { $0.state == nil || $0.state === state }
    }

    package var all: [AppState] {
        refs.removeAll { $0.state == nil }
        return refs.compactMap(\.state)
    }

    package var hasTabs: Bool {
        refs.removeAll { $0.state == nil }
        return !refs.isEmpty
    }

    /// A tab with nothing in it, if there is one.
    package var firstEmptyTab: AppState? {
        refs.removeAll { $0.state == nil }
        return refs.lazy.compactMap(\.state).first { $0.isEmptyTab }
    }

    package func tab(showing url: URL) -> AppState? {
        refs.removeAll { $0.state == nil }
        return refs.lazy.compactMap(\.state).first { state in
            state.currentURL.map { $0.isSameFile(as: url) } ?? false
        }
    }
}
