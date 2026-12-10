#!/bin/bash
# Builds build/Seatswap-<version>.dmg with Seatswap.app and an Applications link.
#
# Usage:
#   scripts/make-dmg.sh <version>            signed and notarized release
#   scripts/make-dmg.sh <version> --adhoc    ad-hoc signed, not notarized
#
# A release needs two environment variables:
#   SEATSWAP_SIGN_IDENTITY   e.g. "Developer ID Application: Name (TEAMID)"
#   SEATSWAP_NOTARY_PROFILE  a notarytool keychain profile (xcrun notarytool store-credentials)
set -euo pipefail
cd "$(dirname "$0")/.."

USAGE="Usage: scripts/make-dmg.sh <version> [--adhoc]"
if [ $# -lt 1 ] || [ $# -gt 2 ] || [ -z "$1" ]; then echo "$USAGE" >&2; exit 2; fi
VERSION="$1"
ADHOC=0
if [ $# -eq 2 ]; then
  [ "$2" = "--adhoc" ] || { echo "$USAGE" >&2; exit 2; }
  ADHOC=1
fi

IDENTITY="${SEATSWAP_SIGN_IDENTITY:-}"
PROFILE="${SEATSWAP_NOTARY_PROFILE:-}"
if [ "$ADHOC" -eq 0 ]; then
  if [ -z "$IDENTITY" ] || [ -z "$PROFILE" ]; then
    echo "Tell me how to sign. For a release, set SEATSWAP_SIGN_IDENTITY and SEATSWAP_NOTARY_PROFILE. For an ad-hoc build that macOS will block on first open, pass --adhoc." >&2
    exit 2
  fi
  if ! security find-identity -v -p codesigning | grep -qF "$IDENTITY"; then
    echo "The signing identity \"$IDENTITY\" is not in your keychain. Check: security find-identity -v -p codesigning" >&2
    exit 1
  fi
fi

if [ "$ADHOC" -eq 1 ]; then
  ./scripts/build-app.sh "$VERSION"
else
  ./scripts/build-app.sh "$VERSION" --identity "$IDENTITY"
fi

STAGE="$(mktemp -d)"
MNT=""
cleanup() {
  if [ -n "$MNT" ]; then hdiutil detach "$MNT" -quiet >/dev/null 2>&1 || true; fi
  rm -rf "$STAGE"
}
trap cleanup EXIT
cp -R "build/Seatswap.app" "$STAGE/Seatswap.app"
ln -s /Applications "$STAGE/Applications"

DMG="build/Seatswap-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "Seatswap" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

if [ "$ADHOC" -eq 0 ]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"

  RESULT="$(xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait --output-format json)"
  ID="$(printf '%s' "$RESULT" | plutil -extract id raw -o - -)"
  STATUS="$(printf '%s' "$RESULT" | plutil -extract status raw -o - -)"
  if [ "$STATUS" != "Accepted" ]; then
    echo "Notarization failed: status $STATUS (submission $ID). Log:" >&2
    xcrun notarytool log "$ID" --keychain-profile "$PROFILE" >&2 || true
    exit 1
  fi
  xcrun stapler staple "$DMG"

  spctl -a -t open --context context:primary-signature -v "$DMG"
  MNT="$(mktemp -d)"
  hdiutil attach -readonly -nobrowse -mountpoint "$MNT" "$DMG" >/dev/null
  spctl -a -t exec -v "$MNT/Seatswap.app"
  hdiutil detach "$MNT" -quiet >/dev/null
  MNT=""
fi

echo "DMG: $(pwd)/$DMG"
shasum -a 256 "$DMG"
if [ "$ADHOC" -eq 1 ]; then
  echo "Not notarized: macOS will block the first open."
fi
