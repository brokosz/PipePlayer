# Settings window — design

## Intent

Every tab carries three rows of instrument setup (preset picker, SoundFont folder button and "Using SoundFont…" line, plugin menu) for something Brad sets once and rarely touches. The plugin choice is also forgotten at every launch. Move the setup into a standard Settings window (⌘,) and leave each tab with what you actually play with.

## Decisions (Brad)

- The sound source (built-in, a SoundFont, or a plugin) is one app-wide choice in Settings.
- The instrument stays per tab: "if anything, i'd change the instrument per tab, but that's about it."
- The volume slider follows Apple's HIG: speaker icons at each end, inline with the transport, like Music.

## Goals

- **Settings → Sound:**
  - Source: Built-in / SoundFont (Choose… + file name) / Plugin (menu of installed instrument Audio Units).
  - Drone level, harmony level (today constants: drone 0.7, harmony 0.7 of melody velocity).
- **Settings → General:** reopen tabs at launch (default on); check for updates automatically (Sparkle's `automaticallyChecksForUpdates`).
- **Behaviour:**
  - Changing the source in Settings switches every open tab, including one that's playing.
  - The plugin is remembered across launches. If it's gone at launch, fall back to built-in and show why in Settings.
  - The existing saved SoundFont path carries over.
  - Each tab keeps its own instrument: a SoundFont / GM preset, or, with a plugin, whatever is set in the plugin's own window, opened per tab via "Edit Plugin…".
  - A tab's preset is restored with the tab. New tabs start with the last preset picked.
- **Volume:** a `Slider` with `speaker.fill` / `speaker.wave.3.fill` as minimum/maximum value labels, accessibility label "Volume", on the transport row. The last volume is remembered for new tabs and relaunch.
- **Removed from the tab:** SoundFont folder button, "Using SoundFont…" line and Use Built-in button, plugin menu.

## Non-goals

- Saving a plugin's internal state (its own preset/patch) across launches.
- Per-tab sound sources.
- New playback features.

## Anti-goals

- A tab silently playing a different source than Settings shows.
- A missing plugin or SoundFont at launch leaving tabs silent with no explanation.

## Approaches

1. **SwiftUI `Settings` scene with an app-wide settings object every engine follows** — picked. Standard ⌘, window, matches macOS.
2. Sound source per tab (today's model, just tidied) — rejected by Brad.
3. Settings in a menu or popover instead of a window — rejected: clumsy for a file chooser and a plugin list.

## Constraints

macOS 13+, SwiftUI, one `PlaybackEngine` per tab, tabs restored via `@SceneStorage`.

## Left to the builder

How the shared settings object reaches engines (singleton vs injected), how a plugin is identified across launches (component type/subtype/manufacturer is the obvious key), and the exact Settings layout.
