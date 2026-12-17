#!/usr/bin/env bash
# Notarizes and staples the DMG so it opens on any Mac with no Gatekeeper
# warning. Needs a paid Apple Developer account. One-time setup:
#
#   xcrun notarytool store-credentials notchanswer \
#     --apple-id you@example.com --team-id TEAMID --password <app-specific password>
#
# Then:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/bundle.sh
#   scripts/notarize.sh            # profile name defaults to "notchanswer"
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE="${NOTARY_PROFILE:-notchanswer}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
DMG="$ROOT/build/NotchAnswer-$VERSION.dmg"
APP="$ROOT/build/NotchAnswer.app"

if ! codesign -dvv "$APP" 2>&1 | grep -q "Authority=Developer ID Application"; then
  echo "error: $APP is not signed with a Developer ID Application certificate." >&2
  echo "       Rebuild with SIGN_IDENTITY=\"Developer ID Application: …\" scripts/bundle.sh" >&2
  exit 1
fi

xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
echo "Notarized: $DMG"
