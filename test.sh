#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk=$(xcrun --sdk macosx --show-sdk-path)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -parse-as-library -sdk "$sdk" -target "$(uname -m)-apple-macos13.0" Sources/HotKeys.swift Sources/ShortcutStore.swift Sources/MenuShortcutStore.swift Sources/Settings.swift Tests/ShortcutTests.swift -o "$tmp/ShortcutTests"
"$tmp/ShortcutTests" "$@"
