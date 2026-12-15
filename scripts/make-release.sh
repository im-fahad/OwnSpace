#!/bin/bash
# Builds the disk image people download: dist/OwnSpace-<version>.dmg, for Apple silicon and Intel.
#
#   scripts/make-release.sh 0.1.0
#
# It doesn't publish anything. It prints the checksum and the command that does.
set -euo pipefail

VERSION="${1:-}"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "usage: scripts/make-release.sh <version>, such as 0.1.0" >&2
  exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/OwnSpace.app"
DMG="$ROOT/dist/OwnSpace-$VERSION.dmg"

if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  echo "there are uncommitted changes, so the download wouldn't match the tagged source" >&2
  exit 1
fi

OWNSPACE_VERSION="$VERSION" OWNSPACE_ARCHS="arm64 x86_64" "$ROOT/scripts/build-app.sh"
lipo "$APP/Contents/MacOS/ownspace" -verify_arch arm64 x86_64

# A download is public. Stop if anything in it names a folder on the Mac that built it.
if LC_ALL=C grep -raqF -e "$HOME" -e "$ROOT" -e "/Users/" "$APP"; then
  echo "the app contains paths from this Mac:" >&2
  LC_ALL=C grep -ralF -e "$HOME" -e "$ROOT" -e "/Users/" "$APP" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
chmod 755 "$STAGE"  # it becomes the disk image's top folder, and mktemp makes it private
ditto "$APP" "$STAGE/OwnSpace.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "OwnSpace $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -quiet "$DMG"
hdiutil verify -quiet "$DMG"

echo
echo "built $DMG"
echo "SHA-256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo
echo "Publish: git tag v$VERSION && git push origin v$VERSION"
echo "         gh release create v$VERSION \"$DMG\" --title \"OwnSpace $VERSION\" --notes-file <notes>"
