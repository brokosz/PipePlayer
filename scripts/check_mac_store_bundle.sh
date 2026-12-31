#!/bin/bash
# Checks a built Mac App Store PipePlayer.app: sandboxed, no Sparkle.
#   scripts/check_mac_store_bundle.sh <path to PipePlayer.app>
# UNSIGNED=1 skips what only a signed app has (CI builds without signing).
set -euo pipefail

APP="${1:?usage: check_mac_store_bundle.sh <app>}"
PLIST="${APP}/Contents/Info.plist"
EXE="${APP}/Contents/MacOS/PipePlayer"
fail() { echo "FAIL: $*"; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || true; }

[ -f "$EXE" ] || fail "no app at ${APP}"
# In the bundle, linked, or built in.
[ -z "$(find "$APP" -iname '*sparkle*')" ] || fail "Sparkle is in the app"
LINKED="$(otool -L "$EXE")"
! grep -qi sparkle <<< "$LINKED" || fail "the app links Sparkle"
[ "$(strings -a "$EXE" | grep -c 'SPUStandardUpdater' || true)" = 0 ] || fail "Sparkle is built into the app"
[ -z "$(plist SUFeedURL)$(plist SUPublicEDKey)" ] || fail "Sparkle settings in Info.plist"

[ "$(plist CFBundleIdentifier)" = "${BUNDLE_ID:-com.brokosz.pipeplayer}" ] || fail "bundle ID is '$(plist CFBundleIdentifier)'"
[ "$(plist LSMinimumSystemVersion)" = "13.0" ] || fail "minimum macOS is '$(plist LSMinimumSystemVersion)'"
[ "$(plist LSApplicationCategoryType)" = "public.app-category.music" ] || fail "no category"
[ "$(plist ITSAppUsesNonExemptEncryption)" = "false" ] || fail "no encryption answer"
[ "$(plist NSAccentColorName)" = "AccentColor" ] || fail "no accent color in Info.plist"
ASSETS="$(xcrun assetutil --info "${APP}/Contents/Resources/Assets.car" 2>/dev/null || true)"
grep -q '"AccentColor"' <<< "$ASSETS" || fail "no AccentColor in Assets.car"
[ -f "${APP}/Contents/Resources/AppIcon.icns" ] || fail "no icon"
[ -f "${APP}/Contents/Resources/PrivacyInfo.xcprivacy" ] || fail "no privacy manifest"
[ -f "${APP}/Contents/Resources/Clicks/click.wav" ] || fail "the metronome's click is missing"
# Only the CC0 SoundFont may ship.
[ "$(find "$APP" -name '*.sf2' -exec basename {} \;)" = "FreesoundGHB.sf2" ] || fail "wrong SoundFonts: $(find "$APP" -name '*.sf2')"
TYPES="$(plutil -p "$PLIST")"
for ext in bww bmw abc musicxml xml mxl pipeset pipepack; do
    grep -q "\"${ext}\"" <<< "$TYPES" || fail "no file type for .${ext}"
done
CONTAINER="iCloud.com.brokosz.pipeplayer"
[ "$(plist "NSUbiquitousContainers:${CONTAINER}:NSUbiquitousContainerName")" = "PipePlayer" ] || fail "${CONTAINER} not named in Info.plist"

if [ -z "${UNSIGNED:-}" ]; then
    codesign --verify --deep --strict "$APP" 2>&1 || fail "code signature doesn't verify"
    ENTITLEMENTS="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)"
    for key in app-sandbox files.user-selected.read-write files.bookmarks.app-scope; do
        grep -q "\"com.apple.security.${key}\":true" <<< "$ENTITLEMENTS" || fail "not entitled to ${key}"
    done
    ! grep -q 'disable-library-validation' <<< "$ENTITLEMENTS" || fail "library validation is off"

    # The iCloud library, and the profile that allows it.
    grep -q '"com.apple.developer.icloud-services":\["CloudDocuments"\]' <<< "$ENTITLEMENTS" || fail "not entitled to iCloud documents"
    for key in icloud ubiquity; do
        grep -qF "\"com.apple.developer.${key}-container-identifiers\":[\"${CONTAINER}\"]" <<< "$ENTITLEMENTS" || fail "not entitled to ${key} container ${CONTAINER}"
    done
    PROFILE="${APP}/Contents/embedded.provisionprofile"
    [ -f "$PROFILE" ] || fail "no provisioning profile"
    ALLOWED="$(security cms -D -i "$PROFILE" 2>/dev/null | plutil -extract 'Entitlements.com\.apple\.developer\.ubiquity-container-identifiers' json -o - - 2>/dev/null || true)"
    grep -qF "\"${CONTAINER}\"" <<< "$ALLOWED" || fail "the provisioning profile doesn't allow ${CONTAINER}"
fi

echo "Mac App Store bundle checks passed"
