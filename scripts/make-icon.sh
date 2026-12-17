#!/usr/bin/env bash
# Regenerates Resources/AppIcon.icns from scripts/make-icon.swift.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/AppIcon.iconset"
swiftc -O -o "$WORK/make-icon" "$ROOT/scripts/make-icon.swift"
"$WORK/make-icon" "$WORK/AppIcon.iconset"
iconutil -c icns -o "$ROOT/Resources/AppIcon.icns" "$WORK/AppIcon.iconset"
echo "Wrote $ROOT/Resources/AppIcon.icns"
