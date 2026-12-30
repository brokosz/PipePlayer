#if os(iOS)
import PipePlayerCore
import SwiftUI

/// The iPhone and iPad app. `iOS/App/main.swift` starts it.
public struct PipePlayerMobileApp: App {
    @StateObject private var model = MobileModel()

    public init() { SoundSettings.shared.validateAtLaunch() }

    public var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .onOpenURL { model.importAndOpen([$0]) }
        }
    }
}
#endif
