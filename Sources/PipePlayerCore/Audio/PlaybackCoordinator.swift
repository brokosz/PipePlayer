import Foundation

/// Ensures only one tune is ever audibly playing at once across every open
/// window/tab. Each window owns its own independent `PlaybackEngine` (so
/// switching tabs never interrupts whatever tab is currently playing — the
/// engine itself keeps running in the background), but starting playback in
/// one tab should stop whichever *other* tab was playing, the same way a
/// single-output audio app behaves when more than one document is open.
///
/// Not actor-isolated, matching `PlaybackEngine`'s own approach: every call
/// site (SwiftUI transport buttons, media-key remote commands) is already on
/// the main thread by convention, just not provably so to the compiler.
package final class PlaybackCoordinator: @unchecked Sendable {
    package static let shared = PlaybackCoordinator()

    private weak var activeEngine: PlaybackEngine?

    /// The app only uses `shared`. Tests that wait while a tune plays make
    /// their own, or a tune started by a test running alongside stops theirs.
    package init() {}

    package func willStartPlaying(_ engine: PlaybackEngine) {
        if let activeEngine, activeEngine !== engine {
            activeEngine.stop()
        }
        activeEngine = engine
    }

    package func stoppedPlaying(_ engine: PlaybackEngine) {
        if activeEngine === engine {
            activeEngine = nil
        }
    }
}
