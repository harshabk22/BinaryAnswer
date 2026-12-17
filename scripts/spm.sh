#!/usr/bin/env bash
# Thin wrapper around `swift <build|test|run> ...`.
#
# Works around a broken Command Line Tools install where a stale Swift 5.10
# `PackageDescription` *.private.swiftinterface (left over from an old CLT)
# shadows the current one, making every Package.swift fail with
# "extra argument 'swiftLanguageModes'" or an undefined-symbol link error.
# When that stale file is detected, the manifest is compiled through a VFS
# overlay that maps it to the correct public interface, using a private module
# cache. Nothing outside this project is modified.
#
# Permanent fix (needs admin): reinstall the Command Line Tools, or
#   sudo rm /Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/*.private.swiftinterface
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV_DIR="$(xcode-select -p 2>/dev/null || echo /Library/Developer/CommandLineTools)"
MAPI=""
for candidate in \
  "$DEV_DIR/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule" \
  "$DEV_DIR/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule"; do
  [[ -d "$candidate" ]] && MAPI="$candidate" && break
done

EXTRA=()
if [[ -n "$MAPI" && -f "$MAPI/arm64-apple-macos.private.swiftinterface" ]] \
   && ! grep -q "swiftLanguageModes" "$MAPI/arm64-apple-macos.private.swiftinterface"; then
  WORK="$ROOT/.build/manifest-workaround"
  mkdir -p "$WORK/module-cache"
  cat > "$WORK/overlay.yaml" <<EOF
{ "version": 0, "case-sensitive": "false", "roots": [ { "type": "directory", "name": "$MAPI", "contents": [
  { "type": "file", "name": "arm64-apple-macos.private.swiftinterface", "external-contents": "$MAPI/arm64-apple-macos.swiftinterface" },
  { "type": "file", "name": "x86_64-apple-macos.private.swiftinterface", "external-contents": "$MAPI/x86_64-apple-macos.swiftinterface" } ] } ] }
EOF
  EXTRA=(-Xbuild-tools-swiftc -vfsoverlay -Xbuild-tools-swiftc "$WORK/overlay.yaml"
         -Xbuild-tools-swiftc -module-cache-path -Xbuild-tools-swiftc "$WORK/module-cache")
fi

cd "$ROOT"
subcommand="$1"; shift

# Command Line Tools without Xcode: the default (Swift Build) backend cannot
# load the swift-testing macro plugin, so tests use the native build system
# and get the Testing.framework search/runtime paths explicitly.
if [[ "$subcommand" == "test" && "$DEV_DIR" == *CommandLineTools* ]]; then
  FW="$DEV_DIR/Library/Developer/Frameworks"
  EXTRA+=(--build-system native
          -Xswiftc -F -Xswiftc "$FW"
          -Xlinker -F -Xlinker "$FW" -Xlinker -rpath -Xlinker "$FW")
fi
exec swift "$subcommand" ${EXTRA[@]+"${EXTRA[@]}"} "$@"
