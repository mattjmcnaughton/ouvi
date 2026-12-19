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

build() {
    local output=$1
    shift
    xcrun swiftc -target arm64-apple-macos15.3 -Osize -whole-module-optimization \
        -Xlinker -dead_strip Sources/Shared/*.swift "$@" -o "$output"
    strip -x "$output"
    codesign --force --sign - --identifier com.mattjmcnaughton.ouvi "$output"
}
build "$contents/Helpers/ouvi" Sources/Helper/*.swift
build "$contents/MacOS/ouvi" Sources/App/*.swift Sources/MenuBar/*.swift
codesign --force --sign - "$stage/ouvi.app"
codesign --verify --deep --strict "$stage/ouvi.app"
mv "$stage/ouvi.app" "$app"
du -sh "$app"
