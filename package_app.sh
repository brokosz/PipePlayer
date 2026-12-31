#!/bin/bash
# Builds a release binary and wraps it into a proper double-clickable
# PipePlayer.app bundle in dist/ — re-run this any time after code changes
# to refresh the app. No Xcode required; just Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="PipePlayer"
# Overridable only for testing updates without touching the real app's settings.
BUNDLE_ID="${PIPEPLAYER_BUNDLE_ID:-com.brokosz.pipeplayer}"
# Overridable so the release workflow can stamp the actual tag version
# (e.g. PIPEPLAYER_VERSION=1.2.0 ./package_app.sh). Locally it defaults to
# the newest tag, so a dev build doesn't look years behind to Sparkle.
DEFAULT_VERSION="$( (git describe --tags --abbrev=0 2>/dev/null || true) | sed 's/^v//')"
VERSION="${PIPEPLAYER_VERSION:-${DEFAULT_VERSION:-1.0}}"
# Sparkle: where updates are announced, and the public half of the EdDSA
# key every update must be signed with (private half: Brad's Keychain and
# the SPARKLE_ED_PRIVATE_KEY secret).
SPARKLE_FEED_URL="${PIPEPLAYER_FEED_URL:-https://github.com/brokosz/PipePlayer/releases/latest/download/appcast.xml}"
SPARKLE_PUBLIC_KEY="67Eke9Tf7hvXUekuLdY7vIE4LzMiYLXJyTEssxfk+jM="
# Code signing identity. "-" (the default) is ad-hoc, fine for local builds;
# the release workflow passes the Developer ID Application identity, e.g.
# PIPEPLAYER_SIGN_IDENTITY="Developer ID Application: BRADLEY ALAN ROKOSZ (Y3452Q6ZZ5)".
SIGN_IDENTITY="${PIPEPLAYER_SIGN_IDENTITY:--}"
# Developer ID provisioning profile, embedded in the app: it's what allows the
# iCloud library. Without one the app is signed without iCloud, since macOS
# won't launch an app that claims it with no profile.
PROFILE="${PIPEPLAYER_PROFILE:-}"
if [ -n "${PROFILE}" ]; then
    [ "${SIGN_IDENTITY}" != "-" ] || { echo "PIPEPLAYER_PROFILE needs PIPEPLAYER_SIGN_IDENTITY: an ad-hoc app with a profile won't launch"; exit 1; }
    PROFILE_APP_ID="$(security cms -D -i "${PROFILE}" 2>/dev/null \
        | plutil -extract 'Entitlements.com\.apple\.application-identifier' raw -o - - 2>/dev/null || true)"
    [ "${PROFILE_APP_ID#*.}" = "${BUNDLE_ID}" ] || { echo "PIPEPLAYER_PROFILE is for '${PROFILE_APP_ID}', not ${BUNDLE_ID}"; exit 1; }
fi

swift build -c release

# Assembled and signed in a scratch directory outside this repo, not
# directly in dist/ -- if the repo lives under an iCloud-synced folder
# (e.g. ~/Documents), the file-provider daemon can re-tag large files
# (the bundled .sf2s are tens of MB) with sync-tracking xattrs faster than
# they can be stripped, racing codesign and making it fail with "resource
# fork, Finder information, or similar detritus not allowed" -- every
# retry in the synced folder hit the same race, but signing in /tmp
# (never synced) avoided it outright. Only the final signed .app is
# copied into dist/, once, at the end.
BUILD_ROOT="$(mktemp -d)"
trap 'rm -rf "${BUILD_ROOT}"' EXIT
DIST_APP="${BUILD_ROOT}/${APP_NAME}.app"
mkdir -p "${DIST_APP}/Contents/MacOS"
mkdir -p "${DIST_APP}/Contents/Resources"
mkdir -p "${DIST_APP}/Contents/Frameworks"
# ditto keeps the framework's internal symlinks intact.
ditto "$(swift build -c release --show-bin-path)/Sparkle.framework" "${DIST_APP}/Contents/Frameworks/Sparkle.framework"

cp ".build/release/${APP_NAME}" "${DIST_APP}/Contents/MacOS/${APP_NAME}"
# SwiftPM records the SDK as the deployment target (13.0), whatever SDK it
# actually built against. macOS picks an app's look from that number, so
# the app got the pre-Liquid Glass look even on macOS 26+. Stamp the real
# SDK; the minimum stays 13.0. (Before signing, which covers the binary.)
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
vtool -set-build-version macos 13.0 "${SDK_VERSION}" -replace \
    -output "${DIST_APP}/Contents/MacOS/${APP_NAME}" "${DIST_APP}/Contents/MacOS/${APP_NAME}"

if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "${DIST_APP}/Contents/Resources/AppIcon.icns"
fi

# The green the iPhone and iPad app uses, as the app's accent color. Someone
# who picked their own accent in System Settings keeps theirs. (In dark mode
# it's deeper than on iOS: the Mac puts white text on it.)
xcrun actool Resources/Assets.xcassets --compile "${DIST_APP}/Contents/Resources" \
    --platform macosx --minimum-deployment-target 13.0 --accent-color AccentColor \
    --output-partial-info-plist "${BUILD_ROOT}/accent.plist" > /dev/null

# Bundled soundfonts. FreesoundGHB.sf2 (CC0, the default sound) is in git;
# others (PipeDrones.sf2 etc. from non-redistributable samples) live only on
# disk (see .gitignore). Copies every .sf2 found so adding another later
# doesn't require touching this script.
if [ -d "Resources/SoundFonts" ]; then
    shopt -s nullglob
    for sf2 in Resources/SoundFonts/*.sf2; do
        cp "$sf2" "${DIST_APP}/Contents/Resources/$(basename "$sf2")"
    done
    shopt -u nullglob
fi

# The metronome's click (CC0; see README Credits). Without it the app makes
# its own tick (ClickSamples).
if [ -f "Resources/Clicks/click.wav" ]; then
    mkdir -p "${DIST_APP}/Contents/Resources/Clicks"
    cp "Resources/Clicks/click.wav" "${DIST_APP}/Contents/Resources/Clicks/click.wav"
fi

cat > "${DIST_APP}/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleSignature</key>
    <string>????</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>NSAccentColorName</key>
    <string>AccentColor</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>SUFeedURL</key>
    <string>${SPARKLE_FEED_URL}</string>
    <key>SUPublicEDKey</key>
    <string>${SPARKLE_PUBLIC_KEY}</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>NSUbiquitousContainers</key>
    <dict>
        <key>iCloud.com.brokosz.pipeplayer</key>
        <dict>
            <key>NSUbiquitousContainerIsDocumentScopePublic</key>
            <true/>
            <key>NSUbiquitousContainerName</key>
            <string>PipePlayer</string>
            <key>NSUbiquitousContainerSupportedFolderLevels</key>
            <string>Any</string>
        </dict>
    </dict>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Bagpipe Tune File</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.brokosz.pipeplayer.bww</string>
                <string>com.brokosz.pipeplayer.bmw</string>
                <string>com.brokosz.pipeplayer.abc</string>
                <string>com.brokosz.pipeplayer.musicxml</string>
                <string>com.brokosz.pipeplayer.mxl</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>PipePlayer Set</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.brokosz.pipeplayer.pipeset</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>PipePlayer Set Package</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.brokosz.pipeplayer.pipepack</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.brokosz.pipeplayer.pipeset</string>
            <key>UTTypeDescription</key>
            <string>PipePlayer Set</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.json</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>pipeset</string></array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.brokosz.pipeplayer.pipepack</string>
            <key>UTTypeDescription</key>
            <string>PipePlayer Set Package</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.data</string><string>public.archive</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>pipepack</string></array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.brokosz.pipeplayer.bww</string>
            <key>UTTypeDescription</key>
            <string>Bagpipe Music Writer Tune</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.plain-text</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>bww</string></array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.brokosz.pipeplayer.bmw</string>
            <key>UTTypeDescription</key>
            <string>Bagpipe Musicworks Tune</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.plain-text</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>bmw</string></array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.brokosz.pipeplayer.abc</string>
            <key>UTTypeDescription</key>
            <string>ABC Notation Tune</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.plain-text</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>abc</string></array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.brokosz.pipeplayer.musicxml</string>
            <key>UTTypeDescription</key>
            <string>MusicXML Tune</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.xml</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>musicxml</string>
                    <string>xml</string>
                </array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.brokosz.pipeplayer.mxl</string>
            <key>UTTypeDescription</key>
            <string>Compressed MusicXML Tune</string>
            <key>UTTypeConformsTo</key>
            <array><string>public.data</string></array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array><string>mxl</string></array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
PLIST

if [ -n "${PROFILE}" ]; then
    cp "${PROFILE}" "${DIST_APP}/Contents/embedded.provisionprofile"
fi

# Downloaded resources (e.g. an icon dragged in from Downloads) can carry
# FinderInfo/resource-fork xattrs that make codesign refuse to sign — strip
# them from the assembled bundle before signing rather than assuming the
# source file in Resources/ is always already clean.
xattr -cr "${DIST_APP}"

if [ "${SIGN_IDENTITY}" = "-" ]; then
    # Ad-hoc sign so a locally-built app runs at all.
    codesign --force --deep --sign - "${DIST_APP}"
else
    # Developer ID: sign inside-out (--deep is unreliable for nested code),
    # hardened runtime and a secure timestamp on everything, as notarization
    # requires. Sparkle's nested helpers per Sparkle's own signing docs.
    SPARKLE="${DIST_APP}/Contents/Frameworks/Sparkle.framework"
    sign() { codesign --force --timestamp --options runtime --sign "${SIGN_IDENTITY}" "$@"; }
    sign "${SPARKLE}/Versions/B/XPCServices/Installer.xpc"
    sign --preserve-metadata=entitlements "${SPARKLE}/Versions/B/XPCServices/Downloader.xpc"
    sign "${SPARKLE}/Versions/B/Autoupdate"
    sign "${SPARKLE}/Versions/B/Updater.app"
    sign "${SPARKLE}"
    ENTITLEMENTS="${BUILD_ROOT}/PipePlayer.entitlements"
    cp "Resources/PipePlayer.entitlements" "${ENTITLEMENTS}"
    if [ -z "${PROFILE}" ]; then
        echo "No PIPEPLAYER_PROFILE: signing without iCloud"
        for key in com.apple.application-identifier com.apple.developer.team-identifier \
            com.apple.developer.icloud-container-environment com.apple.developer.icloud-container-identifiers \
            com.apple.developer.icloud-services com.apple.developer.ubiquity-container-identifiers; do
            /usr/libexec/PlistBuddy -c "Delete :${key}" "${ENTITLEMENTS}"
        done
    fi
    sign --entitlements "${ENTITLEMENTS}" "${DIST_APP}"
fi
codesign --verify --deep --strict "${DIST_APP}"

FINAL_DIST_APP="dist/${APP_NAME}.app"
rm -rf "dist"
mkdir -p "dist"
cp -R "${DIST_APP}" "${FINAL_DIST_APP}"

echo "Built ${FINAL_DIST_APP}"
