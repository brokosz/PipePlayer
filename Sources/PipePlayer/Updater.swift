import Combine
import Sparkle
import SwiftUI

/// Sparkle's updater, started only in a packaged build: the bundle has to
/// name a feed and the public key updates are checked against.
@MainActor
final class Updater: ObservableObject {
    @Published private(set) var canCheckForUpdates = false
    private let controller: SPUStandardUpdaterController
    private var observation: AnyCancellable?
    private var started = false

    init() {
        let start = Self.shouldStart(info: Bundle.main.infoDictionary)
        controller = SPUStandardUpdaterController(startingUpdater: start, updaterDelegate: nil, userDriverDelegate: nil)
        started = start
        guard start else { return }
        observation = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
    }

    nonisolated static func shouldStart(info: [String: Any]?) -> Bool {
        guard let feed = info?["SUFeedURL"] as? String, !feed.isEmpty,
              let key = info?["SUPublicEDKey"] as? String, !key.isEmpty else { return false }
        return true
    }

    /// Sparkle's own setting; off and inert when the updater isn't running.
    var automaticallyChecksForUpdates: Bool {
        get { started && controller.updater.automaticallyChecksForUpdates }
        set {
            guard started else { return }
            objectWillChange.send()
            controller.updater.automaticallyChecksForUpdates = newValue
        }
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}

/// PipePlayer → Check for Updates…
struct CheckForUpdatesCommand: View {
    @ObservedObject var updater: Updater

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
