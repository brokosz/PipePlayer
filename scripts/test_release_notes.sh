#!/bin/bash
# Tests scripts/release_notes.sh against tags in a scratch repo.
set -euo pipefail
SCRIPT="$(cd "$(dirname "$0")" && pwd)/release_notes.sh"

fail() { echo "FAIL: $*"; exit 1; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
cd "$T"
git init -q
git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
tag() { git -c user.name=t -c user.email=t@t -c tag.gpgSign=false tag --cleanup=whitespace "$@"; }

tag -a v1.0.0 -m v1.0.0 -m $'## Fixed\n\n- A thing'
[ "$("$SCRIPT" v1.0.0)" = $'## Fixed\n\n- A thing' ] || fail "notes from a well-formed tag"

tag v1.0.1
"$SCRIPT" v1.0.1 > /dev/null 2>&1 && fail "lightweight tag accepted"

tag -a v1.0.2 -m v1.0.2
"$SCRIPT" v1.0.2 > /dev/null 2>&1 && fail "tag with no notes accepted"

# The first paragraph is the subject, which git keeps out of the body: a
# headline written there would be silently dropped.
tag -a v1.0.3 -m "Faster startup" -m "Also fixed B"
"$SCRIPT" v1.0.3 > /dev/null 2>&1 && fail "tag whose subject isn't the version accepted"

echo "release notes tests passed"
