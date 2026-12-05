#!/bin/bash
# Checks build/Typeshelf.app and zips it for a GitHub release.
# Usage: scripts/package-release.sh <version>   (after a UNIVERSAL=1 build of that version)
# Writes build/release/Typeshelf-<version>-macos-universal.zip and its .sha256.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: package-release.sh <version>}"
APP="build/Typeshelf.app"
BIN="$APP/Contents/MacOS/Typeshelf"
OUT="build/release"
ZIP="Typeshelf-$VERSION-macos-universal.zip"

fail() { echo "error: $*" >&2; exit 1; }

built="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ "$built" == "$VERSION" ]] || fail "the app is version $built, not $VERSION"
archs=" $(lipo -archs "$BIN") "
[[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]] || fail "not a universal binary:$archs"
codesign --verify --deep --strict "$APP" || fail "bad code signature"
# Releases are public, so no build machine paths. `strings` misses the symbol
# table, so search the raw bytes.
if LC_ALL=C grep -r -a -q '/Users/' "$APP"; then
    fail "the app contains a local path under /Users/"
fi
vtool -show-build "$BIN"

rm -rf "$OUT"
mkdir -p "$OUT"
# No extended attributes: they're local metadata and would add ._ files.
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$OUT/$ZIP"
(cd "$OUT" && shasum -a 256 "$ZIP" > "$ZIP.sha256")
echo "Packaged $OUT/$ZIP"
