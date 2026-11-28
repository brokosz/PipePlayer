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
