# Roadmap

Things planned but not started.

## Library

Next: a library window on the Mac sharing the iPhone and iPad's iCloud
library, and folders on every version (see the
[design](docs/superpowers/specs/2026-12-30-library-folders-design.md)).

After that, on every version:

- **Tags.** A tune can have several, where it can only be in one folder.
- **Smart folders.** Saved searches that fill themselves, by tag, type or
  time signature.
- **Sorting** by more than name: date added, last played, type, composer.
- **Sharing** a folder or set with other people, such as a band.
- **Bringing in tunes already on the Mac.** Finds them and copies them in,
  without adding each by hand.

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

Uploaded for TestFlight since 2026-12-30 (see
[DEVELOPMENT.md](DEVELOPMENT.md#the-mac-app-store-app)). Sandboxed, no
Sparkle, built from the same code as the GitHub build. Still to check:

- **Switching over.** It shares the GitHub build's bundle ID. Not known yet:
  whether installing it replaces the GitHub copy in `/Applications`.

Before the App Store:

- **Listing.** Screenshots, description, privacy label (no data collected),
  pricing, review. FreesoundGHB, the one SoundFont it ships, is CC0.

Not blocking: a plugin that loads with no outputs crashes PipePlayer when
picked, in the GitHub build too. Seen with Pigments, on a Mac whose plugin
drive wasn't connected.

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
