# Security and privacy audit

Original review: `f1a3f9e` and the 0.1.1 Homebrew cask. Updated 2026-12-18
for transcript storage, post-processing and endpoint overrides in this source tree.
These features are not in 0.1.1. Updated 2027-01-02 for Developer ID signing
and notarization, which start with 1.8.1.

**Short version:** ouvi is plain Swift that uses only Apple's own frameworks.
It has no third-party code. It sends your audio to one place: the speech-to-text
provider you set up (OpenAI, OpenRouter, or a Custom address). It sends no
analytics or crash reports, checks for updates only when you ask or turn on
the daily check, and never saves recordings.
Sending transcript text for post-processing and saving text to disk are separate
choices. Both default to off, including for existing settings files.

This is a source review, not a penetration test or a network capture on a
physical Mac. The [last section](#check-it-yourself) shows how to check each
claim yourself.

## What ouvi is made of

- **Two small programs, both plain Swift.** The menu bar app records, shows
  the review box, and copies text. A helper inside the app
  (`ouvi.app/Contents/Helpers/ouvi`) does all networking and Keychain access.
  The app starts the helper for one request, and the helper exits when that
  request ends. Nothing keeps running in the background except the menu bar
  app itself.
- **No packages.** `bundle.sh` compiles the files in `Sources/` with Apple's
  `swiftc`. There is no SwiftPM, no Python, and no downloaded code.
- **Only system libraries.** Both binaries link only to libraries under
  `/System/Library/` and `/usr/lib/`. The smoke test checks this on every CI
  run.
- **Developer ID signed and notarized.** Releases from 1.8.1 on are signed
  with the Developer ID Application certificate of team `3PTG9HCAYZ`, with
  the hardened runtime, and notarized by Apple. The only entitlement is
  `com.apple.security.device.audio-input`, which the hardened runtime needs
  before the app may use the microphone; Keychain, Accessibility, the login
  item, the updater and networking need none outside the App Sandbox, which
  ouvi doesn't use. See [the signing chain](#how-a-release-is-signed) below.

## What leaves your Mac, and when

Only the helper makes provider requests, using the destinations you configure.

| When | What is sent | Where |
| --- | --- | --- |
| You press **Stop** (the default) | The recording (encoded in memory as 16 kHz mono 32 kbps AAC-LC M4A for OpenAI and OpenRouter, including endpoint overrides, or 16 kHz mono WAV for Custom), the model name, the language (`en`), and your API key | `<provider>/audio/transcriptions` |
| You speak, with **Stream audio** on | The same audio in small pieces as you talk, then a final "done" message | The provider's live-transcription address |
| **Send vocabulary to provider** is on | Your vocabulary list, as a hint next to the audio | Same request |
| You click **Check streaming with OpenRouter**, or stream with an OpenRouter model ouvi doesn't list | Your OpenRouter key, to ask which models can stream | Speech's realtime address plus `/models` |
| Post-processing is on (which **Stream audio** being on rules out) and a nonempty transcript returns after Stop, or you invoke `ouvi postprocess` | Finished text, the instructions (ouvi's default, the default plus your instructions file in Amend, or only your file in Replace; in another mode, that mode's file instead), model ID and configured key. Never the app you dictated in. The Verbatim mode sends nothing. No audio, live preview or separate vocabulary list. | Post-processing's base URL plus `/chat/completions` |

Speech and Post-processing choose independently. The default addresses are:

- **OpenAI:** `https://api.openai.com/v1`
- **OpenRouter:** `https://openrouter.ai/api/v1`, and `https://openrouter.ai/api/alpha/realtime` for streaming
- **Custom:** the address you type. It must use HTTPS, except `localhost`,
  `127.0.0.1`, or `[::1]`, which may use plain HTTP.

Both presets accept overrides with the same restrictions as Custom. For
streaming, an override uses its own base plus `/realtime` over WSS (WS for
loopback HTTP). Check the host before saving. An override can point to a
different operator, even if the preset name stays the same.

The app sends a settings fingerprint on its private pipe. The helper checks
it before uploading, streaming or post-processing. Editing Post-processing mid-recording
can't redirect that recording. Cancel invalidates the review session before
interrupting the helper. It can't recall content already sent. If post-processing
fails, the original remains available; no other model is tried by ouvi.
A reply much longer than the dictation counts as a failed post-processing request, since it
is likely an answer to the dictation and not an edit of it.
Replace drops ouvi's guidance against answering the dictation; only the
length check above remains. A Replace file that is missing, blank or too
large stops the request before anything is sent.
The two services can retain content independently. An editing prompt can't
guarantee fidelity, so compare versions before copying.

**ouvi sends nothing else.** It has no telemetry, account, or crash reporter.
If a request fails, ouvi shows the error and stops. It never retries, never
falls back to another provider, and refuses HTTP redirects.

**Update checks are opt-in and go through Homebrew.** Only **Check for
Updates…** in the menu, or **Check for updates daily** (off by default), makes
the helper fetch `Casks/ouvi.rb` from `raw.githubusercontent.com`, with the same
no-cache, no-cookie, no-redirect session as provider requests. GitHub sees the
Mac's IP address and macOS's standard user agent, and nothing else. The helper
first checks that Homebrew installed this copy (the cask's `ouvi` link in
`/opt/homebrew/bin` or `/usr/local/bin` points at this app's helper); any other
copy makes no request. **Install** asks first, then runs Homebrew's own
`brew update` and `brew upgrade --cask --no-quit mattjmcnaughton/tap/ouvi`, so
Homebrew downloads the release and checks its SHA-256 against the cask. The
new copy keeps Homebrew's quarantine flag, and Gatekeeper accepts it because it
is notarized; ouvi doesn't change the flag. The app then reopens, and macOS asks
once whether to open the downloaded app. brew's output
goes to `update.log`.

A few details matter:

- **Cancel before Stop sends no batch audio.** Without streaming, audio stays in
  memory until you press Stop. With streaming on, audio has already left as you
  spoke, so Cancel only stops what comes next.
- **A silent batch recording isn't sent.** If the audio has no sound above a very low
  level, ouvi skips the upload.
- **Streaming waits for real audio.** It opens no connection until the
  microphone delivers its first sound, so a pending permission prompt doesn't
  start a paid session.
- **Your provider keeps its own records.** What happens to audio after it
  arrives depends on the provider's terms. OpenRouter forwards it to the
  model's maker, such as OpenAI, Mistral, or ElevenLabs.
- **Proxy settings are ignored.** The helper connects directly and doesn't use
  macOS or environment proxy settings. On a network that requires a proxy,
  ouvi's requests fail instead of going through it.
- **Nothing is cached.** Each request uses a fresh connection with no cookies,
  cache, or saved credentials.

Installing with Homebrew downloads `ouvi-<version>.zip` from ouvi's GitHub
release, and Homebrew checks it against the SHA-256 recorded in the cask.
Homebrew keeps macOS's quarantine flag on the app, and Gatekeeper checks the
Developer ID signature and the stapled notarization ticket before the first
launch. After that, ouvi only connects to the network when you use it as
described above.

## How a release is signed

Apple's signing keys never leave the maintainer's build Mac, and GitHub
holds none of them. [RELEASING.md](RELEASING.md) has the steps.

1. **GitHub Actions builds and tests the tag without signing it.** The
   Release workflow builds the same source ad hoc on macOS 26 and runs the
   unit and loopback tests. It holds no secrets and publishes nothing.
2. **The build Mac signs and notarizes it.** `scripts/release.sh` checks out
   the pushed tag in a clean worktree and builds it with `bundle.sh` in
   Developer ID mode: the helper first, then the app with the microphone
   entitlement, both with the hardened runtime and Apple's secure timestamp.
   It sends the app, then the signed DMG, to Apple's notary service with
   `notarytool`, staples each ticket, verifies the result with `codesign`,
   `stapler` and `spctl`, and uploads the files to a draft GitHub release.
   The Developer ID certificate, the App Store Connect key and the notary
   credentials stay in that Mac's login Keychain and key folder; the script
   refers to them by name and never prints them.
3. **GitHub Actions publishes the draft only if Gatekeeper accepts it.**
   `publish.yml` uses only the workflow's own `GITHUB_TOKEN`. It checks that
   the Release workflow passed for the tag, copies the draft's files to a clean
   macOS 15 runner, and requires Developer ID signatures from team
   `3PTG9HCAYZ`, stapled tickets and `spctl`'s `source=Notarized Developer ID`
   for the app and the DMG. It then publishes the draft only if its files are
   still the ones it checked, and downloads the public files to check again.
4. **The Homebrew cask pins the zip's SHA-256**, which the release notes and
   the `.sha256` file list.

So CI can prove a published release is notarized for this team, but it
can't sign or notarize anything itself. Someone who gained write access to
the repository could publish a draft, but not one Gatekeeper accepts as
ouvi's without the build Mac. Notarization means Apple scanned the build for
known malware; it isn't a review of what ouvi does.

## What is stored, and where

| What | Where | Contents |
| --- | --- | --- |
| Settings | `~/.config/ouvi/config.json` (or under `$XDG_CONFIG_HOME`) | Providers, models, endpoints, transcript folder, vocabulary, shortcuts, editor mode, and switches. **No API keys.** The helper checks owner and modes (`0700` directory, `0600` file). |
| Post-processing instructions | `post-processing-instructions.md` beside the settings file | Your own Markdown, only if you write it. Created `0600` by **Edit file…** or `ouvi instructions edit`. The helper reads it only in Amend or Replace, refuses a link, a file you don't own, one others can write, or one over 16 KB, and sends it with each transcript. ouvi's default ships read-only inside the app. |
| Modes | `modes/<name>.md` beside the settings file; the selected mode and per-app rules in `config.json` | Your own Markdown, only if you create or edit a mode. Created `0600` in a `0700` folder by **Edit a copy…**, **Create…** or `ouvi modes edit`, and read with the same checks as the instructions file. A copy that is blank, too large or unreadable stops post-processing for that mode; ouvi never sends its shipped text in its place. A rule stores an app's bundle identifier, such as `com.apple.mail`, which says you use that app. ouvi reads the frontmost app's identifier when a shortcut starts a dictation, through `NSWorkspace`, which needs no permission; it never reads the app's windows or text for this. The shipped modes are read-only inside the app. |
| API keys | Login Keychain, `com.mattjmcnaughton.ouvi.api-key` and profile/provider-specific services under that prefix | Keys are scoped by config directory, provider and address. The preset and its exact default URL share a key. Overrides use a hash of the address and the helper also checks the binding inside the item. Switching addresses leaves old keys available at their original addresses until removed or uninstalled. A Custom address may instead hold an explicit **No key** item bound to that address in the same way. Once any Custom address has a key or a No key item, a Custom address with neither is refused rather than sent without a key. |
| Logs | `~/.local/state/ouvi/logs/app.log` (or under `$XDG_STATE_HOME`) | One line per event with a fixed name, such as `recording_started`, `cleanup_completed`, or `transcript_saved`, plus a time, durations, byte and file counts, and error codes. **Never audio, transcripts, vocabulary, keys, provider replies, endpoint addresses, or file names and paths.** Readable only by you. Past 1 MB, the log rotates to `app.log.1`, so there are at most two files. |
| Opt-in usage log | `$XDG_STATE_HOME/ouvi/usage/usage.jsonl` (normally `~/.local/state/ouvi/usage/`) | Off by default (**Keep a usage log**). The helper appends one JSON line per request the provider answered with 200: time, Speech or post-processing, batch or stream, provider, model, seconds of audio, bytes sent and received, the provider's token counts and OpenRouter's reported cost, and duration. **Never audio, transcripts, vocabulary, keys, provider replies or endpoint addresses.** `0600` in a `0700` folder; it refuses a folder or file that isn't private to you. Past 4 MB it moves to `usage.jsonl.1`, so at most two files. **Clear…** or `ouvi usage clear --yes` deletes both. |
| Your model prices | `prices.json` beside the settings file | Only prices you enter with **Set price** or `ouvi usage price`, `0600`. Built-in prices ship inside the app, generated by `just prices` from OpenAI's pricing page and OpenRouter's models API at build time; ouvi never fetches them. |
| Update log | `update.log` beside `app.log` | Homebrew's output from the last upgrade started in ouvi, replaced each time. Package names, versions and paths; nothing you dictated. Readable only by you. |
| Audio and unsaved review drafts | Memory | The app drops both draft versions on dismissal. The CLI never adds history. |
| Opt-in history | `$XDG_STATE_HOME/ouvi/transcripts` (normally `~/.local/state/ouvi/transcripts`) or your chosen location | Each successful review Copy or Cut saves the exported text only, skipping blank text and a repeat of the text just saved. One timestamped plain text file (`0600`) in an owner-only folder (`0700`). |

The app writes history itself. The `ouvi transcripts` command lists, prints
and edits existing files but never creates or deletes them. `edit` gives your
`$VISUAL` or `$EDITOR` (default `vi`) a temporary `0600` copy, hidden in the
same folder, then writes the result back into the original file so it keeps
its name, mode and creation date. The copy is removed afterwards. A blank
result, a failed editor or a file that changed identity leaves the original
untouched. Your editor may keep its own swap or backup files. The folder picker uses a dedicated subfolder
and refuses a non-private folder rather than changing existing permissions.
Browsing checks names, owner, mode and file type, rejects links, and checks
file identity again for reads and deletions. Delete all targets the listed
files after confirmation. Turning saving off leaves browsing and deletion
available. No expiry runs. Files are not encrypted by ouvi. Other processes
running as you may read them. A chosen folder can sync, Spotlight may index
files and Time Machine may retain copies after deletion.

The logs do show when and how long you dictated, when post-processing ran, when a
transcript was saved or deleted, and which errors you hit. The usage log, when
on, shows the same timing per request plus which models you used, and it stays
separate from history: deleting transcripts keeps usage, clearing usage keeps
transcripts, and neither names the other.

Keys reach the helper through a pipe, never through command-line arguments,
so they don't appear in process lists.

## What macOS permissions it asks for

- **Microphone.** ouvi asks for this the first time you record. It records only after you press Record or the record shortcut,
  fills in its menu bar icon while recording, and stops after 20
  minutes.
- **No Input Monitoring or Screen Recording.** The global shortcuts use a
  macOS hotkey API that needs neither.
- **Accessibility only if you turn on Dictate into apps.** It is off by
  default, and ouvi doesn't ask for Accessibility until you turn it on. With
  it, ouvi asks macOS which text field has focus, and whether it is a password
  field, when you press the into-app shortcut and again before it pastes or
  types. If you turn on showing the recording indicator at the text cursor,
  it also asks where the cursor is on screen when you press the shortcut: the
  selection's range, and the position and size of that range, of the
  characters beside it and of the field. It never reads the field's
  text. It presses ⌘V or types the
  transcript, never Return. Note that Accessibility itself is broad: macOS
  lets any app holding it read and control other apps, so turning it on
  means trusting this build of ouvi with that.
- **Open at login is off** until you turn it on in Settings. It then appears
  in System Settings › General › Login Items.

[Permissions](PERMISSIONS.md) shows how to grant, check, and revoke each of
these, including the Gatekeeper prompt and the Keychain prompt after a
first update from an ad hoc version.

## Clipboard

ouvi writes to the clipboard only when you click Copy, Cut, or Copy all, or
use their shortcuts, or, if you turned on Dictate into apps, for the moment
it pastes a transcript. That paste marks the text this Mac only and
transient, and half a second later puts back what you had copied, unless
something else wrote to the clipboard first. Password managers' concealed
copies are not saved or written back. It never presses Return for you.

Review and history request **this Mac only** (`currentHostOnly`) to disable
Universal Clipboard sharing. Clipboard managers and the app you paste
into can still keep the text. That is outside ouvi's control.

## Removing it

```sh
ouvi uninstall --yes                              # settings, logs, default history and Keychain keys
brew uninstall --zap --cask ouvi                  # the app
tccutil reset Microphone com.mattjmcnaughton.ouvi # the microphone permission
```

Run `ouvi uninstall --yes` first. Homebrew quits the app and, with `--zap`,
deletes `~/.config/ouvi` and `~/.local/state/ouvi`, but it can't remove
Keychain items or folders you moved with `XDG_CONFIG_HOME` or
`XDG_STATE_HOME`. The helper removes both profile directories including
default history. It doesn't follow a setting to delete a separate custom folder.

None of this revokes your API keys at the provider. Do that on the provider's
website.

## Check it yourself

Each claim above can be checked with standard macOS tools.

**It is signed by ouvi's Developer ID and notarized:**

```sh
codesign -dv --verbose=2 /Applications/ouvi.app   # Authority=Developer ID Application: … (3PTG9HCAYZ)
codesign -d --entitlements - /Applications/ouvi.app  # only com.apple.security.device.audio-input
spctl --assess -vv /Applications/ouvi.app         # accepted, source=Notarized Developer ID
xcrun stapler validate /Applications/ouvi.app     # needs Xcode or the Command Line Tools
```

**It links only system libraries:**

```sh
otool -L /Applications/ouvi.app/Contents/MacOS/ouvi /Applications/ouvi.app/Contents/Helpers/ouvi
```

Every line should start with `/System/Library/`, `/usr/lib/`, or
`@rpath/libswift`.

**Only the helper does networking.** Search the source for network calls:

```sh
git grep -n -e URLSession -e webSocketTask -e 'https://' -- Sources
```

The only network code is in `Sources/Helper/`, including the update check's
tap address in `Update.swift`. The other matches are the two preset addresses
in `Sources/Shared/Contract.swift` and the placeholder text in the Custom
address field.

**Watch its connections while you dictate.** Run
`nettop -p ouvi`, or use a firewall app such as Little Snitch or LuLu. You
should see connections only to your provider, and only while a request runs,
plus `raw.githubusercontent.com` when ouvi checks for updates.

**Read what it stored:**

```sh
ouvi settings show                                    # settings, key status (yes/no), and logs folder
ls -la ~/.config/ouvi ~/.local/state/ouvi/logs
cat ~/.local/state/ouvi/logs/app.log
security find-generic-password -s com.mattjmcnaughton.ouvi.api-key  # names only, no secret
```

**Build it yourself and compare.** With Xcode on an Apple silicon Mac, run
`bash bundle.sh`, `bash Tests/unit.sh`, then `python3 Tests/smoke.py` with
a throwaway unlocked Keychain. The smoke test checks the
signature and linkage. It also runs uploads, streaming, Cancel, and error
handling, endpoint-bound keys and text-only post-processing against a stand-in provider on your own Mac, and checks that errors
never echo the provider's reply.

What these checks don't cover: CI runs on hosted Macs without a real
microphone or real provider, so microphone permission across updates and live
provider behavior are tested by hand, not automatically.
