#!/bin/bash
# Checks release files the way users get them: ouvi-X.Y.Z.zip as Homebrew
# installs it, and ouvi-X.Y.Z.dmg as Finder mounts it. Run on macOS:
#   bash Tests/check-release.sh /path/to/release-dir X.Y.Z [TEAM_ID]
# With TEAM_ID, both must also be Developer ID signed by that team, notarized
# and stapled, and pass Gatekeeper as a download would.
set -euo pipefail
fail() { echo "::error::$*" >&2; exit 1; }
[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || { echo 'Usage: bash Tests/check-release.sh RELEASE_DIR X.Y.Z [TEAM_ID]' >&2; exit 2; }
version=$2
team=${3:-}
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
    [ -z "$team" ] || notarized "$app" "$2"
}

# Signed by the team's Developer ID with the hardened runtime and a ticket
# stapled, so Gatekeeper accepts it offline. The rest of the arguments go to spctl.
gatekeeper() {
    local file=$1 label=$2 info assessment
    info=$(codesign -dv --verbose=2 "$file" 2>&1) || fail "$label: not signed"
    grep -qx "TeamIdentifier=$team" <<<"$info" || fail "$label: not signed by team $team"
    grep -q "^Authority=Developer ID Application: .*($team)\$" <<<"$info" || fail "$label: not signed with a Developer ID"
    xcrun stapler validate "$file" >/dev/null || fail "$label: no notarization ticket stapled"
    shift 2
    assessment=$(spctl --assess -vv "$@" "$file" 2>&1) || fail "$label: Gatekeeper rejects it: $assessment"
    grep -qx 'source=Notarized Developer ID' <<<"$assessment" || fail "$label: not assessed as notarized: $assessment"
    grep -q "^origin=Developer ID Application: .*($team)\$" <<<"$assessment" || fail "$label: unexpected origin: $assessment"
    echo "$assessment"
}

notarized() {
    local app=$1 binary info
    # Mark it downloaded, as a browser or Homebrew does, before asking
    # Gatekeeper. A mounted DMG is read-only and passes on the DMG's mark.
    if [ -w "$app" ]; then xattr -rw com.apple.quarantine "0081;$(printf %x "$(date +%s)");ouvi-check;" "$app"; fi
    gatekeeper "$app" "$2" --type execute
    for binary in "$app/Contents/MacOS/ouvi" "$app/Contents/Helpers/ouvi"; do
        info=$(codesign -dv "$binary" 2>&1)
        grep -q '^CodeDirectory .*flags=.*(runtime)' <<<"$info" || fail "$2: $binary lacks the hardened runtime"
        grep -qx "TeamIdentifier=$team" <<<"$info" || fail "$2: $binary not signed by team $team"
    done
    info=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - -)
    grep -q '"com.apple.security.device.audio-input":true' <<<"$info" || fail "$2: app lacks the microphone entitlement"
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
if [ -n "$team" ]; then
    xattr -w com.apple.quarantine "0081;$(printf %x "$(date +%s)");ouvi-check;" "ouvi-$version.dmg"
    gatekeeper "ouvi-$version.dmg" DMG --type open --context context:primary-signature
fi
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$scratch/mount" "ouvi-$version.dmg"
mounted=1
[ "$(cd "$scratch/mount" && ls -1)" = $'Applications\nouvi.app' ] || fail "unexpected DMG contents: $(ls -A "$scratch/mount")"
[ "$(readlink "$scratch/mount/Applications")" = /Applications ] || fail 'Applications is not a link to /Applications'
app_matches "$scratch/mount/ouvi.app" DMG

echo "ouvi $version zip and DMG check out on macOS $(sw_vers -productVersion)."
