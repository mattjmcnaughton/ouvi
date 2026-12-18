#!/bin/bash
# Builds the app's sources and Tests/Unit into one XCTest bundle with swiftc and runs it.
# No SwiftPM: the tests compile into the same module as the code, so they need no imports.
set -euo pipefail
cd "$(dirname "$0")/.."
platform=$(xcrun --show-sdk-platform-path)/Developer
bundle=.build/unit/OuviTests.xctest
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS"
plutil -create xml1 "$bundle/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string com.mattjmcnaughton.ouvi.tests "$bundle/Contents/Info.plist"
xcrun swiftc -target arm64-apple-macos15.3 -Onone -Xlinker -bundle \
    -F "$platform/Library/Frameworks" -I "$platform/usr/lib" -L "$platform/usr/lib" \
    -Xlinker -rpath -Xlinker "$platform/Library/Frameworks" -Xlinker -rpath -Xlinker "$platform/usr/lib" \
    Sources/Shared/*.swift Sources/App/*.swift Tests/Unit/*.swift \
    -o "$bundle/Contents/MacOS/OuviTests"
xcrun xctest "$@" "$bundle"
