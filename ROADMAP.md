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

Built, not uploaded (see [DEVELOPMENT.md](DEVELOPMENT.md#the-mac-app-store-app)).
Sandboxed, no Sparkle, built from the same code as the GitHub
build. Before TestFlight:

- **Upload.** `scripts/mac_app_store.sh --upload`. The first one creates the
  Apple Distribution certificate and the profile. The app record needs macOS
  as a platform in App Store Connect, if it isn't there yet.
- **Switching over.** It shares the GitHub build's bundle ID. Not known yet:
  whether installing it replaces the GitHub copy in `/Applications`.
- **Plugins with no output.** Pigments loads out of process with no error and
  no outputs, and PipePlayer crashes connecting it, then again at every
  launch. The GitHub build does the same. Turn it down with a message.

Before the App Store:

- **Listing.** Screenshots, description, privacy label (no data collected),
  pricing, review. FreesoundGHB, the one SoundFont it ships, is CC0.

## iPhone and iPad

Built, not released (see [DEVELOPMENT.md](DEVELOPMENT.md#the-iphone-and-ipad-app)).
Before the App Store:

- **On real devices.** iCloud Drive syncing with a Mac, sound on a phone's
  own speaker, a call or unplugged headphones mid-tune, battery use.
- **Signing.** Register the bundle ID and the iCloud container, and add a
  build to upload.
- **Listing.** Screenshots, description, privacy label.
- **Later.** MIDI out, AUv3 instruments, and added SoundFonts syncing
  between devices.
