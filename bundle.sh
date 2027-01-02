#!/bin/bash
# Builds .build/ouvi.app from the Swift sources with swiftc: no SwiftPM, no packages.
set -euo pipefail
cd "$(dirname "$0")"
test "$(uname -m)" = arm64 || { echo "ouvi builds on Apple silicon only." >&2; exit 1; }
version=${OUVI_VERSION:-0.0.0-dev}
app=.build/ouvi.app
mkdir -p .build
if [[ -e "$app" || -L "$app" ]]; then echo "Move $app aside first." >&2; exit 1; fi
stage=$(mktemp -d .build/stage.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
contents="$stage/ouvi.app/Contents"
mkdir -p "$contents"/{MacOS,Helpers,Resources}
cp LICENSE Resources/AppIcon.icns Resources/post-processing-instructions.md "$contents/Resources/"
cp -R Resources/modes "$contents/Resources/modes"
cp Info.plist "$contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$contents/Info.plist"
# Ad hoc by default. Releases set OUVI_SIGN_IDENTITY to a Developer ID Application
# identity, which adds the hardened runtime and a secure timestamp for notarization.
identity=${OUVI_SIGN_IDENTITY:--}
sign=(codesign --force --sign "$identity")
[ "$identity" = - ] || sign+=(--options runtime --timestamp)

build() {
    local output=$1
    shift
    xcrun swiftc -target arm64-apple-macos15.3 -Osize -whole-module-optimization \
        -Xlinker -dead_strip Sources/Shared/*.swift "$@" -o "$output"
    strip -x "$output"
    "${sign[@]}" --identifier com.mattjmcnaughton.ouvi "$output"
}
# The helper is signed before the app, whose seal covers it. Only the app
# records audio, so only its signature carries the microphone entitlement.
build "$contents/Helpers/ouvi" Sources/Helper/*.swift
build "$contents/MacOS/ouvi" Sources/App/*.swift Sources/MenuBar/*.swift
"${sign[@]}" --entitlements ouvi.entitlements "$stage/ouvi.app"
codesign --verify --deep --strict "$stage/ouvi.app"
mv "$stage/ouvi.app" "$app"
du -sh "$app"
