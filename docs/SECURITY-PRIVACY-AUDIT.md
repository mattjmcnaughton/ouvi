# Security and privacy audit

Checked against the source at commit `f1a3f9e` (2026-12-18) and the 0.1.1
Homebrew cask on homebrew-tap's `feat/ouvi-cask` branch. If either has changed
since, re-check the parts it touches.

**Short version:** ouvi is plain Swift that uses only Apple's own frameworks.
It has no third-party code. It sends your audio to one place: the speech-to-text
provider you set up (OpenAI, OpenRouter, or a Custom address). It sends no
analytics or crash reports, has no updater, and never saves your recordings or
transcripts.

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
- **Ad-hoc signed, not notarized.** No Apple Developer ID signs it, so
  company endpoint tools may flag it. See the README for the one-time
  Gatekeeper step.

## What leaves your Mac, and when

Only the helper talks to the network, and only to your configured provider.

| When | What is sent | Where |
| --- | --- | --- |
| You press **Stop** (the default) | The recording as a 16 kHz mono WAV, the model name, the language (`en`), and your API key | `<provider>/audio/transcriptions` |
| You speak, with **Stream audio** on | The same audio in small pieces as you talk, then a final "done" message | The provider's live-transcription address |
| **Send vocabulary to provider** is on | Your vocabulary list, as a hint next to the audio | Same request |
| You click **Check streaming with OpenRouter**, or stream with an OpenRouter model ouvi doesn't list | Your OpenRouter key, to ask which models can stream | `openrouter.ai` |

The provider addresses are:

- **OpenAI:** `https://api.openai.com/v1`
- **OpenRouter:** `https://openrouter.ai/api/v1`, and `https://openrouter.ai/api/alpha/realtime` for streaming
- **Custom:** the address you type. It must use HTTPS, except `localhost`,
  `127.0.0.1`, or `[::1]`, which may use plain HTTP.

**ouvi sends nothing else.** It has no telemetry, account, update check, or
crash reporter. If a request fails, ouvi shows the error and stops. It never
retries, never falls back to another provider, and refuses HTTP redirects.

A few details matter:

- **Cancel before Stop sends nothing.** Without streaming, audio stays in
  memory until you press Stop. With streaming on, audio has already left as you
  spoke, so Cancel only stops what comes next.
- **A silent recording isn't sent.** If the audio has no sound above a very low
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
Homebrew keeps macOS's quarantine flag on the app, so Gatekeeper still blocks
the first launch until you allow it. After that, ouvi only connects to the
network when you use it as described above.

## What is stored, and where

| What | Where | Contents |
| --- | --- | --- |
| Settings | `~/.config/ouvi/config.json` (or under `$XDG_CONFIG_HOME`) | Provider, model, Custom address, vocabulary, shortcuts, editor mode, and on/off switches. **No API keys.** The folder is readable only by you (`0700`), and so is the file (`0600`). ouvi refuses to read them if anyone else can. |
| API keys | Your login Keychain, under the service name `com.mattjmcnaughton.ouvi.api-key` | One item per provider. A Custom key is tied to the address you saved it with, so changing the address never sends your old key to a new server. |
| Logs | `~/.local/state/ouvi/logs/app.log` (or under `$XDG_STATE_HOME`) | One line per event with a fixed name, such as `recording_started` or `review_copied`, plus a time, durations, byte counts, and error codes. **Never audio, transcripts, vocabulary, keys, provider replies, or file paths.** Readable only by you. Past 1 MB, the log rotates to `app.log.1`, so there are at most two files. |
| Recordings and transcripts | Nowhere | Audio is held in memory and dropped after each request. The transcript lives only in the review box until you dismiss it. |

The logs do show when and how long you dictated, and which errors you hit.

Keys reach the helper through a pipe, never through command-line arguments,
so they don't appear in process lists.

## What macOS permissions it asks for

- **Microphone.** This is the only permission ouvi asks for, the first time you
  record. It records only after you press Record or the record shortcut,
  fills in its menu bar icon while recording, and stops after five
  minutes.
- **No Accessibility, Input Monitoring, or Screen Recording.** The global
  shortcuts use a macOS hotkey API that needs none of these. ouvi can't read
  other apps' text or type into them.
- **Open at login is off** until you turn it on in Settings. It then appears
  in System Settings › General › Login Items.

## Clipboard

ouvi writes to the clipboard only when you click Copy, Cut, or Copy all, or
use their shortcuts. It never pastes into other apps or presses Return for you.

Copies are marked as **this Mac only**, so Universal Clipboard doesn't send
them to your iPhone or other Macs. Clipboard managers and the app you paste
into can still keep the text. That is outside ouvi's control.

## Removing it

```sh
ouvi uninstall --yes                              # settings, logs, and Keychain keys
brew uninstall --zap --cask ouvi                  # the app
tccutil reset Microphone com.mattjmcnaughton.ouvi # the microphone permission
```

Run `ouvi uninstall --yes` first. Homebrew quits the app and, with `--zap`,
deletes `~/.config/ouvi` and `~/.local/state/ouvi`, but it can't remove
Keychain items or folders you moved with `XDG_CONFIG_HOME` or
`XDG_STATE_HOME`.

None of this revokes your API keys at the provider. Do that on the provider's
website.

## Check it yourself

Each claim above can be checked with standard macOS tools.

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

The only network code is in `Sources/Helper/`. The other matches are the two
preset addresses in `Sources/Shared/Contract.swift` and the placeholder text in
the Custom address field.

**Watch its connections while you dictate.** Run
`nettop -p ouvi`, or use a firewall app such as Little Snitch or LuLu. You
should see connections only to your provider, and only while a request runs.

**Read what it stored:**

```sh
ouvi settings show                                    # settings, key status (yes/no), and logs folder
ls -la ~/.config/ouvi ~/.local/state/ouvi/logs
cat ~/.local/state/ouvi/logs/app.log
security find-generic-password -s com.mattjmcnaughton.ouvi.api-key  # names only, no secret
```

**Build it yourself and compare.** With Xcode on an Apple silicon Mac, run
`bash bundle.sh`, then `python3 Tests/smoke.py`. The smoke test checks the
signature and linkage. It also runs uploads, streaming, Cancel, and error
handling against a stand-in provider on your own Mac, and checks that errors
never echo the provider's reply.

What these checks don't cover: CI runs on hosted Macs without a real
microphone or real provider, so microphone permission across updates and live
provider behavior are tested by hand, not automatically.
