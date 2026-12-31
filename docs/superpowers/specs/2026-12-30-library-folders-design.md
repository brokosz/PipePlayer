# Mac library, and folders everywhere: design

**Why:** keep tunes and sets in order once and see the same library on Mac,
iPhone and iPad. Brad asked for a library view on the Mac and folders on every
version, and chose to share the phone's iCloud library (2026-12-30). Points
marked **(mine)** are the author's calls, open to change.

## Today

- The library is the app's iCloud Drive folder, `PipePlayer`. iPhone and iPad
  read its subfolders but show one flat list, and can't make or fill folders.
- The Mac has no library. It opens files wherever they are, one per tab.

## Approaches

Where the Mac's library is:

- **The phone's iCloud folder (Brad's pick).** One library everywhere. Tunes
  kept elsewhere join when they're added, as copies.
- **Folders already on the Mac.** No copying, but the phone can't see them and
  there would be two libraries.

How it looks on the Mac:

- **A pane in the player (Brad's pick).** On the left, one column, and it
  collapses, as on the iPad. The window widens for it, so the player keeps its
  size. The folder tree can't be seen all at once.
- **A window of its own.** Built first. One library serves every tab, but it's
  another window to look after.

## Folders, on every version

- Folders are real folders, nested as deep as you like. Finder and Files show
  the same ones.
- New, rename, move and delete, for folders, tunes and sets. Tunes are
  listed by the title written in them, and renaming one changes that and not
  its file's name **(Brad's pick)**. A tune with no title, or an ABC file of
  several, goes by its file's name.
- Folders sort first, then tunes and sets by name. An empty folder shows.
- Search looks through every folder and says which one each result is in.
- New sets and added files go into the folder you're looking at. A file whose
  exact contents are already in the library opens that one, as now. **(mine)**
- A name that's taken gets a number when moving or adding. Renaming to a taken
  name is refused with a message. A folder can't go inside itself.
- Deleting a folder asks first, says how many tunes and sets go with it, and
  that they go from every device.
- Moving or renaming something that's open keeps it open and playing. Its
  remembered tempo, mutes and harmonies go with it.
- Sets in the library are packs, so moving their tunes doesn't break them. A
  loose `.pipeset` put there by hand is made into a pack before it's moved.

## iPhone and iPad

- The library opens on its top folder: Recent, then folders, then tunes and
  sets. Tapping a folder goes into it, with a back button. The iPad and Duo
  sidebar does the same.
- + gains New Folder. Rename, Move to… and Delete are in the touch-and-hold
  menu. Swipe still deletes.
- The picker for a set's tunes goes through folders the same way, and keeps
  what's chosen, in order, while you move around.

## Mac

```
┌ [sidebar]        Highland Cathedral                ┐
│ ‹ Library      [+] │ Highland Cathedral     Open…  │
│ [ Search         ] │ March · 4/4 · Composer        │
│ Folders            │ ───────────────────────────── │
│ ▸ Grade 4        6 │ Part 1   Part 2   Part 3      │
│ Tunes and Sets     │                               │
│ ♪ Highland Cath…   │                               │
│ ≡ MSR              │      ⏮   ▶   ⏭                │
└────────────────────┴───────────────────────────────┘
```

- The sidebar button, View → Show Library, or ⇧⌘L. Every tab shows it alike:
  open or closed, in the same folder. Hidden at first, then as it was left.
  iCloud is left alone until it's first shown.
- Double-click or Return opens a tune in the current tab, in place of what's
  there. A tab that already has it comes forward instead. An untitled set with
  tunes in it is never replaced: the tune gets a new tab. Right-click has Open
  in New Tab.
- A replaced tune's tempo, mutes and harmonies are remembered for when it's
  opened from the library again, as on the iPad. **(mine)**
- Drag tunes, sets or whole folders in from Finder to copy them in. A dropped
  folder keeps its layout and merges with one of the same name. The originals
  aren't touched.
- Drag onto a folder to move, or onto the back button to move up. Drag a tune onto a set in the player to add
  it, as from Finder.
- Right-click: Open, Open in New Tab, Rename, Move to…, Show in Finder, Delete. Delete goes to
  the Trash. **(mine)**
- File → Add to Library copies in the open tune or set. A set goes in as a pack
  with its tunes. **(mine)**
- Opening files from anywhere else works as it does now and copies nothing.
- With iCloud Drive off, the pane says so and how to turn it on. There's no
  second, Mac-only library. **(mine)**

## iCloud on the Mac

Both Mac builds need the iCloud container entitlement: without it the folder
isn't there for someone who has never used the phone app, and changes from
other devices can't be watched for.

- **Mac App Store build:** the entitlement goes in the Xcode target, and Xcode
  manages the profile.
- **GitHub build:** a Developer ID provisioning profile, embedded by
  `package_app.sh` and held as the `DEVELOPER_ID_PROFILE` secret for releases.

Proved on macOS 27.3 (2026-12-30): both builds read and write the folder, and
1.11.0 updates through Sparkle to a build with the profile.

An unsandboxed build that names the container in its `Info.plist` gets the real
folder even without a profile. So "no profile" doesn't mean "no library", and a
development build could change real tunes: development and test copies use a
folder of their own unless told otherwise.

## Code

- `Library`, `LibraryFolder`, `Importer` and `TuneMemory`'s path handling move
  from `PipePlayerMobile` to `PipePlayerCore`. Folder rules live there, free of
  UI, and are tested against ordinary folders.
- Writes go through `FileAccess`, so iCloud and the other devices see them.
- macOS 13 and iOS 18 stay the minimums. CI stays on Xcode 16.4.

## Not included

Tags, smart folders, sorting other than by name, sharing with other people,
moving existing Mac tunes in automatically, and any change to 1.12.0.

## Left to the builder

How the Mac list is built, how the library notices changes, and the wording of
messages.
