#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

name=Curtshot
sdk=$(xcrun --sdk macosx --show-sdk-path)
target="$(uname -m)-apple-macos13.0"
mkdir -p build
staging=$(mktemp -d "$PWD/build/.staging.XXXXXX")
trap 'rm -rf "$staging"' EXIT
bundle="$staging/$name.app"
iconset="$staging/$name.iconset"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$iconset"
for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -z "$size" "$size" "Resources/$name.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$double" "$double" "Resources/$name.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$bundle/Contents/Resources/$name.icns"
cp Info.plist "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist"
swiftc -parse-as-library -O -sdk "$sdk" -target "$target" Sources/*.swift -o "$bundle/Contents/MacOS/$name"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
rm -rf "build/$name.app"
mv "$bundle" "build/$name.app"
printf 'Built %s\n' "$PWD/build/$name.app"
