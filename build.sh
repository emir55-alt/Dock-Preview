#!/bin/zsh
# Builds "build/Dock Preview.app". Signed ad hoc: macOS may ask for both permissions again after a rebuild.
# With a signing certificate of your own they stick: IDENTITY="name of your certificate" ./build.sh
set -euo pipefail
cd "${0:A:h}"
app="build/Dock Preview.app"
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -swift-version 6 -default-isolation MainActor -target arm64-apple-macos26.0 Sources/*.swift -o "$app/Contents/MacOS/DockPreview"
strip -Sx "$app/Contents/MacOS/DockPreview"
cp icon/DockPreview.icns "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
codesign --force --sign "${IDENTITY:--}" "$app"
echo "built $app"
