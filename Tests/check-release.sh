#!/bin/bash
# Checks release files the way users get them: ouvi-X.Y.Z.zip as Homebrew
# installs it, and ouvi-X.Y.Z.dmg as Finder mounts it. Run on macOS:
#   bash Tests/check-release.sh /path/to/release-dir X.Y.Z
set -euo pipefail
fail() { echo "::error::$*" >&2; exit 1; }
[ "$#" -eq 2 ] || { echo 'Usage: bash Tests/check-release.sh RELEASE_DIR X.Y.Z' >&2; exit 2; }
version=$2
cd "$1"
sw_vers
shasum -a 256 -c "ouvi-$version.zip.sha256" "ouvi-$version.dmg.sha256" || fail 'checksum mismatch'
scratch=$(mktemp -d)
mounted=
cleanup() { if [ -n "$mounted" ]; then hdiutil detach -quiet "$scratch/mount" || true; fi; rm -rf "$scratch"; }
trap cleanup EXIT

app_matches() {
    local app=$1 plist=$1/Contents/Info.plist
    [ "$(plutil -extract CFBundleShortVersionString raw -o - "$plist")" = "$version" ] || fail "$2: app version differs from $version"
    [ "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" = com.mattjmcnaughton.ouvi ] || fail "$2: unexpected bundle identifier"
    codesign --verify --deep --strict "$app" || fail "$2: app seal does not verify"
}

echo '== Zip'
mkdir "$scratch/apps" "$scratch/bin" "$scratch/home" "$scratch/mount"
ditto -x -k "ouvi-$version.zip" "$scratch/apps"
[ "$(ls -A "$scratch/apps")" = ouvi.app ] || fail "zip root is not just ouvi.app: $(ls -A "$scratch/apps")"
app="$scratch/apps/ouvi.app"
app_matches "$app" zip
for binary in "$app/Contents/MacOS/ouvi" "$app/Contents/Helpers/ouvi"; do
    minos=$(otool -l "$binary" | awk '/LC_BUILD_VERSION/ { found = 1 } found && $1 == "minos" { print $2; exit }')
    [ "$minos" = 15.3 ] || fail "$binary targets macOS $minos, not 15.3"
done
# The cask links the helper into a bin directory as `ouvi`.
ln -s "$app/Contents/Helpers/ouvi" "$scratch/bin/ouvi"
env -i HOME="$scratch/home" PATH="$scratch/bin:/usr/bin:/bin" ouvi --help | grep -q '^ouvi transcribe' ||
    fail 'helper did not run through the bin link'
env -i HOME="$scratch/home" PATH="$scratch/bin:/usr/bin:/bin" ouvi instructions default | grep -q '^# Post-processing instructions' ||
    fail 'helper did not find the default post-processing instructions through the bin link'
env -i HOME="$scratch/home" PATH="$scratch/bin:/usr/bin:/bin" ouvi modes show message | grep -q '^# Message mode' ||
    fail 'helper did not find the shipped modes through the bin link'

echo '== DMG'
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$scratch/mount" "ouvi-$version.dmg"
mounted=1
[ "$(cd "$scratch/mount" && ls -1)" = $'Applications\nouvi.app' ] || fail "unexpected DMG contents: $(ls -A "$scratch/mount")"
[ "$(readlink "$scratch/mount/Applications")" = /Applications ] || fail 'Applications is not a link to /Applications'
app_matches "$scratch/mount/ouvi.app" DMG

echo "ouvi $version zip and DMG check out on macOS $(sw_vers -productVersion)."
