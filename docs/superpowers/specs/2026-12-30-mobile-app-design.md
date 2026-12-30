# PipePlayer for iPhone, iPhone Duo and iPad: design

Calls marked **(mine)** weren't discussed. Check those first.

## Intent

Brad's words: "this is for when i'm at practice without my laptop. i want to be able to do nearly the same usage of the app on mobile."

So: open, play, loop and slow down the same tunes and sets on whatever is in the bag, and have changes made at practice waiting on the Mac.

## Decisions (Brad)

- One universal iOS app for iPhone, iPhone Duo and iPad: one app, one App Store listing. The App Store is a maybe; the design keeps it possible.
- Nearly the same features as the Mac app.
- Changes sync with the Mac.
- A shared core with two apps on top. The Mac app keeps its own screens and release process.
- The practice screens as sketched, with the library collapsible on iPad and Duo.

## Goals

- Opens and plays a tune and a set on iPhone, on iPhone Duo (closed, half open, open) and on iPad.
- Works in a hall with no signal.
- A parser or playback fix reaches both apps.
- The same VoiceOver standard as the Mac app.

## Non-goals for the first version

- Plugins, MIDI Out and choosing your own SoundFont.
- Several tunes open at once, or several windows on iPad.
- Widgets, Apple Watch, CarPlay.
- Releasing anything, or putting the Mac app on the App Store.
- Syncing a single tune's tempo, mutes or harmonies. The Mac keeps those with the tab, not in a file. Save the tune as a set to carry them. **(mine)**

## Anti-goals

- Losing an edit because two devices changed the same set.
- Any change to how a tune sounds on the Mac.
- A set that opens with its tunes missing.
- Playback stopping because the Duo was opened or closed.

## Approaches

1. **Shared core, two apps** (picked). One reshuffle up front, then each app has screens suited to it. Some controls are built twice.
2. One combined app with "if on Mac" switches. One set of screens, but it means redoing the Mac build, signing and updates, and full of exceptions.
3. The iPad app running on the Mac. Rejected: rebuilds tabs, plugin windows and updates that already work.

For the library:

1. **An iCloud Drive folder** (picked). Works with Finder and Files.
2. Separate copies on each device, shared by hand. Simpler, but practice changes stay on the phone.
3. Pointing the app at an existing folder. Ruled out by the real sets: *2027 MSR* and *Raigmore Brozzie HJ* each take tunes from two different places.

## What's in the first version

| Area | Included |
|---|---|
| Files | `.bww`, `.bmw`, `.abc`, `.musicxml`, `.xml`, `.mxl`, `.pipepack` |
| Playing | Play, pause, stop, time slider, parts bar, tempo, loop (tune, set, this tune, part, run of parts), drone, lead-in |
| Metronome | Everything in the Mac popover |
| Harmonies | Add, remove, mute |
| Sets | New, add, remove, reorder, rename, lock, per-tune tempo, share |
| Tune details | Edit title, type and composer |
| Export | WAV, AAC and MP4 through the share sheet |
| Sound | The bundled bagpipe SoundFont and its instruments; volume, drone and harmony levels |

## Screens

Layout follows the space available and never the device type. That covers iPad split screen and the Duo changing size mid-tune.

**Practice screen**, top to bottom: set name and lock, set list, tune title with type, composer and meter, parts bar, harmony mutes (when there are any), time slider, tempo, transport, then Drone / Lead-in / Click.

| Space | Layout |
|---|---|
| iPhone upright | One column. The set list scrolls; the controls stay at the bottom. |
| Duo closed (466 × 678 pt) | One column. Too short for the list, so a "Tune 2 of 3" button opens it as a sheet. |
| Duo half open, stood like a laptop | Tune, parts and slider above the fold; tempo, transport and toggles below. "Tune 2 of 3" button. |
| Duo half open, held like a book | Tune on one side of the fold, controls on the other. **(mine)** |
| Duo open (951 × 669 pt) and iPad | Library on the left, practice screen on the right. On the Duo the two meet at the fold. |
| iPhone on its side | Tune on the left, controls on the right. **(mine)** |
| iPad in a narrow split | The matching iPhone layout. |

**Collapsible library** (Duo open and iPad):

- The standard sidebar button hides or shows it. The app remembers which.
- Opening a set turns the sidebar into that set's tunes, with a back button to the library.
- With it hidden, the practice screen takes the full width and a set shows the "Tune 2 of 3" button, so the list is still a tap away.
- Hiding or showing it never touches playback.

**Library:** search, recent items on top, then every tune and set by name. Subfolders are included, with the folder name shown under the item. **(mine)** + adds files or starts a set. Swipe to delete, after a confirmation that says it's removed from every device.

**Touch**

- Tap a part to jump. Touch and hold a part to loop from the current part to that one.
- Tempo − and + step by 1 and repeat when held. Tapping the number types one. Same 20–248 range as the Mac.
- Loop cycles as on the Mac.
- Click toggles the metronome; touch and hold opens its options.
- Everything behind touch and hold is also in the ⋯ menu and offered as a VoiceOver action. **(mine)**
- ⋯ holds volume, instrument, levels, harmonies, tune details, export, share, and a link to the user guide.
- The screen stays awake while a tune plays with the practice screen showing. **(mine)**

## Library and sync

- The library is the app's iCloud Drive folder, shown as **PipePlayer** in Files and in Finder. The Mac app needs no iCloud code of its own to open files there.
- With iCloud off or unavailable, the library is a folder on the device, also visible in Files. When iCloud becomes available the app offers to move it over, and moves nothing without a yes. **(mine)**
- The app asks iCloud to download everything in the folder and shows which items are still waiting.
- **Sets are always `.pipepack`**, holding copies of their tunes. The Dropbox and Filen originals never change.
- To send a set from the Mac: **File → Export Set…** into the PipePlayer folder, and work from that copy from then on.
- A plain `.pipeset` opened on the phone can't reach its tunes. If they're beside it in the library it's converted to a pack. Otherwise the app says to use Export Set… on the Mac. It never opens a set of blank rows.

**Files from elsewhere** (Files, Dropbox, Mail, AirDrop, "Open in"): copied into the library, then opened. The same contents as a file already there opens that one. A different file with the same name gets a number, as `SetList.uniqueName` does today. No share extension is needed. **(mine)**

**The same set changed in two places**

- Each open set remembers what its file held when it was loaded or last saved.
- Changed elsewhere, nothing unsaved here: reload, keeping the place. While playing, the reload waits for a pause or stop.
- Changed elsewhere and edited here: the edits are saved beside it as a second set, "2027 MSR (from iPhone)", with a message. Neither copy is dropped.
- Conflicts iCloud itself reports are handled the same way: the losing version becomes a second set.
- This lives in the shared core because the Mac needs it too. Today an open pack on the Mac would overwrite a change synced from the phone. **This is the one deliberate change in Mac behaviour.**

## Audio

- Playback audio session, taking over from other audio. It activates on Play rather than at launch, so opening the app doesn't stop someone's music.
- Keeps playing with the screen locked or the app in the background.
- **Lock screen:** title, composer, play/pause and a draggable position. A set gets previous/next tune; a single tune gets back/forward 10 seconds. **(mine)** Builds on `NowPlayingController`.
- **Call, alarm or Siri:** pause and keep the place. Resume only when iOS says to.
- **Headphones or Bluetooth speaker disconnect:** pause.
- **Audio route changes or an audio system reset:** rebuild or restart the engine and carry on from the same place.
- The bundled SoundFont is read from the app. Apple's General MIDI bank isn't on iOS, so it isn't offered.

## Project layout

```
Package.swift
Sources/PipePlayerCore/     shared, no AppKit or UIKit
Sources/PipePlayer/         Mac app, still built by package_app.sh
Sources/PipePlayerMobile/   iOS screens and library
iOS/PipePlayer.xcodeproj    app target: entry point, Info.plist, entitlements, icon
Tests/PipePlayerTests/      existing tests
Tests/PipePlayerMobileTests/
```

- `.gitignore` drops every `*.xcodeproj` today and needs an exception.
- Targets share code with Swift's `package` access, so only the mobile app's root view is `public`.
- iOS-only files sit inside `#if os(iOS)`, so `swift build` and `swift test` still work on the Mac. Library, sync and layout rules stay free of UI so they run in the fast Mac tests.
- Minimum iOS 18. Fold support needs 27.1 and is guarded for both OS version and compiler, as `Views/Glass.swift` does, since CI's Xcode 16.4 doesn't have it. **(mine)**
- CI gains a step that builds the iOS app. Existing steps stay. **(mine)**

**Moves to the core as is:** `Parsers/`, `Music/`, `Models/`, `SpokenText`, `PlaybackScheduler`, `PlaybackCoordinator`, `MetronomeSettings`, `ClickPlayer`, `AudioExportFormat`, SoundFont preset reading.

**Needs splitting**

| Today | Change |
|---|---|
| `AppState` | Tune, set and harmony logic to the core. Open/save panels and the window stay in the Mac app. |
| `PlaybackEngine` | To the core. Plugins, MIDI Out and the General MIDI path compile for the Mac only. On iOS the audio engine starts on Play. |
| `NowPlayingController` | To the core. Following the front window stays on the Mac. |
| `SoundSettings` | To the core. iOS uses the bundled SoundFont in place and skips `~/Library/SoundFonts`. |
| `RecentTunes` | Bookmark handling differs per platform. |
| `MXLArchiveReader`, `SetPackage`, `TuneMetadataEditor` | All run `unzip`, `ditto` or `zip`, which iOS lacks. Replace with one zip reader and writer on Apple's Compression framework, used by both apps. |

The zip code reads what `ditto`, `zip`, MuseScore and Ensemble write. It refuses entries that would land outside the target folder and caps unpacked size. Editing an `.mxl` rewrites only the score entry and leaves the others byte for byte.

**Stays Mac-only:** tabs and `TuneOpener`, `TransportKeys`, plugin windows, `MIDIOutputManager`, `AudioUnitCatalog`, Sparkle, the Settings window, `package_app.sh`.

**Around the fold:** Apple's headers say not to lay out from the hinge angle. Use SwiftUI's `ArrangementView` and reserved regions, which report where the fold is. Whether the sidebar's edge lands on the fold by itself is unproven, so check it in the simulator first and set the column width from the reserved region if it doesn't.

## Keeping the App Store possible

- Bundle ID `com.brokosz.pipeplayer`, the same as the Mac app, which a shared listing would need.
- Bundle `FreesoundGHB.sf2` and `click.wav` by name. Both are CC0. The other SoundFonts on Brad's Mac must never be picked up by a wildcard, as `package_app.sh` does.
- Public APIs only. No Sparkle. No Ko-fi link.
- Launch screen, all iPad orientations and a privacy manifest from the start.
- No GPL code found: PipePlayer and the parser its grammar was checked against are both MIT.
- **Check before submitting:** the embellishment table was transcribed from Ensemble's palettes (`DEVELOPMENT.md`). Ensemble's terms haven't been checked.

## Accessibility

- Every control has a name, value and action. `SpokenText` supplies the wording.
- Labels sit on the buttons as text where the Mac relies on hover help.
- Text sizes up to the accessibility range: the upper area scrolls and the controls stay reachable.
- Touch targets at least 44 pt. State is never shown by colour alone.

## Testing

- Test-first. The Mac suite passes after every step of the reshuffle, before any mobile screen exists.
- **Mac tests, new:** zip round trips against files from `ditto` and `zip`, damaged and hostile archives; importing and naming; the two-places rules; which layout a given size gets.
- **Mac app by hand:** `package_app.sh` and `scripts/check_bundle.sh` still pass; the packaged app opens, plays and exports.
- **Simulator, by looking:** iPhone, Duo (closed, half open, open) and iPad, each opening and playing a tune and a set, sidebar shown and hidden, light and dark, large text. The Duo opened and closed mid-tune.

**What the simulator can't settle**

- Real iCloud sync between the phone and the Mac. It needs a physical device and an iCloud container registered in Brad's developer account. This Mac currently has only the Developer ID certificate used for Mac releases, not one for running on an iPhone. The sync rules are tested against ordinary folders until then.
- Real calls, Bluetooth dropouts, and how it sounds on a phone speaker.

The first version is **done** when the simulator checks pass. It's **ready to rely on at practice** only after the device checks, which need Brad.

## Left to the builder

- Exact spacing, icons and animation, using standard iOS controls.
- How the library index is kept up to date.
- Where per-tune settings (tempo, mutes, harmonies, instrument) are stored on the device.
- The order of the core reshuffle, as long as the Mac suite passes at each step.

Nothing is pushed, merged or released without Brad's say-so. `site/` isn't touched, since pushing it publishes the website.
