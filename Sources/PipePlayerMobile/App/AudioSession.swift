#if os(iOS)
import AVFoundation

/// Turns the system's audio notifications into `AudioEvent`s, and takes the
/// sound over from other apps when a tune starts, not before.
@MainActor
final class AudioSession {
    /// The system's audio was reset: every audio object must be made again.
    var onReset: () -> Void = {}
    private var onEvent: (AudioEvent) -> Void = { _ in }
    private var observers: [NSObjectProtocol] = []

    nonisolated static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
    }

    func start(_ onEvent: @escaping (AudioEvent) -> Void) {
        self.onEvent = onEvent
        guard observers.isEmpty else { return }
        observe(AVAudioSession.interruptionNotification) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
            if type == .began { return .interruptionBegan }
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            return .interruptionEnded(shouldResume: options.contains(.shouldResume))
        }
        observe(AVAudioSession.routeChangeNotification) { note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return nil }
            return .outputDisconnected
        }
        observe(.AVAudioEngineConfigurationChange) { _ in .outputChanged }
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.onReset() } })
    }

    private func observe(_ name: Notification.Name, _ event: @escaping @Sendable (Notification) -> AudioEvent?) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            guard let event = event(note) else { return }
            MainActor.assumeIsolated { self?.onEvent(event) }
        })
    }
}
#endif
