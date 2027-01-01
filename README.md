# PipePlayer

A free Mac app that plays bagpipe tune files out loud. No pipes or practice
chanter needed.

**[pipeplayer.app](https://pipeplayer.app)** — hear it before you download.

It opens tunes from **Bagpipe Music Writer**, **Bagpipe Musicworks Gold**,
**Bagpipe Reader**, **Ensemble**, or anything that exports **MusicXML**, and
plays them with the grace notes, doublings, throws, and other Highland
ornamentation intact.

## Why

Tune collections pile up as `.bww`, `.bmw`, `.abc`, and `.musicxml` files,
and they stay silent until you sit down with an instrument and work them
out. PipePlayer plays them so you can hear a tune before learning it, check
a transcription for mistakes, or send someone a recording.

## What it does

- Opens `.abc`, `.bww`, `.bmw`, `.musicxml`, `.xml`, and `.mxl` files
- Plays ornaments from a reference table of what pipers actually play:
  doublings, throws, grips, taorluath, birls, strikes, crunluath
- One tab per tune. Starting playback in one tab stops the others
- A library in iCloud Drive that your Mac, iPhone and iPad share, with
  folders
- Play, pause, seek, tempo, volume, and an optional drone
- Loop the whole tune or a single part, for drilling it or playing along
- A metronome that follows the tune: its meter, tempo, pickups and sets,
  with subdivisions, accents and a one- or two-bar count-in
- MusicXML harmony arrangements play all parts together, with a mute
  checkbox per part
- Exports to WAV, AAC, or MP4 using your current instrument and settings
- Comes with a Highland bagpipe SoundFont (chanter and drones) as its
  default sound. Or use Apple's built-in instrument bank, a SoundFont you
  supply, or any virtual instrument installed on your Mac, picked once in
  Settings (⌘,); each tab can still use its own instrument
- Can act as a MIDI source for a DAW, notation app, or hardware synth,
  in sync with playback

## Getting it

Download the latest build from the
[Releases page](https://github.com/brokosz/PipePlayer/releases/latest) and
drag `PipePlayer.app` into Applications.

It's signed and notarized by Apple, so it opens like any other app.

From 1.7.0 on, PipePlayer updates itself (using
[Sparkle](https://sparkle-project.org)): **PipePlayer → Check for
Updates…**, or let it check on its own.

## Using it

Open a tune (**File → Open…** or drag it onto the window) and press play.

- The bar across the top shows each part of the tune and where you are.
  Click a part to jump to it
- The loop button (⟳) cycles through looping the tune, looping just the
  part you're in, and off. While a part loops, click another part to loop
  that one instead. You can change the tempo without stopping
- Tempo, volume, and the other controls change playback only. The file is
  never modified
- Strathspeys are played pointed, the way a piper plays them, instead of
  the softer swing of the written rhythm
- Each tune opens in its own tab. Opening a tune that's already open
  switches to its tab
- Drop a second tune on the bottom of the window, or use **File → Make
  Set**, to turn the open tune into a set
- **File → New Set** makes a set list: tunes that play straight through,
  each once, the next coming in on the beat, for an MSR or a few jigs
  together. Add tunes with + or by dropping them, drag to reorder, and set
  each tune's tempo while it plays. Save it as a `.pipeset` next to your
  tunes; changes save as you go
- Tunes in a set can have harmonies too: right-click a tune in the list for
  **Add Harmony…**, or drop a file on the right half of the window. To keep
  a tune and its seconds together, use **File → Save as Set…** on the tune
- Each added harmony has a mute checkbox and an × to remove it
- To play seconds or another harmony along with a tune, drop its file on
  the right half of the window (**Add as Harmony**), or use **File → Add
  Harmony…**. It follows the tune's tempo and repeats, and gets its own mute
  checkbox. Right-click that checkbox to remove it
- The button at the top left (⇧⌘L) shows your library, the tunes and sets
  you keep in iCloud Drive, in a pane beside the player. Drag files or whole folders in to copy them there, and drag tunes
  between folders. **File → Add to Library** copies in the one that's open.
  Files you open from anywhere else stay where they are
- Tabs come back after you quit, with the same tempo, muted voices and
  added harmonies
- The export button (⬆) saves what you're hearing as an audio file

## iPhone and iPad

There's an iPhone and iPad app too, iPhone Duo included. It isn't in the
App Store yet; for now you can build it yourself with Xcode (see
[DEVELOPMENT.md](DEVELOPMENT.md#the-iphone-and-ipad-app)).

- Plays the same tunes and sets, with the same sound, part loops, tempo,
  drone, metronome, harmonies and export
- Your tunes live in the PipePlayer folder in iCloud Drive, or on the
  device if you'd rather. It's the same library as the Mac's: a set you
  change in one place changes in the other
- Folders, as deep as you like. Touch and hold a tune, set or folder to
  rename, move or delete it
- Keeps playing with the screen locked, and stops for a phone call
- Add a SoundFont (`.sf2`) of your own under Sound. Added ones stay on that
  device
- On the Mac only: plugin instruments and MIDI output

## Privacy

PipePlayer collects nothing. No account, no analytics. Its only network
request is the update check, which reads the release feed on GitHub. If you
use the library, its files are in your own iCloud Drive, which Apple syncs
between your devices. It remembers your recent files and open tabs between
launches, stored locally on your Mac.

## Support

For help, email [support@pipeplayer.app](mailto:support@pipeplayer.app) or
[open an issue](https://github.com/brokosz/PipePlayer/issues).

PipePlayer is free and staying that way. If you use it and it's earned a
spot in your practice, you can [buy me a coffee on Ko-fi](https://ko-fi.com/brokosz).

## For developers

Build instructions, internals, and file-format notes are in
[DEVELOPMENT.md](DEVELOPMENT.md).

## Credits

The bundled Highland bagpipe sound is built from
[Great Highland bagpipe samples](https://freesound.org/people/IowaSpaceWizard/packs/29644/)
by [IowaSpaceWizard](https://freesound.org/people/IowaSpaceWizard/) on
Freesound, released under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). CC0 doesn't
require credit; it's given anyway. Thank you.

The metronome's click is
[MPC Metronome click](https://freesound.org/people/trader_one/sounds/684106/)
by [trader_one](https://freesound.org/people/trader_one/) on Freesound, also
CC0 1.0.

## License

MIT. See [LICENSE](LICENSE). The bundled samples are CC0 (see Credits).
