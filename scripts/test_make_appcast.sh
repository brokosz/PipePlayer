#!/bin/bash
# Tests scripts/make_appcast.sh: run from anywhere.
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "FAIL: $*"; exit 1; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

URL="https://github.com/brokosz/PipePlayer/releases/download/v9.9.9/PipePlayer-9.9.9.zip"
SIG='sparkle:edSignature="c2lnbmF0dXJl==" length="12345"'
printf '%s\n' '## Fixed' '' '- `code` and a & b, <x>, even ]]> in the middle' > "$T/notes.md"

./make_appcast.sh 9.9.9 "$URL" "$T/notes.md" "$SIG" > "$T/appcast.xml" || fail "make_appcast.sh failed"
xmllint --noout "$T/appcast.xml" || fail "feed isn't well-formed XML"

x() { xmllint --xpath "$1" "$T/appcast.xml" 2>/dev/null; }
NS='/*[local-name()="rss"]/channel/item'
[ "$(x "string($NS/*[local-name()='version'])")" = "9.9.9" ] || fail "sparkle:version"
[ "$(x "string($NS/*[local-name()='shortVersionString'])")" = "9.9.9" ] || fail "sparkle:shortVersionString"
[ "$(x "string($NS/*[local-name()='minimumSystemVersion'])")" = "13.0" ] || fail "sparkle:minimumSystemVersion"
[ "$(x "string($NS/enclosure/@url)")" = "$URL" ] || fail "enclosure url"
[ "$(x "string($NS/enclosure/@*[local-name()='edSignature'])")" = "c2lnbmF0dXJl==" ] || fail "enclosure edSignature"
[ "$(x "string($NS/enclosure/@length)")" = "12345" ] || fail "enclosure length"
[ "$(x "string($NS/enclosure/@type)")" = "application/octet-stream" ] || fail "enclosure type"
[ "$(x "string($NS/description/@*[local-name()='format'])")" = "markdown" ] || fail "description format"
[ "$(x "string($NS/description)")" = "$(<"$T/notes.md")" ] || fail "description doesn't round-trip the notes"

: > "$T/empty.md"
if ./make_appcast.sh 9.9.9 "$URL" "$T/empty.md" "$SIG" > /dev/null 2>&1; then
  fail "empty notes were accepted"
fi

echo "appcast tests passed"
