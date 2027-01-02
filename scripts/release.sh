#!/bin/bash
# Runs on the build Mac, which holds the Developer ID certificate and the
# notarytool profile. Builds tag vX.Y.Z with a Developer ID signature,
# notarizes and staples the app and the DMG, checks them as a download would,
# uploads them to a draft GitHub release, and starts publish.yml, which checks
# them again on a clean macOS 15 runner before publishing. See docs/RELEASING.md.
#   bash scripts/release.sh X.Y.Z
set -euo pipefail
team=3PTG9HCAYZ
profile=signing-demo
repo=mattjmcnaughton/ouvi
[ "$#" -eq 1 ] || { echo 'Usage: bash scripts/release.sh X.Y.Z' >&2; exit 2; }
version=$1
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || { echo "$version is not X.Y.Z." >&2; exit 2; }
tag=v$version
cd "$(dirname "$0")/.."

# The SHA-1 of the one Developer ID Application identity for the team, so
# codesign can't pick the Apple Development or Distribution certificate.
identity=$(security find-identity -v -p codesigning |
    awk -v team="($team)" '/"Developer ID Application: / && index($0, team "\"") { print $2 }' | sort -u)
[ "$(wc -w <<<"$identity")" -eq 1 ] || { echo "Expected one Developer ID Application identity for $team." >&2; exit 1; }

# Build the pushed tag, on main, in a clean worktree: never local changes.
git fetch --quiet origin main "refs/tags/$tag:refs/tags/$tag"
git merge-base --is-ancestor "$tag" origin/main || { echo "$tag is not on origin/main." >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/ouvi-release.XXXXXXXX")
trap 'git worktree remove --force "$work/src" 2>/dev/null || true; rm -rf "$work"' EXIT
git worktree add --quiet --detach "$work/src" "$tag"
out=$work/release
mkdir "$out" "$work/dmg"
(cd "$work/src" && OUVI_VERSION=$version OUVI_SIGN_IDENTITY=$identity bash bundle.sh)
app=$work/src/.build/ouvi.app

# Submits a file and waits. A rejection prints Apple's log, which lists the
# problems and holds no credentials.
notarize() {
    local result id status
    result=$(xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json) || true
    id=$(plutil -extract id raw -o - - <<<"$result" 2>/dev/null || true)
    status=$(plutil -extract status raw -o - - <<<"$result" 2>/dev/null || true)
    echo "Notarization of $(basename "$1"): ${status:-no result} ${id:+(submission $id)}"
    if [ "$status" != Accepted ]; then
        [ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile "$profile" >&2 || true
        exit 1
    fi
}

echo "== Notarizing the app"
ditto -c -k --keepParent "$app" "$work/notarize.zip"
notarize "$work/notarize.zip"
xcrun stapler staple "$app"

echo "== Packaging"
zip="ouvi-$version.zip"
dmg="ouvi-$version.dmg"
# --keepParent puts ouvi.app at the zip's root, where the cask's `app` stanza expects it.
ditto -c -k --keepParent "$app" "$out/$zip"
ditto "$app" "$work/dmg/ouvi.app"
ln -s /Applications "$work/dmg/Applications"
hdiutil create -quiet -volname "ouvi $version" -srcfolder "$work/dmg" -fs HFS+ -format ULFO "$out/$dmg"
codesign --sign "$identity" --timestamp "$out/$dmg"

echo "== Notarizing the DMG"
notarize "$out/$dmg"
xcrun stapler staple "$out/$dmg"

(cd "$out" && shasum -a 256 "$zip" > "$zip.sha256" && shasum -a 256 "$dmg" > "$dmg.sha256")
codesign --verify --deep --strict "$app"
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"
bash "$work/src/Tests/check-release.sh" "$out" "$version" "$team"

echo "== Uploading draft release $tag"
sha=$(cut -d ' ' -f 1 "$out/$zip.sha256")
dmg_sha=$(cut -d ' ' -f 1 "$out/$dmg.sha256")
cat > "$work/notes.md" <<EOF
Install with Homebrew:

\`\`\`sh
brew install --cask mattjmcnaughton/tap/ouvi
\`\`\`

Or download \`$dmg\`, open it, and drag ouvi to Applications.

ouvi is signed with a Developer ID (team $team) and notarized by Apple, so it opens like any other downloaded app.

DMG sha256 \`$dmg_sha\`

sha256 \`$sha\`
EOF
# The cask process reads the zip's checksum from the notes' last line.
files=("$out/$zip" "$out/$zip.sha256" "$out/$dmg" "$out/$dmg.sha256")
if draft=$(gh release view "$tag" -R "$repo" --json isDraft --jq .isDraft 2>/dev/null); then
    [ "$draft" = true ] || { echo "$tag is already published; cut a new version instead." >&2; exit 1; }
    gh release upload "$tag" "${files[@]}" -R "$repo" --clobber
    gh release edit "$tag" -R "$repo" --title "ouvi $version" --notes-file "$work/notes.md"
else
    gh release create "$tag" "${files[@]}" -R "$repo" --draft --verify-tag --title "ouvi $version" --notes-file "$work/notes.md"
fi

gh workflow run publish.yml -R "$repo" --ref main -f tag="$tag"
echo "Draft $tag uploaded; publish.yml checks it on macOS 15 and publishes it: https://github.com/$repo/actions/workflows/publish.yml"
