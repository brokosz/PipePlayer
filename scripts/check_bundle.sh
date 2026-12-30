#!/bin/bash
# Checks a packaged PipePlayer.app is ready to ship with Sparkle:
#   scripts/check_bundle.sh dist/PipePlayer.app [expected-version]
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

echo "bundle checks passed"
