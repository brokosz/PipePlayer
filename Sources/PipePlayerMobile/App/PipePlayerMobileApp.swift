#if os(iOS)
import SwiftUI

/// The iPhone and iPad app. `iOS/App/main.swift` starts it.
public struct PipePlayerMobileApp: App {
    @StateObject private var model = MobileModel()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .onOpenURL { model.importAndOpen([$0]) }
        }
    }
}
#endif
