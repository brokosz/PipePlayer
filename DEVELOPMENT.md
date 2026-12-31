# Developing PipePlayer

Building from source, working on the code, and how specific file-format
quirks are handled. For what the app does, see [README.md](README.md).

## Requirements

- macOS 13 or later
- Swift 5.10+ toolchain. Xcode or the standalone Command Line Tools both
  work; Xcode isn't required for the Mac app
- Xcode, for the iPhone and iPad app and the Mac App Store app

## Building & running

```bash
swift build              # debug build
swift test               # parser/expander unit tests
swift run PipePlayer     # run from Terminal
```

To build a proper `.app` bundle (icon slot, ad-hoc signature) instead of a
bare executable:

```bash
./package_app.sh
```

This produces a release build at `dist/PipePlayer.app`. Copy it to
`/Applications` or `~/Applications`. Re-run after code changes.

### The iPhone and iPad app

The code is in four modules:

- `PipePlayerCore`: parsers, playback, sets, export. Shared, with no AppKit
  or UIKit
- `PipePlayer`: the Mac app, as a library
- `PipePlayerDirect`: the GitHub build of it, which adds Sparkle
- `PipePlayerMobile`: the iPhone and iPad app. What it decides (which layout
  fits, what's in the library, what a phone call does) is in `Logic/`, with
  no UI in it, so `swift test` covers it on a Mac

`iOS/PipePlayer.xcodeproj` only wraps `PipePlayerMobile` in an app. Open it
and run the **PipePlayer iOS** scheme, or:

```bash
xcodebuild -project iOS/PipePlayer.xcodeproj -scheme "PipePlayer iOS" \
  -destination "generic/platform=iOS Simulator" -derivedDataPath .build/ios build
scripts/check_ios_bundle.sh .build/ios/Build/Products/Debug-iphonesimulator/PipePlayer.app
```

The layout goes by the space there is and the fold's position, never the
device, so an iPhone Duo opened mid-tune is only a change of size
(`PracticeLayout`). iCloud Drive needs a signed build on a real device; in
the simulator the library stays in the app's own folder.

### The library

Folder rules are in `PipePlayerCore/Library`, shared by every version. The Mac's
pane is `PipePlayer/Library`; it finds the folder when it's first shown, not at
launch. Every tab shows the same one, from `MacLibrary.shared`.

A development build can reach your real library, because naming the container
in `Info.plist` is enough without the sandbox. So `MacLibrary.place` gives
debug builds, and any bundle ID but `com.brokosz.pipeplayer`, a scratch folder.
`PIPEPLAYER_LIBRARY` names one of your own:

```bash
PIPEPLAYER_BUNDLE_ID=com.example.pipeplayer.test ./package_app.sh
open -n --env PIPEPLAYER_LIBRARY=/tmp/TestLibrary dist/PipePlayer.app
```

`./package_app.sh` on its own makes a release build with the real ID. That one
opens your real tunes.

### The Mac App Store app

The same Mac app, sandboxed and without Sparkle. `iOS/MacApp` wraps the
`PipePlayer` library in an app; the **PipePlayer Mac** scheme in
`iOS/PipePlayer.xcodeproj` builds it.

```bash
scripts/app_store.sh mac            # archive and check, nothing leaves the Mac
scripts/app_store.sh mac --upload   # and send it to App Store Connect
```

`scripts/app_store.sh ios` does the same for the iPhone and iPad app.

Their versions follow the GitHub release: set both numbers in the project, for
both apps, and give every upload a new build number.
`scripts/check_mac_store_bundle.sh` fails an app that has any Sparkle in it
or isn't sandboxed.

What differs in the sandbox is decided at run time, so the GitHub build runs
the same code and none of this applies to it:

- **Files.** The app can only read what was opened, and keeps that access in
  security-scoped bookmarks (`FilePermissions`). A set's tunes are separate
  files, so the first time it asks for their folder; say no and the set has
  an Allow Access button.
- **SoundFonts** are copied to `Library/SoundFonts` in the app's container.
  One added in the GitHub build has to be added again.
- **Plugins** already load out of process, which the sandbox requires.

To try it without touching the real app's settings, build it under another
bundle ID.

## CI & releases

Every push and PR to `main` runs `swift build` and `swift test`, and builds
the iPhone and iPad app and the Mac App Store app, on macOS via
[GitHub Actions](.github/workflows/ci.yml). Releases are the GitHub Mac app
only.

To cut a release, push an annotated `v*` tag whose message is the version
followed by the release notes in Markdown:

```sh
git tag -a --cleanup=whitespace v1.7.0 -m v1.7.0 -m "## Fixed

- What changed and why it matters, in plain language."
git push origin v1.7.0
```

`--cleanup=whitespace` keeps `## Fixed`-style headings (git otherwise drops
lines starting with `#`), and the first line must be the version: git keeps
the first paragraph out of the notes. [The release workflow](.github/workflows/release.yml)
refuses a tag that breaks either rule, before building anything.

The workflow builds `PipePlayer.app` with the tag version as
`CFBundleVersion`, signs it with the Developer ID cert, notarizes and staples
it, zips it, signs the zip for Sparkle with the
`SPARKLE_ED_PRIVATE_KEY` secret (checked against the `SUPublicEDKey` in the
app), writes `appcast.xml`, and publishes the zip, the appcast and the notes
to Releases. Installed copies read
`releases/latest/download/appcast.xml`, so the newest release is always the
feed. Running the workflow manually from the Actions tab uploads the build
as a workflow artifact instead.

Lose the Sparkle private key and installed apps can't be updated again.

### Signing

`package_app.sh` signs ad-hoc unless `PIPEPLAYER_SIGN_IDENTITY` names a
Developer ID Application identity. Then it signs inside-out (Sparkle's
helpers, the framework, the app) with the hardened runtime, and gives the app
`Resources/PipePlayer.entitlements`. That file turns off library validation,
since plugins from other developers bring their editor views into the app.
(The plugins themselves load out of process, so one that crashes can't take
PipePlayer with it.)

The iCloud library needs a provisioning profile, embedded in the app:
`PIPEPLAYER_PROFILE` names a Developer ID one for `com.brokosz.pipeplayer`.
Without it `package_app.sh` leaves the iCloud entitlements out, because macOS
won't launch an app that claims them with no profile. That build finds the
library only if iCloud has already made its folder on this Mac.
`scripts/check_bundle.sh` fails a Developer ID build without the profile, the
entitlements or the container's name.

The release workflow needs these secrets:

| Secret | What |
|---|---|
| `DEVELOPER_ID_P12` | base64 of the Developer ID Application `.p12` (cert + private key) |
| `DEVELOPER_ID_P12_PASSWORD` | its export password |
| `DEVELOPER_ID_PROFILE` | base64 of the Developer ID `.provisionprofile` |
| `NOTARY_KEY_P8` | App Store Connect API key `.p8`, raw or base64 |
| `NOTARY_KEY_ID` | that key's ID |
| `NOTARY_ISSUER_ID` | the team's issuer ID |

The Developer ID cert expires on 2027-12-28; renew it before then. A profile
lasts 18 years, but only works with the cert it was made for: a new cert needs
a new profile, and the secrets change together. An app whose profile has
expired won't launch.

The Mac App Store build's profiles are Xcode's to manage. Archiving needs a
development one, good for a year and only for Macs on the team's device list.
On a new Mac, or after a year, build once with these flags (archiving can't
add the Mac), then use `scripts/app_store.sh mac`:

```bash
xcodebuild -project iOS/PipePlayer.xcodeproj -scheme "PipePlayer Mac" \
  -destination "platform=macOS" -derivedDataPath .build/store-mac \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
```

## Format notes

### BMW files

`.bmw` files are supported when they use the same plain-text tune-code
grammar as `.bww`. That covers nearly all Bagpipe Music Writer Gold-era
exports, including some older header variants. Pre-Gold BMW-DOS binary
files are a different, mostly undocumented format and are rejected with an
error instead of being mis-parsed.

### Parts, repeats and endings

Parts follow the file's own structure markers, never its layout. The specs
these were checked against: the
[BWW format spec](https://github.com/andyrblank/bww-format-spec),
[ABC 2.1](https://abcnotation.com/wiki/abc:standard:v2.1/), and
[MusicXML](https://musicxml.formats.music).

- BWW: `''!I` ends a repeat, `!I` ends a part, and `I!''`/`I!` start a
  repeat. `!`, `!!` and anything ending in `t` are barlines; a staff line
  break means nothing musically, and a part routinely runs across several
  lines. `'1`, `'2`, `'22`–`'28` and `'224` are endings (first digit = the
  time it's played); `'si`, `'do`, `'bis` and `'intro` brackets don't
  affect playback.
- Where real files bend those rules, the reading that keeps their intent
  wins (each case was found in the ~16,800-file collection the parser was
  checked against):
  - `!I` inside a repeat that a later `''!I` closes is a heavy barline at
    a staff line's end, not a part end. So is a bare `I!` inside an open
    repeat.
  - A repeat with no `''!I` repeats if it opened with dots (`I!''`); a
    bare `I! ... !I` is a part written out once. A `''!I` with no start
    repeats from the start of its part.
  - A pickup (up to one bar) written before the repeat sign stays with its
    part but plays the first time only.
  - A second ending with no first ending in its part is ignored. A first
    ending closed by `!I` still repeats once its second ending follows.
- An ending can start mid-bar in real files (Raigmore: `gg LAr_8 gbr LAl_8
  '1 gg LAr_8 El_8`). The spec says an ending written after a note starts
  with the next bar, but taken literally that leaves Raigmore's first
  ending empty. The bar is split at the marker instead, so its common half
  plays on both passes.
- A second ending written after the repeat sign (`''!I '2 ...`, or a
  MusicXML backward repeat followed by `<ending number="2">`) belongs to
  the repeated part (`Tune.attachingTrailingEndings`). A part with no
  repeat plays every measure; an ending marker there never silences music.
- ABC's header `P:` play order (`P:AABB`) isn't applied yet; parts play in
  the order written.
- `PlayOrder` is the single walk of the play order. `MIDIEventBuilder`
  schedules audio from it and `PartProgressView` draws from it, so the
  progress bar can't drift from what's heard. Segments are sized by
  written length (both endings counted once) and fill once per pass.

### Ornaments

The common embellishments are exact: doublings, throws, grips, birls,
taorluath, crunluath, strikes, single grace notes, and most of the
piobaireachd vocabulary. A few rare or regional tokens fall back to a
single grace note. The tune still plays, with a less accurate ornament in
that spot.

Grace notes take their time from the note they decorate, capped at half
that note's duration. Adding time instead made heavily ornamented tunes
drift slow; one tune marked 90bpm was playing at about 84.

### Tempo

`TuneTempo` and ABC's `Q:` are read in the meter's usual beat unit: quarter
note for simple time (2/4, 3/4, 4/4, unscaled), half note for cut time
(2/2, ×2), dotted quarter for compound time (6/8, 9/8, 12/8, ×1.5). Without
this, cut-time reels and jigs played well under speed.

The transport's tempo field shows the number as written (132 for a jig)
while playback runs at the scaled value (198). This applies only to
BWW/BMW/ABC. MusicXML's `<sound tempo>` is always quarter-note bpm per spec.

Slow airs, laments, and songs (BWW's "Y" record or ABC's `R:` field) skip
the compound-time scaling. That convention is for dance tunes, and an air in
6/8 shouldn't be sped up for it. With no stated tempo, the tune type
(march, strathspey, reel, hornpipe, jig) picks a default.

### Strathspey pointing

Written strathspey rhythm is dot-cut (3:1) and its reverse, the Scotch
snap. Played literally it sounds lazy. `PerformanceStyle` tightens each
adjacent 3:1 pair to 5:1 right before events are built, so live playback,
export, and the progress bar all agree. Pair totals are preserved, so the
beat doesn't move. It never inserts silence between notes. A chanter can't
stop sounding, and an earlier version that detached notes sounded wrong
immediately.

### ABC sets

An ABC file can hold several `X:` tunes back to back, each with its own
header. They're combined into one playable tune. Each keeps its own tempo
(later tunes' durations are stretched relative to the first), so the tempo
control scales the whole set together, like a band speeding up a medley.
Each part keeps its own `R:` tune type, so a strathspey followed by a reel
gets pointed and then played straight.

### Voices

ABC and BWW/BMW are single-voice. The grammars have no concept of
simultaneous parts, so every file loads as one "Melody" voice. A
MusicXML file can carry several.

Band seconds for BWW tunes live in their own files, so Add Harmony loads
another file as extra voices. `VoiceAligner.fit` fits it to the melody part
by part: tempo, repeats and endings come from the melody (seconds files
often omit repeats and state their own tempo), and a part with a different
bar count is scaled as a whole so it can't shift later parts. Harmony that
lives inside a single BWW file ("3rd line = seconds for 2nd line") is prose
and isn't attempted.

### Sets

A `.pipeset` file (JSON, `SetList`) lists tunes by path relative to the
set file, with a bookmark as fallback and an optional per-tune tempo.

`PlaybackEngine` plays a list of `PlaybackSegment`s (voices + tempo); a
single tune is a list of one. Events and the part timeline are built per
segment and laid end to end: segment *k+1* starts at segment *k*'s last
part end, so the scheduler plays a set as one gap-free run, and scrubbing,
looping and export work across it. `tempo` is the tempo of the segment at
the playhead; changing it rescales only that segment.

### MusicXML

Every `<part>` is its own simultaneous, mutable voice. `<chord>` notes
(stacked pitches within one part) are skipped; that's a different mechanism
and not something the app plays. Grace notes are read as literal pitches,
same as ABC, since MusicXML has nothing like BWW's named ornament tokens.

G and A are the only chanter pitches with low and high registers. They're
resolved by collecting every octave each letter is written at within a
part. If there are exactly two, the lower is low G/A and the higher is
high. Octave numbers alone aren't reliable across exporters; one exporter's
"high" register collided with this app's low-register constant.

`.mxl` archives are unpacked with the system `unzip` instead of a bundled
ZIP library.

Each voice tracks repeats and section boundaries from its own barlines. If
a file's voices disagree about where sections start and end, they can drift
apart by a second or two over a long tune. The app doesn't override one
voice's timing with another's to force sync.

### Audio export

Export renders offline using `AVAudioEngine`'s manual rendering mode
instead of recording a live playthrough. Timing is identical, it runs as
fast as the CPU allows, and nothing plays through the speakers.

Each render chunk ends at the buffer's max size or the next note event's
exact frame, whichever comes first. With fixed chunk sizes, grace notes as
short as ~23ms could land in the same chunk as other notes, stacking their
onsets and clipping.

MP3 isn't offered. Apple's frameworks decode MP3 but can't encode it, and a
third-party encoder would be the project's only dependency.

## Credits

- BWW/BMW grammar details (pitch letters, duration codes, dots, ties,
  barline/repeat semantics) were cross-checked against
  [tomvodi/limepipes-plugin-bww](https://github.com/tomvodi/limepipes-plugin-bww)
  (MIT), an open-source parser for the format.
- The embellishment-to-grace-note table holds the standard Highland bagpipe
  gracings, transcribed from [Ensemble](https://thisisensemble.com)'s
  embellishment palettes.
