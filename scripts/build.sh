#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
app="dist/cliplog.app"
mkdir -p .build/module-cache dist
staging="$(mktemp -d dist/.build.XXXXXXXX)"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/cliplog.app"
mkdir -p "$bundle/Contents/MacOS"

xcrun --sdk macosx swiftc \
    -swift-version 6 -O -parse-as-library -target arm64-apple-macos27.0 \
    -module-cache-path .build/module-cache \
    Sources/Cliplog/*.swift -o "$bundle/Contents/MacOS/cliplog"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"

if [[ -d "$app" ]]; then
    rm -rf "$app"
fi
mv "$bundle" "$app"
printf '%s\n' "$PWD/$app"
