#!/bin/bash
# Archives the App Store build for the Mac, or iPhone and iPad, and checks it:
#   scripts/app_store.sh mac|ios
# With --upload, sends that archive to App Store Connect (TestFlight) too:
#   scripts/app_store.sh mac|ios --upload
# Uploading lets Xcode make the distribution certificate and profile it needs.
# PIPEPLAYER_VERSION and PIPEPLAYER_BUILD override the project's numbers; every
# upload of a version needs a new build number.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() { echo "usage: app_store.sh mac|ios [--upload]"; exit 2; }
case "${1:-}" in
    mac) SCHEME="PipePlayer Mac" DESTINATION="generic/platform=macOS" CHECK=scripts/check_mac_store_bundle.sh ;;
    ios) SCHEME="PipePlayer iOS" DESTINATION="generic/platform=iOS" CHECK=scripts/check_ios_bundle.sh ;;
    *) usage ;;
esac
UPLOAD=
case "${2:-}" in
    "") ;;
    --upload) UPLOAD=1 ;;
    *) usage ;;
esac

OUT=".build/app-store-$1"
ARCHIVE="${OUT}/PipePlayer.xcarchive"
rm -rf "$OUT"
mkdir -p "$OUT"

xcodebuild -quiet -project iOS/PipePlayer.xcodeproj -scheme "$SCHEME" \
    -destination "$DESTINATION" -derivedDataPath ".build/store-$1" \
    -archivePath "$ARCHIVE" \
    ${PIPEPLAYER_VERSION:+MARKETING_VERSION="$PIPEPLAYER_VERSION"} \
    ${PIPEPLAYER_BUILD:+CURRENT_PROJECT_VERSION="$PIPEPLAYER_BUILD"} \
    archive
"$CHECK" "${ARCHIVE}/Products/Applications/PipePlayer.app"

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
