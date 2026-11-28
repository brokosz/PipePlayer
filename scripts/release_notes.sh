#!/bin/bash
# Prints the release notes held in an annotated tag's message:
#   scripts/release_notes.sh v1.7.0
# The tag has to be made as
#   git tag -a --cleanup=whitespace v1.7.0 -m v1.7.0 -m "<markdown notes>"
# (--cleanup=whitespace keeps "## Fixed" headings; by default git drops
# lines starting with # as comments)
# Git keeps the first paragraph (the subject) out of the body, so the
# subject must be the version itself or a headline would vanish.
set -euo pipefail

TAG="${1:?tag}"
[ "$(git cat-file -t "$TAG" 2>/dev/null)" = tag ] \
  || { echo "release_notes.sh: $TAG must be an annotated tag (git tag -a --cleanup=whitespace $TAG -m $TAG -m \"notes\")" >&2; exit 1; }
SUBJECT="$(git tag -l --format='%(contents:subject)' "$TAG")"
[ "$SUBJECT" = "$TAG" ] \
  || { echo "release_notes.sh: $TAG's message must start with the line '$TAG', not '$SUBJECT'" >&2; exit 1; }
NOTES="$(git tag -l --format='%(contents:body)' "$TAG")"
[ -n "${NOTES//[[:space:]]/}" ] \
  || { echo "release_notes.sh: $TAG's message has no release notes after the '$TAG' line" >&2; exit 1; }
printf '%s\n' "$NOTES"
