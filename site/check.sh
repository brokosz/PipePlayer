#!/bin/bash
# Sanity checks for the site, run locally and before every Pages deploy.
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "FAIL: $*"; exit 1; }

for f in index.html style.css main.js guide.html guide.css; do
  [ -f "$f" ] || fail "missing $f"
done

# Every relative src/href/data-audio in each page points at a real file.
for page in index.html guide.html; do
  grep -oE '(src|href|data-audio)="[^"#]+"' "$page" | sed -E 's/^[^"]*"//; s/"$//' | while read -r ref; do
    case "$ref" in
      http*|mailto:*|//*) continue ;;
    esac
    [ -e "$ref" ] || fail "$page references missing file: $ref"
  done
done

# Every in-page link in the guide lands on a section.
grep -oE 'href="#[^"]+"' guide.html | sed -E 's/href="#//; s/"$//' | sort -u | while read -r id; do
  grep -q "id=\"$id\"" guide.html || fail "guide.html links to missing section: #$id"
done
grep -q 'href="guide.html"' index.html || fail "index.html doesn't link to the guide"

# Downloads always get the latest release: the button downloads the zip
# directly, other links go to the latest release page.
DIRECT='https://github.com/brokosz/PipePlayer/releases/latest/download/PipePlayer.zip'
PAGE='https://github.com/brokosz/PipePlayer/releases/latest'
releases=$(grep -oE 'https://github\.com/brokosz/PipePlayer/releases[^"]*' index.html || true)
[ "$(echo "$releases" | grep -c . || true)" -ge 2 ] || fail "expected at least two release links"
bad=$(echo "$releases" | grep -vxF -e "$DIRECT" -e "$PAGE" || true)
[ -z "$bad" ] || fail "release link not pointing at the latest release: $(echo "$bad" | head -1)"
grep -q "class=\"btn\" href=\"$DIRECT\"" index.html || fail "Download button doesn't download the zip directly"

grep -q 'prefers-reduced-motion' style.css || fail "style.css doesn't handle prefers-reduced-motion"
grep -q 'Outfit' style.css || fail "style.css doesn't use Outfit"
grep -q 'Check for Updates' index.html || fail "index.html doesn't mention updates"
grep -q 'no network access' index.html && fail "index.html says no network access, but the app checks for updates"
grep -q 'macOS 13+' index.html || fail "index.html doesn't say macOS 13+"
# The release build is arm64 only.
grep -q 'Apple Silicon' index.html || fail "index.html doesn't say Apple Silicon"
# Clips are normalized and trimmed; don't claim otherwise.
grep -qi 'touched up' index.html && fail "index.html claims the clips are untouched"
# The release ships no SoundFonts, so don't promise bundled pipe sounds.
grep -qi 'bundled pipe' index.html && fail "index.html promises bundled pipe sounds the release doesn't ship"
for ext in .bww .bmw .abc .musicxml .mxl; do
  grep -qF "$ext" index.html || fail "index.html doesn't mention $ext"
done

[ "$(grep -c 'data-audio=' index.html)" -ge 4 ] || fail "expected the hero button plus three clips"

echo "site checks passed"
