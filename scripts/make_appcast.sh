#!/bin/bash
# Writes PipePlayer's Sparkle appcast (one item, the release being built)
# to stdout:
#   scripts/make_appcast.sh <version> <zip-url> <notes-file> <sign-update-output>
# <sign-update-output> is what Sparkle's sign_update prints for the zip,
# e.g. sparkle:edSignature="…" length="…", and goes into <enclosure> as-is.
set -euo pipefail

VERSION="${1:?version}"
ZIP_URL="${2:?zip url}"
NOTES_FILE="${3:?notes file}"
SIGNATURE="${4:?sign_update output}"

NOTES="$(<"$NOTES_FILE")"
if [ -z "${NOTES//[[:space:]]/}" ]; then
  echo "make_appcast.sh: release notes are empty" >&2
  exit 1
fi
# CDATA can't contain "]]>", so split any occurrence across two sections.
NOTES="${NOTES//]]>/]]]]><![CDATA[>}"
PUB_DATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"

printf '%s\n' \
  '<?xml version="1.0" encoding="utf-8"?>' \
  '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">' \
  '  <channel>' \
  '    <title>PipePlayer</title>' \
  '    <link>https://brokosz.github.io/PipePlayer/</link>' \
  '    <item>' \
  "      <title>Version ${VERSION}</title>" \
  "      <pubDate>${PUB_DATE}</pubDate>" \
  "      <sparkle:version>${VERSION}</sparkle:version>" \
  "      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>" \
  '      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>' \
  "      <description sparkle:format=\"markdown\"><![CDATA[${NOTES}]]></description>" \
  "      <enclosure url=\"${ZIP_URL}\" ${SIGNATURE} type=\"application/octet-stream\"/>" \
  '    </item>' \
  '  </channel>' \
  '</rss>'
