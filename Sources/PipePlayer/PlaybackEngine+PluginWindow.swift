import AppKit
import AVFoundation
import CoreAudioKit
import PipePlayerCore

/// See `UncheckedSendableBox` in `PlaybackEngine`.
private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

extension PlaybackEngine {
    /// Requests the hosted AU's own view controller (e.g. Kontakt's or
    /// MainStage's patch browser) so the user can pick sounds within it —
    /// there's no universal cross-plugin "program change" API, so browsing
    /// patches inside a hosted third-party instrument means showing its own UI.
    func requestHostedInstrumentViewController(completion: @escaping (NSViewController?) -> Void) {
        guard let hosted = hostedAudioUnit else { completion(nil); return }
        let boxedCompletion = UncheckedSendableBox(completion)
        hosted.requestViewController { viewController in
            let boxedViewController = UncheckedSendableBox(viewController)
            DispatchQueue.main.async { boxedCompletion.value(boxedViewController.value) }
        }
    }
}
