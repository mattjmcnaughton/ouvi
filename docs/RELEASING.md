# Releasing ouvi

A release is a tag on `main`, signed and notarized on the build Mac, and
published by GitHub Actions only after a clean macOS 15 runner confirms that
Gatekeeper accepts it. Apple's signing keys stay on the build Mac; GitHub holds
no Apple credentials, only each workflow's own `GITHUB_TOKEN`.

## The flow

1. **Tag.** On any machine, tag a commit on `main` that passed CI and push the
   tag:

   ```sh
   git tag v1.8.1 && git push origin v1.8.1
   ```

   The Release workflow (`.github/workflows/release.yml`) builds the tag ad
   hoc on macOS 26, runs the unit and loopback smoke tests, and checks the
   packaged zip and DMG. It publishes nothing. Wait for it to pass.

2. **Sign, notarize and upload a draft on the build Mac.** The build Mac is
   `op-dirac` (Amp runner `op-dirac-amp-app`, serving `~/code`). It holds the
   Developer ID Application certificate for team `3PTG9HCAYZ` in its login
   Keychain and the `signing-demo` notarytool profile. From its ouvi checkout:

   ```sh
   cd ~/code/ouvi && git pull --ff-only
   bash scripts/release.sh 1.8.1
   ```

   The script builds the pushed tag from a clean worktree with
   `OUVI_SIGN_IDENTITY` set, so `bundle.sh` signs the helper and then the app
   with the hardened runtime, a secure timestamp and `ouvi.entitlements`. It
   notarizes the app, staples it, builds and signs the DMG, notarizes and
   staples that, verifies both (`codesign --verify --deep --strict`,
   `stapler validate`, `spctl --assess`, and `Tests/check-release.sh` with the
   team ID), uploads the zip, the DMG and their `.sha256` files to a draft
   release, and starts the Publish workflow. Use Xcode 26 or later on the build
   Mac, so macOS 26 and later get Liquid Glass.

3. **Publish.** The Publish workflow (`.github/workflows/publish.yml`) checks
   that the Release run passed, copies the draft's files to a clean macOS 15
   runner, and requires Developer ID signatures from team `3PTG9HCAYZ`, stapled
   tickets, and `spctl` reporting `source=Notarized Developer ID`. It publishes
   the draft only if its files are still the ones it checked, then downloads
   the public files and checks them again.

4. **Update the cask.** After the Publish run's `confirm` job passes, set
   `version` and `sha256` in `Casks/ouvi.rb` in `mattjmcnaughton/homebrew-tap`
   (the zip's checksum is in `ouvi-X.Y.Z.zip.sha256` and on the notes' last
   line). Then add a summary of what changed to the release notes.

## When something fails

**The Release workflow failed.** Nothing was signed or published. Fix the
problem on `main`, then delete and re-push the tag:

```sh
git push origin :refs/tags/v1.8.1 && git tag -f v1.8.1 && git push origin v1.8.1
```

**Notarization was rejected or timed out.** `release.sh` prints the
submission ID and, for a rejection, Apple's log of what it found. Fix the
cause, then run `bash scripts/release.sh X.Y.Z` again: it rebuilds from the
tag and replaces the files of an existing draft. To look at an earlier
submission:

```sh
xcrun notarytool history --keychain-profile signing-demo
xcrun notarytool log <submission-id> --keychain-profile signing-demo
```

The first notarization for a new app can take much longer than the usual few
minutes. If `--wait` gave up, check the submission with `notarytool info` and
run the script again once Apple accepts it; resubmitting the same build is
safe.

**Signing fails after the Mac rebooted or slept.** `codesign` fails with
`errSecInternalComponent`, or hangs, when the login Keychain is locked. Ask
Matt to log in to op-dirac, then run the script again. Check the signing setup
with `~/code/signing-demo/check.sh mac`.

**`notarytool` says "No Keychain password item found for profile".** The
`signing-demo` profile is missing (`signing-demo/check.sh` skips notarization
quietly when it is). Create it from the build Mac's App Store Connect key,
naming the login keychain; without `--keychain`, `store-credentials` can fail
with "User interaction is not allowed" even when the keychain is unlocked:

```sh
xcrun notarytool store-credentials signing-demo --keychain ~/Library/Keychains/login.keychain-db \
  --key ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8 --key-id <KEY_ID> --issuer <ISSUER_ID>
```

**The Publish workflow failed or was cancelled.** The draft stays a draft and
nobody can download it. If `check` waited for a `macos-15` runner until
GitHub cancelled it, rerun the workflow:

```sh
gh workflow run publish.yml -R mattjmcnaughton/ouvi -f tag=v1.8.1
```

If a check failed, read its message, fix the cause, and run `release.sh`
again. If `confirm` fails after publishing, don't update the cask; mark the
release as a draft again with `gh release edit v1.8.1 --draft` while you find
out why.

## What never leaves the build Mac

The Developer ID certificates and their private keys, the App Store Connect
API key, and the notarytool profile. Don't copy them into a thread, a GitHub
secret, a log or another machine, and don't print key or issuer IDs. The
release logs may show the team ID, the certificate's name and notarization
submission IDs, which are not secret.
