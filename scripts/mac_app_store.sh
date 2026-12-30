#!/bin/bash
# Archives the Mac App Store build and checks it:
#   scripts/mac_app_store.sh
# With --upload, sends that archive to App Store Connect (TestFlight) too:
#   scripts/mac_app_store.sh --upload
# Uploading lets Xcode make the distribution certificate and profile it needs.
# PIPEPLAYER_VERSION and PIPEPLAYER_BUILD override the project's numbers; every
# upload of a version needs a new build number.
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD=
case "${1:-}" in
    "") ;;
    --upload) UPLOAD=1 ;;
    *) echo "usage: mac_app_store.sh [--upload]"; exit 2 ;;
esac

OUT=".build/mac-app-store"
ARCHIVE="${OUT}/PipePlayer.xcarchive"
rm -rf "$OUT"
mkdir -p "$OUT"

xcodebuild -quiet -project iOS/PipePlayer.xcodeproj -scheme "PipePlayer Mac" \
    -destination "generic/platform=macOS" -derivedDataPath .build/mac-store \
    -archivePath "$ARCHIVE" \
    ${PIPEPLAYER_VERSION:+MARKETING_VERSION="$PIPEPLAYER_VERSION"} \
    ${PIPEPLAYER_BUILD:+CURRENT_PROJECT_VERSION="$PIPEPLAYER_BUILD"} \
    archive
scripts/check_mac_store_bundle.sh "${ARCHIVE}/Products/Applications/PipePlayer.app"

if [ -z "$UPLOAD" ]; then
    echo "Archived ${ARCHIVE}; nothing uploaded"
    exit 0
fi

cat > "${OUT}/ExportOptions.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>destination</key>
    <string>upload</string>
    <key>teamID</key>
    <string>Y3452Q6ZZ5</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>manageAppVersionAndBuildNumber</key>
    <false/>
</dict>
</plist>
PLIST
# The system's own rsync: Homebrew's breaks the export.
PATH=/usr/bin:/bin:/usr/sbin:/sbin xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" -exportPath "${OUT}/export" \
    -exportOptionsPlist "${OUT}/ExportOptions.plist" -allowProvisioningUpdates
