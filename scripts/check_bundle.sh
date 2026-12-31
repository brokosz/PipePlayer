#!/bin/bash
# Checks a packaged PipePlayer.app is ready to ship with Sparkle:
#   scripts/check_bundle.sh dist/PipePlayer.app [expected-version]
# A Developer ID build must also have what the iCloud library needs; an ad-hoc
# one can't, so there only the container's name is checked.
set -euo pipefail

APP="${1:?usage: check_bundle.sh <app> [expected-version]}"
EXPECTED_VERSION="${2:-}"
FEED="https://github.com/brokosz/PipePlayer/releases/latest/download/appcast.xml"
PLIST="${APP}/Contents/Info.plist"
EXE="${APP}/Contents/MacOS/PipePlayer"

fail() { echo "FAIL: $*"; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || true; }

[ -d "${APP}/Contents/Frameworks/Sparkle.framework" ] || fail "Sparkle.framework missing from Contents/Frameworks"
otool -l "$EXE" | grep -q '@executable_path/../Frameworks' || fail "executable has no @executable_path/../Frameworks rpath"
[ "$(plist SUFeedURL)" = "$FEED" ] || fail "SUFeedURL is '$(plist SUFeedURL)', want $FEED"
[ -n "$(plist SUPublicEDKey)" ] || fail "SUPublicEDKey missing"
if [ -n "$EXPECTED_VERSION" ]; then
  [ "$(plist CFBundleVersion)" = "$EXPECTED_VERSION" ] || fail "CFBundleVersion is '$(plist CFBundleVersion)', want $EXPECTED_VERSION"
fi
[ "$(plist NSAccentColorName)" = "AccentColor" ] || fail "NSAccentColorName is '$(plist NSAccentColorName)', want AccentColor"
xcrun assetutil --info "${APP}/Contents/Resources/Assets.car" 2>/dev/null | grep -q '"AccentColor"' || fail "no AccentColor in Assets.car"
codesign --verify --deep --strict "$APP" 2>&1 || fail "code signature doesn't verify"

CONTAINER="iCloud.com.brokosz.pipeplayer"
APP_ID="Y3452Q6ZZ5.com.brokosz.pipeplayer"
[ "$(plist "NSUbiquitousContainers:${CONTAINER}:NSUbiquitousContainerName")" = "PipePlayer" ] || fail "${CONTAINER} not named in Info.plist"

SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
if grep -q '^Authority=Developer ID Application' <<< "$SIGNATURE"; then
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  # value <plist file> <key path>: a string, or an array's items as JSON.
  value() { plutil -extract "$2" raw -o - "$1" 2>/dev/null || true; }
  items() { plutil -extract "$2" json -o - "$1" 2>/dev/null || true; }

  codesign -d --entitlements - --xml "$APP" > "$TMP/entitlements.plist" 2>/dev/null || true
  [ "$(value "$TMP/entitlements.plist" 'com\.apple\.application-identifier')" = "$APP_ID" ] || fail "not entitled to application identifier ${APP_ID}"
  [ "$(value "$TMP/entitlements.plist" 'com\.apple\.developer\.team-identifier')" = "${APP_ID%%.*}" ] || fail "not entitled to team ${APP_ID%%.*}"
  [ "$(value "$TMP/entitlements.plist" 'com\.apple\.developer\.icloud-container-environment')" = "Production" ] || fail "not entitled to the Production iCloud environment"
  [ "$(items "$TMP/entitlements.plist" 'com\.apple\.developer\.icloud-services')" = '["CloudDocuments"]' ] || fail "not entitled to iCloud documents"
  for key in icloud ubiquity; do
    [ "$(items "$TMP/entitlements.plist" "com\\.apple\\.developer\\.${key}-container-identifiers")" = "[\"${CONTAINER}\"]" ] || fail "not entitled to ${key} container ${CONTAINER}"
  done

  PROFILE="${APP}/Contents/embedded.provisionprofile"
  [ -f "$PROFILE" ] || fail "no provisioning profile: macOS won't launch this app"
  security cms -D -i "$PROFILE" > "$TMP/profile.plist" 2>/dev/null || fail "can't read the provisioning profile"
  # Only a Developer ID profile covers every Mac.
  [ "$(value "$TMP/profile.plist" ProvisionsAllDevices)" = "true" ] || fail "not a Developer ID provisioning profile"
  [ "$(value "$TMP/profile.plist" 'Entitlements.com\.apple\.application-identifier')" = "$APP_ID" ] || fail "the provisioning profile is for another app"
  for key in icloud ubiquity; do
    # As XML: macOS 15's plutil may give no JSON from a file with dates and data in it.
    ALLOWED="$(plutil -extract "Entitlements.com\\.apple\\.developer\\.${key}-container-identifiers" xml1 -o - "$TMP/profile.plist" 2>&1 || true)"
    grep -qF "<string>${CONTAINER}</string>" <<< "$ALLOWED" || fail "the provisioning profile doesn't allow ${key} container ${CONTAINER}, only: ${ALLOWED}"
  done
  # ISO dates sort as text.
  [[ "$(value "$TMP/profile.plist" ExpirationDate)" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || fail "the provisioning profile has expired"
  # A profile names the certificates it works with; a renewed one needs a new profile.
  codesign -d --extract-certificates="$TMP/cert" "$APP" 2>/dev/null
  LEAF="$(base64 < "$TMP/cert0" | tr -d '\n')"
  FOUND=
  for ((i = 0; i < $(value "$TMP/profile.plist" DeveloperCertificates); i++)); do
    [ "$(value "$TMP/profile.plist" "DeveloperCertificates.$i" | tr -d '[:space:]')" != "$LEAF" ] || FOUND=1
  done
  [ -n "$FOUND" ] || fail "the provisioning profile isn't for the certificate that signed the app"
fi

echo "bundle checks passed"
