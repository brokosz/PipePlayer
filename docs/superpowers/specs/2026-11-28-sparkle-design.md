# Sparkle updates — design

## Intent

People who install PipePlayer should get new releases from inside the app: it checks, shows what's new, and installs. Today every update means visiting GitHub, unzipping, dragging to Applications, and clearing the unidentified-developer warning again. That's friction for the band and worse for strangers who found the site.

## Goals

- "Check for Updates…" in the PipePlayer menu; Sparkle's standard automatic checks (it asks on second launch).
- Every tagged release publishes an update that existing installs (with Sparkle) pick up, with no manual step beyond tagging.
- Updates are trusted only if signed with Brad's EdDSA key.

## Non-goals

- Developer ID signing and notarization. Planned for later, when Brad has the cert; Sparkle accepts the switch as long as the EdDSA key signs the update.
- Delta updates, beta channels, sandboxing / XPC installer services.

## Anti-goals

- A release that existing installs can't verify, or a feed that points at a zip it doesn't describe — an update that fails or, worse, installs something unsigned.
- The private key anywhere in the repo or build logs.

## Constraints

- App is built by `package_app.sh` with SwiftPM (no Xcode project), ad-hoc signed, arm64, macOS 13+.
- Release workflow (`.github/workflows/release.yml`) builds on a version tag and attaches `PipePlayer-<version>.zip`.
- 1.6.1 has no Sparkle, so users download the first Sparkle release by hand once.

## Approaches

1. **Sparkle 2 via SwiftPM, feed published by the release workflow** — picked. Standard, maintained, EdDSA-signed updates; fits the existing tag-driven release.
2. Hand-rolled "new version available" check against the GitHub API — rejected: still leaves the manual install and Gatekeeper dance, which is the whole problem.
3. Mac App Store / Homebrew cask — rejected: App Store needs sandboxing and review; Homebrew reaches only people who use it.

## Design

- **Dependency:** Sparkle 2.10.1 as a SwiftPM package dependency. The executable gets an rpath to `@executable_path/../Frameworks`; `package_app.sh` copies `Sparkle.framework` into `Contents/Frameworks` before signing.
- **App:** an `SPUStandardUpdaterController` started at launch; "Check for Updates…" under the app menu, disabled while a check is running.
- **Info.plist:** `SUFeedURL`, `SUPublicEDKey`, `SUEnableAutomaticChecks` left unset (Sparkle asks).
- **Key:** generated with Sparkle's `generate_keys` on Brad's Mac (private key stays in his login Keychain). Brad exports it and stores it as the GitHub secret `SPARKLE_ED_PRIVATE_KEY` himself.
- **Feed (Claude's call):** `appcast.xml` is attached to each GitHub release and the app reads `https://github.com/brokosz/PipePlayer/releases/latest/download/appcast.xml`. This replaces the earlier idea of hosting it on the Pages site: no commit back to main from CI, no second workflow to trigger, and the feed always sits next to the zip it describes. The feed holds only the newest release, which is all Sparkle needs.
- **Release notes (Claude's call):** written in the annotated tag's message. The workflow uses that text for both the GitHub release body and the appcast's update notes, so notes stop being a manual edit after the build.
- **Workflow:** after zipping, sign the zip with `sign_update` using the secret, write `appcast.xml` (version, short version, minimum system 13.0, length, EdDSA signature, notes), attach both. Fail the release if the secret is missing.
- **Site and README:** mention that the app updates itself from this release on.

## Left to the builder

Exact appcast XML layout, how notes are formatted for Sparkle (plain text vs HTML), and which Sparkle tool flags read the key from the secret.
