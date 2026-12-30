import Foundation
import MediaPlayer
import Combine

/// Publishes now-playing metadata and responds to hardware media keys
/// (F7/F8/F9, or a keyboard's dedicated ⏮/⏯/⏭ row) via the standard
/// `MediaPlayer` remote-command framework — the sanctioned way for a macOS
/// app to receive these key presses, no private APIs or entitlements
/// involved. macOS routes hardware media keys to whichever app currently
/// has now-playing info published, so keeping `MPNowPlayingInfoCenter` in
/// sync with playback state isn't just informational — it's what makes the
/// keys reach this app at all.
///
/// One for the whole app. `MPRemoteCommandCenter` is app-wide, and each tab
/// used to add its own handlers to it: ⏯ then went to the first tab's
/// handler, which started that tab (and the coordinator stopped the tab you
/// were actually playing). Now every tab registers here and each key goes
/// to one tab — see `target`.
///
/// There's no multi-track concept to skip between (one tune at a time), so
/// the previous/next keys (F7/F9) seek the current tune back/forward by 10
/// seconds instead of switching files — the same convention single-episode
/// media apps (podcasts, audiobooks) commonly use for those keys.
@MainActor
package final class NowPlayingController {
    package static let shared = NowPlayingController()

    private struct Tab {
        weak var engine: PlaybackEngine?
        var subscriptions: Set<AnyCancellable> = []
    }
    private var tabs: [Tab] = []
    /// The tab the keys go to when nothing is playing: the one played last,
    /// or brought to the front since.
    private weak var lastEngine: PlaybackEngine?

    private static let seekSkipInterval: TimeInterval = 10

    private init() {
        configureCommands()
    }

    /// Adds a tab.
    package func register(_ engine: PlaybackEngine) {
        tabs.removeAll { $0.engine == nil || $0.engine === engine }
        // `$segments` rather than `$voices`: a set has no single voice list,
        // and without a title the app stops being a media-key target.
        var subscriptions: Set<AnyCancellable> = []
        // Synchronous, so a key pressed straight after Play already goes
        // to this tab.
        engine.$state
            .filter { $0 == .playing }
            .sink { [weak self, weak engine] _ in
                guard let engine else { return }
                self?.lastEngine = engine
            }
            .store(in: &subscriptions)
        // Deferred: @Published sends before the property changes, and
        // `publish` reads the engine's properties.
        #if os(iOS)
        // The lock screen runs its own clock from the rate; it only needs
        // putting right now and then.
        let time = engine.$currentTime.throttle(for: 1, scheduler: DispatchQueue.main, latest: true)
        #else
        let time = engine.$currentTime
        #endif
        Publishers.CombineLatest4(engine.$state, time, engine.$duration, engine.$segments)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in self?.publish() }
            .store(in: &subscriptions)
        tabs.append(Tab(engine: engine, subscriptions: subscriptions))
        if lastEngine == nil { lastEngine = engine }
    }

    /// Drops a closed tab, so the keys can't reach a tune that's gone.
    package func unregister(_ engine: PlaybackEngine) {
        tabs.removeAll { $0.engine == nil || $0.engine === engine }
        if lastEngine === engine { lastEngine = nil }
        publish()
    }

    /// The tab a media key acts on: whichever is playing; else the one
    /// played last or brought to the front since; else any with a tune.
    package var target: PlaybackEngine? {
        let engines = tabs.compactMap(\.engine)
        if let playing = engines.first(where: { $0.state == .playing }) { return playing }
        if let lastEngine, engines.contains(where: { $0 === lastEngine }), !lastEngine.segments.isEmpty { return lastEngine }
        return engines.first { !$0.segments.isEmpty }
    }

    /// A tab was brought to the front (see `FrontTabObserver` on the Mac).
    package func broughtToFront(_ engine: PlaybackEngine) {
        guard tabs.contains(where: { $0.engine === engine }) else { return }
        // Bringing a tab forward doesn't take the keys from a tune that's
        // playing in another one.
        guard !tabs.contains(where: { $0.engine?.state == .playing }) else { return }
        lastEngine = engine
        publish()
    }

    // MARK: - Commands (internal so tests can press the keys)

    package func togglePlayPause() -> MPRemoteCommandHandlerStatus {
        guard let engine = target else { return .noActionableNowPlayingItem }
        if engine.state == .playing { engine.pause() } else { engine.play() }
        return .success
    }

    package func play() -> MPRemoteCommandHandlerStatus {
        guard let engine = target else { return .noActionableNowPlayingItem }
        engine.play()
        return .success
    }

    package func pause() -> MPRemoteCommandHandlerStatus {
        guard let engine = target else { return .noActionableNowPlayingItem }
        engine.pause()
        return .success
    }

    package func stop() -> MPRemoteCommandHandlerStatus {
        guard let engine = target else { return .noActionableNowPlayingItem }
        engine.stop()
        return .success
    }

    package func skip(by seconds: TimeInterval) -> MPRemoteCommandHandlerStatus {
        guard let engine = target else { return .noActionableNowPlayingItem }
        engine.seek(to: engine.currentTime + seconds)
        return .success
    }

    private func configureCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.play() ?? .commandFailed }
        center.pauseCommand.addTarget { [weak self] _ in self?.pause() ?? .commandFailed }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause() ?? .commandFailed }
        center.stopCommand.addTarget { [weak self] _ in self?.stop() ?? .commandFailed }
        #if os(iOS)
        // A set's tunes are tracks; one tune goes back and forward 10
        // seconds (`publish` offers whichever fits).
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let engine = self?.target else { return .noActionableNowPlayingItem }
            engine.seekToPreviousTune()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let engine = self?.target else { return .noActionableNowPlayingItem }
            engine.seekToNextTune()
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.seekSkipInterval)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.seekSkipInterval)]
        center.skipBackwardCommand.addTarget { [weak self] _ in self?.skip(by: -Self.seekSkipInterval) ?? .commandFailed }
        center.skipForwardCommand.addTarget { [weak self] _ in self?.skip(by: Self.seekSkipInterval) ?? .commandFailed }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let engine = self?.target, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            engine.seek(to: event.positionTime)
            return .success
        }
        #else
        center.previousTrackCommand.addTarget { [weak self] _ in self?.skip(by: -Self.seekSkipInterval) ?? .commandFailed }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.skip(by: Self.seekSkipInterval) ?? .commandFailed }
        #endif
    }

    /// Shows the target tab's tune in Control Center and the menu bar.
    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard let engine = target, let title = engine.currentTitle else {
            center.nowPlayingInfo = nil
            center.playbackState = .unknown
            return
        }
        #if os(iOS)
        let commands = MPRemoteCommandCenter.shared()
        let isSet = engine.segments.count > 1
        commands.previousTrackCommand.isEnabled = isSet
        commands.nextTrackCommand.isEnabled = isSet
        commands.skipBackwardCommand.isEnabled = !isSet
        commands.skipForwardCommand.isEnabled = !isSet
        #endif
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: engine.currentTime,
            MPMediaItemPropertyPlaybackDuration: engine.duration,
            MPNowPlayingInfoPropertyPlaybackRate: engine.state == .playing ? 1.0 : 0.0
        ]
        if let composer = engine.currentComposer, !composer.isEmpty {
            info[MPMediaItemPropertyArtist] = composer
        }
        center.nowPlayingInfo = info
        // Separate from the dictionary above — macOS uses this to decide
        // whether this app is a legitimate "now playing" candidate that
        // hardware media keys should route to at all. Leaving it at the
        // default `.unknown` was the likely reason the keys didn't reliably
        // do anything.
        switch engine.state {
        case .playing: center.playbackState = .playing
        case .paused: center.playbackState = .paused
        case .stopped: center.playbackState = .stopped
        }
    }
}
