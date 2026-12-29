#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
product="$PWD/build/NotesEnhancer.app"
mkdir -p "$product/Contents/MacOS" build/ModuleCache
xcrun --sdk macosx swiftc -swift-version 5 -O \
  -target "$(uname -m)-apple-macos13.0" \
  -module-cache-path "$PWD/build/ModuleCache" \
  Sources/NotesEnhancer/*.swift -o "$product/Contents/MacOS/NotesEnhancer"
install -m 644 Resources/Info.plist "$product/Contents/Info.plist"
if [[ "${SIGNING_IDENTITY:-}" == "Developer ID Application:"* ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$product"
else
  codesign --force --sign "${SIGNING_IDENTITY:--}" "$product"
fi
codesign --verify --strict "$product"
echo "$product"
