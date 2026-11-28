# Roadmap

Things planned but not started.

## Homebrew cask

`brew install --cask pipeplayer`.

- Start with our own tap (`brokosz/homebrew-tap`). The official
  `homebrew/cask` repo has notability requirements, so apply there later.
- Point the cask at the versioned release zip
  (`releases/download/vX.Y.Z/PipePlayer-X.Y.Z.zip`), not the fixed-name
  `PipePlayer.zip`, so its `sha256` stays valid.
- `auto_updates true`, because Sparkle updates the app itself and brew
  shouldn't fight it.
- `depends_on macos: ">= :ventura"` and `depends_on arch: :arm64`, to match
  the build.
- `livecheck` against GitHub's latest release.
- `zap` removes the app's preferences (`com.brokosz.pipeplayer`).
- The release workflow updates the version and `sha256` in the tap after
  publishing, so nobody has to bump it by hand.

## Mac App Store

A second distribution channel alongside the notarized GitHub build.

- **Sandbox.** Required. The bookmarks for recent tunes and set lists
  (`RecentTunes`, `SetList`) need `.withSecurityScope` and
  start/stop-accessing calls, or files stop opening after relaunch. A set
  list's tunes may need access granted through the open panel.
- **Plugins.** A sandboxed host can't load other developers' AUv2 plugins
  in-process. Load out-of-process (`.loadOutOfProcess`), and check how
  plugin editor windows behave that way.
- **No Sparkle.** The App Store handles updates. Build Sparkle out of the
  App Store variant, along with the Check for Updates menu and the
  update-check setting.
- **Signing.** Apple Distribution cert, Mac App Store provisioning profile,
  sandbox entitlements, and a workflow step that uploads to App Store
  Connect (`xcrun altool --upload-app`, using the existing API key).
- **Listing.** Screenshots, description, privacy label (no data collected),
  pricing, review. Confirm the bundled SoundFonts' licenses allow App Store
  distribution.

## iPhone and iPad

PipePlayer on iOS and iPadOS, ideally a universal purchase with the Mac app.

- **Shared core.** The parsers, music model, MIDI event building and
  playback scheduling have no AppKit and should move into a shared target
  as they are.
- **AppKit to replace.** `NSOpenPanel`/`NSSavePanel` (document picker and
  file exporter), `PluginWindowController` (an AUv3 view controller in a
  sheet), the Settings window, the `.radioGroup` picker, and the AppKit
  bits in `AppState`, `TuneOpener`, `ContentView`, `TransportControlsView`
  and `PlaybackEngine`.
- **Audio.** `AVAudioEngine` and `AVAudioUnitSampler` work as-is. Add an
  audio session, background playback, and Now Playing / lock-screen
  controls. Plugins are AUv3 only.
- **Files.** Open tunes from Files, AirDrop and other apps (document types
  and "Open in"). Same security-scoped bookmark work as the sandboxed Mac
  build.
- **Layout.** Tabs, the set list sidebar and transport controls need a
  compact iPhone layout. iPad can stay close to the Mac layout.
- **MIDI out.** CoreMIDI works on iOS (network, Bluetooth, USB), so MIDI
  output can stay.
