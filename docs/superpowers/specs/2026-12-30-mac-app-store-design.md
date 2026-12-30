# Mac App Store variant: design

**Why:** put the Mac app on TestFlight, then the App Store, beside the
GitHub/Sparkle build, which keeps working as it does. Brad approved this on
2026-12-30.

## Approaches

- **Xcode target (picked).** A Mac app target in `iOS/PipePlayer.xcodeproj`.
  Xcode manages signing, profiles and upload, as it does for iOS.
- **Packaging script.** Like `package_app.sh`, but needs its own distribution
  and installer certificates and profile, made and renewed by hand.
- **Separate bundle ID.** Keeps the builds apart, but needs its own App Store
  record. Brad chose one record for macOS and iOS, so both use
  `com.brokosz.pipeplayer`.

## Decisions

- **Sparkle** is linked only by the GitHub executable. The rest of the Mac app
  is a library, still a module called `PipePlayer` (tests import it, and macOS
  saves window state under its type names). The store app shows no update menu
  or setting, and no Ko-fi link.
- **Entitlements:** App Sandbox, user-selected files read/write, app-scoped
  bookmarks. Nothing else unless testing shows a need.
- **Files:** sandboxed, bookmarks are security-scoped. Files and folders the
  user chose are remembered in the app's own settings. `.pipeset` files don't
  change.
- **Sets:** opening a set whose tunes can't be read asks once for their folder.
  If declined, the rows say so and the set shows an Allow Access button. It
  never asks while tabs are being restored. Renaming a set, or saving a second
  copy after a conflict, needs its folder too.
- **SoundFonts:** `~/Library/SoundFonts` inside the sandbox container. The
  Choose panel starts at the real folder.
- **Sandbox behaviour is decided when running,** not when compiling, so both
  apps share the code and it's a no-op in the GitHub build.

## Not included

Moving settings between the builds, an iCloud container, uploading, and
changing certificates or App Store Connect.

## Known risk

Without an existing container, macOS moves the GitHub app's settings into the
sandbox on the store app's first launch, and the GitHub copy starts afresh.
