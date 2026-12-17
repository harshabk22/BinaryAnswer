#!/usr/bin/env bash
# Builds a release NotchAnswer.app in ./build.
#
#   scripts/bundle.sh                 # signs with "NotchAnswer Local Signing" if present, else ad-hoc
#   SIGN_IDENTITY="Developer ID Application: …" scripts/bundle.sh
#
# A stable identity (scripts/make-signing-identity.sh) keeps the designated
# requirement constant, so Screen Recording and Keychain grants survive
# rebuilds. Ad-hoc signing ties them to one exact build.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/NotchAnswer.app"
LOCAL_IDENTITY_NAME="NotchAnswer Local Signing"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  IDENTITY="$SIGN_IDENTITY"
else
  # Self-signed certs are listed as untrusted, so don't use `-v` here.
  IDENTITY="$(security find-identity -p codesigning 2>/dev/null \
    | awk -v n="\"$LOCAL_IDENTITY_NAME\"" 'index($0, n) {print $2; exit}')"
  if [[ -z "$IDENTITY" ]]; then
    IDENTITY="-"
    echo "note: '$LOCAL_IDENTITY_NAME' not found; ad-hoc signing (run scripts/make-signing-identity.sh)" >&2
  fi
fi
echo "Signing identity: $IDENTITY"

ARCH_FLAGS=(--arch arm64 --arch x86_64)   # universal: Apple silicon + Intel
"$ROOT/scripts/spm.sh" build -c release --product NotchAnswer "${ARCH_FLAGS[@]}"
BIN_DIR="$("$ROOT/scripts/spm.sh" build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/NotchAnswer" "$APP/Contents/MacOS/NotchAnswer"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# SwiftPM's linker records the deployment target as the SDK version too
# (minos 14.0, sdk 14.0). macOS reads that "sdk" to pick compatibility
# behaviour (e.g. the pre-macOS 26 look), so stamp the real SDK used.
SDK_VERSION="$(xcrun --show-sdk-version)"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
vtool -set-build-version macos "$MIN_OS" "$SDK_VERSION" -replace \
  -output "$APP/Contents/MacOS/NotchAnswer.stamped" "$APP/Contents/MacOS/NotchAnswer"
mv "$APP/Contents/MacOS/NotchAnswer.stamped" "$APP/Contents/MacOS/NotchAnswer"

# Hardened runtime; no App Sandbox (direct distribution: Carbon hot key +
# localhost Ollama work without extra entitlements). Developer ID builds get a
# secure timestamp, which notarization requires.
TIMESTAMP=(--timestamp=none)
[[ "$IDENTITY" == Developer\ ID\ Application* ]] && TIMESTAMP=(--timestamp)
codesign --force --options runtime "${TIMESTAMP[@]}" \
  --identifier com.notchanswer.NotchAnswer \
  --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=1 "$APP"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ZIP="$ROOT/build/NotchAnswer-$VERSION-macOS.zip"
rm -f "$ZIP"
# ditto keeps the code signature and extended attributes intact.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

# Standard drag-to-install disk image: the app plus an Applications alias.
DMG="$ROOT/build/NotchAnswer-$VERSION.dmg"
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/NotchAnswer.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "NotchAnswer $VERSION" -srcfolder "$STAGE" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG"
codesign --force "${TIMESTAMP[@]}" --sign "$IDENTITY" "$DMG"

echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/NotchAnswer"), macOS $MIN_OS+, SDK $SDK_VERSION)"
echo "Packaged $ZIP"
echo "Packaged $DMG"
shasum -a 256 "$ZIP" "$DMG"
