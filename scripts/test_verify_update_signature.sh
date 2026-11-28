#!/bin/bash
# Tests scripts/verify_update_signature.swift against Sparkle's sign_update,
# with a throwaway key. Needs `swift build` to have fetched Sparkle.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "FAIL: $*"; exit 1; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
SIGN=.build/artifacts/sparkle/Sparkle/bin/sign_update

public_key() {
  printf 'import CryptoKit\nimport Foundation\nlet k = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: "%s")!)\nprint(k.publicKey.rawRepresentation.base64EncodedString())\n' "$1" > "$T/pub.swift"
  swift "$T/pub.swift"
}

SEED="$(head -c 32 /dev/urandom | base64)"
OTHER_SEED="$(head -c 32 /dev/urandom | base64)"
head -c 100000 /dev/urandom > "$T/update.zip"
SIG="$(printf '%s\n' "$SEED" | "$SIGN" --ed-key-file - -p "$T/update.zip")"

scripts/verify_update_signature.swift "$(public_key "$SEED")" "$T/update.zip" "$SIG" \
  || fail "a signature from the matching key was rejected"
if scripts/verify_update_signature.swift "$(public_key "$OTHER_SEED")" "$T/update.zip" "$SIG" 2>/dev/null; then
  fail "a signature from a different key was accepted"
fi
printf 'x' >> "$T/update.zip"
if scripts/verify_update_signature.swift "$(public_key "$SEED")" "$T/update.zip" "$SIG" 2>/dev/null; then
  fail "a changed file was accepted"
fi

echo "signature verify tests passed"
