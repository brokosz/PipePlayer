import SwiftUI

/// What the menu and Settings need from whatever updates the app: Sparkle in
/// the GitHub build (`Updater`). The Mac App Store updates its own, so that
/// build has none.
@MainActor
open class UpdateControls: ObservableObject {
    @Published public var canCheckForUpdates = false

    public init() {}

    open var automaticallyChecksForUpdates: Bool {
        get { false }
        set {}
    }

    open func checkForUpdates() {}
}

/// Makes the update controls once the app is up, not before.
@MainActor
final class UpdatesHolder: ObservableObject {
    let controls: UpdateControls?

    init(make: (() -> UpdateControls)?) {
        controls = make?()
    }
}

/// PipePlayer → Check for Updates…
struct CheckForUpdatesCommand: View {
    @ObservedObject var updater: UpdateControls

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}

/// Settings → General's switch for it.
struct AutomaticUpdatesToggle: View {
    @ObservedObject var updater: UpdateControls

    var body: some View {
        Toggle("Check for updates automatically", isOn: Binding(
            get: { updater.automaticallyChecksForUpdates },
            set: { updater.automaticallyChecksForUpdates = $0 }
        ))
        .disabled(!updater.canCheckForUpdates && !updater.automaticallyChecksForUpdates)
    }
}
