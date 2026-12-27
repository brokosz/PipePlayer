# Time signature and metronome: design

Calls marked **(mine)** weren't discussed. Check those first.

## Intent

Show the meter of the tune being played, and add a click that follows it. I take this to be for practising with a tune: hearing where the beat falls, especially in ornamented passages, pickups and sets that change meter.

## Decisions (Brad)

- The metronome runs only with a tune loaded.
- Header: the meter sits by type and composer. In a set it follows the playhead.
- A toggle in the transport row plus a popover: subdivision (beat, halves, triplets, quarters), accents (first beat, all equal, strong/weak, custom), click volume.
- The click follows tempo changes, loops, seeks and sets.
- The beat comes from the meter, never from `displayTempoScaleFactor`.
- A pickup never gets the downbeat accent.
- Clicks go through `PlaybackScheduler` and have their own sound source.
- Clicks don't go to MIDI Out or exports.
- Tests for the click grid come first.
- The click is one CC0 sample Brad picked, pitched up for accents.
- An optional count-in of clicks before the tune, like the E lead-in.

## Non-goals

- A standalone metronome with no tune.
- Editing the meter in the header.
- Clicks in exports or over MIDI, even as an option. **(mine)**
- Changing how fast any existing file plays.

## Anti-goals

- An accent on the wrong beat. Worse than no accent.
- A click that drifts from the notes or hiccups at a loop seam.
- Changing a metronome setting making the tune stutter.

## Approaches

1. **Clicks in the tune's own timeline, played by a dedicated click player** (picked). One clock for notes and clicks, and no dependency on a SoundFont or plugin.
2. Same timeline, second sampler on macOS's drum sounds. Less code, but silent if that system file moves.
3. Pre-rendered click track. Tightest timing, but re-rendered on every tempo or setting change.

## Meter model

- A `Meter` value: beats on top, note value below. It gives:
  - **Bar length** in quarter notes.
  - **Beat length:** a dotted note when the top number is over 3 and divisible by 3 (6/8, 9/8, 12/8), otherwise one bottom-number note. So 2/2 clicks halves and 3/4 clicks quarters. This is the rule `BWWParser.tempoScaleFactor` already uses.
  - **Beats per bar:** 6/8 has 2, 9/8 has 3, 2/2 has 2.
- Each `Measure` carries its meter (nil if the file never states one) and a time stretch, normally 1.
- `Tune.timeSignature` becomes the *first* meter in the file, not the last.
- **Tempo is untouched.** BWW and ABC tempo scaling must give the same result as today for every file, including files that change meter: BWW keeps scaling by the last meter. **(mine)**

Per format:

| Format | Change |
|---|---|
| BWW | A meter token applies from the next note on. A measure takes the meter in force at its first note. |
| ABC | Body `M:` lines and inline `[M:…]`, both skipped today, change the meter from there on. |
| ABC sets | `combineSet` gives each measure its own tune's meter, and records the stretch it applied to the note lengths. |
| MusicXML | The meter is tracked per voice while parsing, so a later voice can't overwrite an earlier one. |

No meter stated, or one that can't be read (`M:none`): the header shows nothing and the click assumes 2/4. **(mine)**

`EmbellishmentExpander.expand(tune:)` builds new `Measure` values from scratch and would drop the new fields. It must keep them.

## Click grid

A pure function next to `PlayOrder`: a tune and a tempo in, a list of timed clicks out. It walks `PlayOrder.passes` of the first voice. In a set, `rebuildEvents` calls it per tune and offsets the result, as it does for `partTimeline`.

**Timing.** Beats are placed on written time (after `PerformanceStyle`, before ornaments), then mapped note by note onto the expanded timing. A big ornament on a short note makes a bar run slightly long, and the click has to stretch with it.

**Lengths.** A measure's length is divided by its stretch before it's compared with the meter.

**From measures to bars.** A `Measure` can be part of a bar: BWW and ABC cut one where an ending starts mid-bar, and BWW cuts at heavy barlines. A measure is *short* if it's more than 1/16 of a quarter note under a full bar. In play order:

1. **Full or long:** beat 1 is at its start. Extra beats past the meter's count are weak. A leftover under half a beat gets no beat of its own.
2. **Short, and the tune's first measure:** a pickup. Beats count back from its end.
3. **Short, and the measures after it add up to exactly one bar** in the same meter and stretch: one bar, with one beat 1. This covers bars split at endings, and a short last bar completed by the next pass's or part's pickup.
4. **Short, first in its part or pass, and rule 3 doesn't fit:** a pickup.
5. **Any other short measure:** beat 1 at its start. The next barline resets the count.

"First measure" and "first in its part" include the first measure of each tune in an ABC set.

**What a click carries.** Its time, beat number, beats in the bar, and place in the beat: on it, 1/2, 1/3, 2/3, 1/4 or 3/4. The grid always contains every position. Which ones sound is decided as each fires, from the current settings, so changing a setting never restarts the notes.

## Playback

- `ScheduledMIDIEvent.Kind` gains a click case. Clicks live in their own list and are merged only when live playback starts. `engine.events`, `duration` and export never see them.
- The scheduler gets a separate click callback, so a click can't reach the instrument, MIDI Out or the active-note counts.
- **Whole-tune and whole-set loops** use the scheduler's own wrap, over `0..<duration`. `loopRange` stays nil in this mode, since existing tests and the lead-in check rely on that. Today they stop at the last event and restart through the main thread. That branch of `handleFinished` goes.
  - A lead-in still plays once, before the first pass only. The scheduler needs a way to play events ahead of a loop.
  - The UI clock stays at 0 through a lead-in in this mode too.
  - Any rest at the end of a tune is now kept when it loops.
- **Lead-in:** two beats of the first bar's meter, less any pickup, with clicks counting down to the first downbeat.
  - MusicXML jigs get a correct-length lead-in.
  - 6/8 slow airs and ABC jigs with `Q:1/4=` also go from two quarters to two dotted quarters. **(mine: the same rule, so the lead-in and click agree)**

## Count-in

Added after the first approval, at Brad's request.

- Off (default), 1 bar or 2 bars, counted in the first bar's meter. Two bars is 8 beats in 4/4 and 4 in 6/8.
- A pickup comes out of the last bar: 1 bar in 4/4 with a one-beat pickup is three clicks, then the tune.
- Only when playing from the very top, like the lead-in. Not mid-tune, not in a part or tune-in-set loop, and only before the first pass of a whole-tune loop.
- It plays whether or not the metronome toggle is on, so you can be counted in and then play without a click. **(mine)**
- Strong on beat 1 and weak on the rest, whatever the accent setting. A custom pattern with beats off would make a poor count. **(mine)**
- The subdivision setting applies too. With 2 bars, only the second has it. (Changed after Brad tried it: it was beats only.)
- With the E lead-in also on, both end as the tune starts: the E joins for the last two beats. The wait is the longer of the two, not the sum. **(mine)**
- App-wide and remembered, like the rest of the popover. Never exported or sent to MIDI Out.

## Click sound

- One player node per `PlaybackEngine`, connected to the main mixer.
- **One bundled click**, chosen by Brad: `Resources/Clicks/click.wav`, [MPC Metronome click](https://freesound.org/people/trader_one/sounds/684106/) by trader_one, CC0. `package_app.sh` copies it into the app, and the README credits it.
  - Changed after Brad tried it: too low, and lost under drums. The recording is mostly energy below 1 kHz, so it's raised half an octave, high-passed at 1.8 kHz and given a short ring. (First a whole octave and 2.5 kHz; he asked for half an octave less.)
  - All four sounds are made from that: strong is pitched ×1.6, medium ×1.26, weak ×1 and subdivision ×0.79. Each is quieter than the one before. (Changed after Brad tried it: the subdivision was the beat's pitch, only quieter.) **(mine: the exact pitches and levels)**
  - Any silence at the front is trimmed. It would make every click late.
- **Sound setting:** Click (the sample) or Beep (a 2.2 kHz tone generated in code, pitched the same way), app-wide.
- **All equal** makes subdivisions identical to beats as well.
- **Volume:** the instrument has its own mixer, so the main volume slider no longer changes the click.
- **Fallback:** a tick generated in code, pitched the same way, when the sample isn't there or can't be read. That covers `swift run` and tests.
- Click volume is the node's own volume. The main volume applies on top.
- It plays through the Mac with MIDI Out on.
- Pausing, stopping or restarting the audio engine (plugin swaps, exports) also stops the node. Starting a node while the engine isn't running crashes, so every restart path has to bring it back, and only once the engine is running.

## Accents

| Setting | Pattern |
|---|---|
| First beat (default) | strong, then weak |
| All equal | all weak |
| Strong-weak | 4/4: strong, weak, medium, weak. Other meters: strong, then weak. |
| Custom | per beat: off, normal (weak) or accent (strong) |

- Custom patterns are saved per number of beats, so a 2-beat and a 4-beat pattern coexist. An unset one starts as First beat.
- Tapping a beat in another mode copies that pattern into Custom, then changes the tapped beat. Medium becomes accent. **(mine)**
- A beat set to off still gets its subdivisions. **(mine)**

## Interface

**Header:** `March · Composer · 2/4`, read-only. In a set, it's beside the current tune's title. It follows the playhead, including mid-tune changes, whether or not the click is on.

**Transport row:** a `metronome` toggle after the lead-in button, with a small chevron that opens the popover. When a count-in is set, the toggle has a small 1 or 2 beside its icon, on or off, and its tooltip says so. (Added after Brad tried it: a count-in with the metronome off came from a button that looked off.)

```
Subdivision  [Beat | Halves | Triplets | Quarters]
Accents      [First beat ▾]
Beats        (●) (○) (◐) (○)
Count-in     [Off | 1 bar | 2 bars]
Click volume 🔈 ────●── 🔊
```

- The beat row shows the bar at the playhead, so it changes length with the meter.
- Each beat button has an accessibility label, such as "Beat 2, accent".
- The toggle is per tab and off in a new tab, like the drone. Everything in the popover is app-wide and remembered.
- Defaults: beat only, first beat, no count-in, volume 70%. **(mine)**

## Tests

Written first, against the grid alone:

- 2/4, 4/4, 2/2, 6/8, 9/8: beat times, beat numbers and every subdivision position.
- Pickups: opening, before a repeat, at a later part, and longer than one beat.
- Endings: first and second, starting on a barline and mid-bar. A short last bar completed by the repeat's pickup.
- Irregular bars: too short and too long. The next bar's beat 1 is right in both.
- Ornament overrun: beat 1 of the next bar matches the next measure's first note.
- Mixed meters: a set of separate files, an ABC set with different tempos (a full jig bar isn't a pickup), and a mid-tune change.

Then:

- Parsers: per-measure meters in all three formats, first meter kept, tempo unchanged.
- Loops: one click at the seam, not zero or two, for part, tune-in-set and whole-tune loops. Lead-in only on the first pass.
- Count-in: 1 and 2 bars in 4/4 and 6/8, with a pickup, with the lead-in on, with the metronome off, and not from mid-tune or in a part loop.
- Isolation: no clicks in `events`, over MIDI Out or in the export timeline.
- Click sound: accents are higher and louder, and a missing or unreadable sample falls back to a generated tick.
- Accents and settings: each pattern, custom per beat count, saved and restored.

Then listen in the app: a march with a pickup, a jig, a reel in 2/2, and a mixed set, each looped, and with a plugin and a SoundFont.

## Constraints

macOS 13+, one `PlaybackEngine` per tab, scheduler callbacks on a background thread.

## Left to the builder

Type names, whether the settings join `SoundSettings` or get their own object, how settings are read safely from the scheduler thread, the fallback tick's waveform, and exact popover spacing.
