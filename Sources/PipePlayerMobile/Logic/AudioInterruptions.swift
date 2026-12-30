import PipePlayerCore

/// What the phone can do to the sound.
package enum AudioEvent: Equatable {
    /// A call, an alarm, Siri or another app.
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    /// Headphones or a speaker went away.
    case outputDisconnected
    /// The sound now goes somewhere else, which stops the audio engine.
    case outputChanged
}

/// Pauses for a call and carries on after it, and never starts playing out
/// loud because headphones came unplugged.
@MainActor
package final class AudioInterruptions {
    private let engine: PlaybackEngine
    private var resumesAfterwards = false

    package init(engine: PlaybackEngine) { self.engine = engine }

    package func handle(_ event: AudioEvent) {
        switch event {
        case .interruptionBegan:
            guard engine.state == .playing else { return }
            engine.pause()
            resumesAfterwards = true
        case .interruptionEnded(let shouldResume):
            if resumesAfterwards, shouldResume, engine.state != .playing { engine.play() }
            resumesAfterwards = false
        case .outputDisconnected:
            resumesAfterwards = false
            if engine.state == .playing { engine.pause() }
        case .outputChanged:
            engine.restartAudio()
        }
    }
}
