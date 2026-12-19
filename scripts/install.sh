#!/usr/bin/env bash
# Installs the latest Binary release for macOS into /Applications and opens it.
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/harshabk22/BinaryAnswer/main/scripts/install.sh | bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: Binary only runs on macOS 14 or later." >&2
  exit 1
fi

REPO="harshabk22/BinaryAnswer"
BASE_URL="https://github.com/$REPO/releases/latest/download"
ZIP_NAME="Binary-macOS.zip"
SUMS_NAME="SHA256SUMS.txt"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Downloading latest Binary release..."
curl -fsSL "$BASE_URL/$ZIP_NAME" -o "$WORK/$ZIP_NAME"
curl -fsSL "$BASE_URL/$SUMS_NAME" -o "$WORK/$SUMS_NAME"

echo "Verifying SHA-256 checksum..."
EXPECTED="$(awk -v f="$ZIP_NAME" '$2 == f {print $1; exit}' "$WORK/$SUMS_NAME")"
ACTUAL="$(shasum -a 256 "$WORK/$ZIP_NAME" | awk '{print $1}')"
if [[ -z "$EXPECTED" || "$EXPECTED" != "$ACTUAL" ]]; then
  echo "error: checksum mismatch (expected ${EXPECTED:-missing}, got $ACTUAL)" >&2
  exit 1
fi

ditto -x -k "$WORK/$ZIP_NAME" "$WORK/extracted"
APP_SRC="$(find "$WORK/extracted" -maxdepth 2 -name "*.app" -print -quit)"
if [[ -z "$APP_SRC" ]]; then
  echo "error: no .app bundle found in $ZIP_NAME" >&2
  exit 1
fi
APP_NAME="$(basename "$APP_SRC")"

DEST_DIR="/Applications"
if [[ ! -w "$DEST_DIR" ]]; then
  DEST_DIR="$HOME/Applications"
  mkdir -p "$DEST_DIR"
fi
APP_DEST="$DEST_DIR/$APP_NAME"

# Quit running instance cleanly if open.
osascript -e 'tell application id "com.notchanswer.NotchAnswer" to quit' 2>/dev/null || true
sleep 0.5

rm -rf "$APP_DEST"
ditto "$APP_SRC" "$APP_DEST"
xattr -dr com.apple.quarantine "$APP_DEST" 2>/dev/null || true

echo "Installed $APP_DEST"
open "$APP_DEST"
