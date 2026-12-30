#!/bin/bash
# Checks a built iOS PipePlayer.app has what it needs and nothing it shouldn't:
#   scripts/check_ios_bundle.sh <path to PipePlayer.app>
set -euo pipefail

APP="${1:?usage: check_ios_bundle.sh <app>}"
fail() { echo "FAIL: $*"; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "${APP}/Info.plist" 2>/dev/null || true; }

[ "$(plist CFBundleIdentifier)" = "com.brokosz.pipeplayer" ] || fail "bundle ID is '$(plist CFBundleIdentifier)'"
[ "$(plist MinimumOSVersion)" = "18.0" ] || fail "minimum iOS is '$(plist MinimumOSVersion)'"
plist UIBackgroundModes | grep -q audio || fail "no background audio"
/usr/libexec/PlistBuddy -c "Print :UILaunchScreen" "${APP}/Info.plist" >/dev/null 2>&1 || fail "no launch screen"
[ -z "$(plist UIRequiresFullScreen)" ] || fail "UIRequiresFullScreen is set"
[ "$(plist UISupportedInterfaceOrientations~ipad | grep -c UIInterfaceOrientation)" = 4 ] || fail "iPad needs all four orientations"
for ext in bww bmw abc musicxml xml mxl pipeset pipepack; do
    plutil -p "${APP}/Info.plist" | grep -q "\"${ext}\"" || fail "no file type for .${ext}"
done
# Only the CC0 SoundFont may ship.
[ "$(find "$APP" -name '*.sf2' -exec basename {} \;)" = "FreesoundGHB.sf2" ] || fail "wrong SoundFonts: $(find "$APP" -name '*.sf2')"
[ -f "${APP}/Clicks/click.wav" ] || fail "the metronome's click is missing"
[ -f "${APP}/PrivacyInfo.xcprivacy" ] || fail "no privacy manifest"
[ -z "$(find "$APP" -iname '*sparkle*')" ] || fail "Sparkle is in the app"

echo "iOS bundle checks passed"
