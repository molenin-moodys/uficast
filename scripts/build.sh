#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Optional git-ignored local overrides (e.g. UFICAST_OUTPUT_ROOT).
[ -f local/build.env ] && . local/build.env
configuration="${1:-release}"
case "$configuration" in debug|release) ;; *) echo "Usage: scripts/build.sh [debug|release]" >&2; exit 2 ;; esac
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/swift-module-cache"
swift build -c "$configuration" --cache-path "$PWD/.build/cache"
binary_dir="$(swift build -c "$configuration" --cache-path "$PWD/.build/cache" --show-bin-path)"
bundle="${UFICAST_OUTPUT_ROOT:-$PWD/dist}/Uficast.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$binary_dir/Uficast" "$bundle/Contents/MacOS/Uficast"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
# The tasks widget is an app extension; SwiftPM cannot build one, so it is compiled with swiftc.
# TaskSnapshot.swift is the one source file shared with the app and must stay Foundation-only.
appex="$bundle/Contents/PlugIns/UficastTasksWidget.appex"
mkdir -p "$appex/Contents/MacOS"
swiftc -O -parse-as-library -target "$(uname -m)-apple-macos26.0" -application-extension \
    -framework WidgetKit -framework SwiftUI \
    Widget/TasksWidget/TasksWidget.swift Sources/UficastCore/TaskSnapshot.swift \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -module-cache-path "$PWD/.build/swift-module-cache" \
    -o "$appex/Contents/MacOS/UficastTasksWidget"
cp Resources/TasksWidget-Info.plist "$appex/Contents/Info.plist"
# Sign the extension before the app that contains it.
codesign --force --sign "${UFICAST_SIGN_IDENTITY:--}" --entitlements Resources/TasksWidget.entitlements "$appex"
codesign --force --sign "${UFICAST_SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict --deep "$bundle"
printf 'Built %s\n' "$bundle"
