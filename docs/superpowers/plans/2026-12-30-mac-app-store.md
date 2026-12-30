# Mac App Store Variant Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** a sandboxed, Sparkle-free Mac app ready to upload to App Store Connect.

**Spec:** `docs/superpowers/specs/2026-12-30-mac-app-store-design.md`

## Global Constraints

- macOS 13+, iOS 18+; must compile on Xcode 16.4 (macos-15).
- `swift test --no-parallel` passes; `./package_app.sh` output is unchanged.
- No push, PR, upload, certificate or App Store Connect change.

## Review Focus

- A `.pipeset` made by the GitHub app: tunes beside it are blocked, not missing.
- Folder access declined: no repeated panels, and the set stays usable.
- A tune renamed between launches still reopens.
- Settings brought in from the GitHub app name unreadable SoundFonts and tunes.
- Unsandboxed behaviour is identical, including plain bookmarks.

## Tasks

- [x] **1. Split out Sparkle.** `PipePlayer` becomes a library (product
  `PipePlayerMac`); `Sources/PipePlayerDirect` holds `Updater.swift` and
  `main.swift` (executable product `PipePlayer`). `UpdateControls` is the
  library's open base class; `PipePlayerApp.makeUpdates` and
  `showsTipLink` configure it. Test: without update controls there are none.
- [x] **2. `FilePermissions`** in Core: `bookmark(for:)`, `resolve(_:)`,
  `remember(_:)`, `unlock(_:) -> Bool`, `unlockFolder(_:)`, with sandbox and
  readability injected. Used by `RecentTunes` and `ContentView`.
- [x] **3. Sets.** `AppState.blockedFiles`, `allowAccess()`, rename and conflict
  copies ask for the folder. Allow Access button in `SetListView`.
- [x] **4. SoundFonts.** Unreadable counts as missing; one of the same name in
  the app's own folder is used instead.
- [x] **5. Target.** `PipePlayer Mac` scheme, `iOS/MacApp/`,
  `scripts/check_mac_store_bundle.sh`, `scripts/mac_app_store.sh`, CI build.
- [x] **6. Hand checks,** sandboxed under a scratch bundle ID: open, relaunch,
  sets, SoundFonts, plugins, MIDI, export, Finder reveal, tune info edits.
- [x] **7. Docs:** `ROADMAP.md`, `DEVELOPMENT.md`.
