# ouvi

ouvi is a small menu bar dictation app for Apple silicon Macs. Click the ouvi ring in the menu bar (or hold ⌃⌥Space from any app), talk, and stop. Your words come back as editable text that you copy with one click. It sends audio to the speech-to-text provider you choose, either when you stop or live as you speak, and never saves recordings.

![ouvi recording, streaming a live preview, transcribing, and copying the transcript on macOS 27 (left) and macOS 15 (right), with the menu bar ring turning red while recording and pulsing while transcribing](docs/media/demo.gif)

The demo shows the 0.1.1 release on macOS 27 with Liquid Glass (left) and macOS 15 Sequoia (right). Watch the ring in the menu bar: it turns red while ouvi records and pulses while it transcribes. Full-quality clips: [macOS 27](docs/media/demo-macos27.mp4), [macOS 15](docs/media/demo-macos15.mp4).

> **How the demo was recorded.** The cloud Macs we recorded on have no working microphone, so the level meter stays flat. The app recorded that silent input and streamed it to a stand-in provider on the same Mac ([`Tests/demo_provider.py`](Tests/demo_provider.py)), which sends back a fixed sentence word by word. Everything else is the real app: microphone permission, capture, the helper's streaming connection, review, and copy. With a real microphone and a real provider, you'll see your own words.

## Install

```sh
brew install --cask mattjmcnaughton/tap/ouvi
```

ouvi needs an Apple silicon Mac running macOS 15.3 or later. It's about 2 MB and has no dependencies.

### First launch: macOS will block it once

ouvi isn't signed with an Apple Developer ID or notarized yet, so Gatekeeper blocks the first launch. That's expected. You have two ways to allow it:

**Through System Settings** (no Terminal):

1. Open ouvi. macOS shows **"ouvi" Not Opened**: "Apple could not verify "ouvi" is free of malware…". Click **Done**.
2. Open **System Settings › Privacy & Security**, scroll to Security, and next to **"ouvi" was blocked to protect your Mac**, click **Open Anyway**.
3. A second dialog asks **Open "ouvi"?** Click **Open Anyway** again, then enter your Mac's administrator name and password.

**Or with one command**, before opening it:

```sh
xattr -dr com.apple.quarantine /Applications/ouvi.app
```

You only do this once per install. macOS then asks for microphone access the first time you record.

## Set up

1. Click the ouvi ring in the menu bar, then the gear.
2. Under **Provider**, pick **OpenAI**, **OpenRouter**, or **Custom** (any OpenAI-compatible `/v1` URL), choose a model, and add your API key. Keys live in your login Keychain.
3. Click **Save**.

| Provider | Models | Streaming |
| --- | --- | --- |
| OpenAI | GPT Transcribe, GPT Live Transcribe | Yes |
| OpenRouter | Whisper large-v3 turbo (default), GPT Transcribe, MAI-Transcribe 2.5, Voxtral Mini Transcribe 3, Scribe v2 Realtime | Scribe v2 Realtime only |
| Custom | Whatever your server offers | If it speaks OpenAI's realtime API |

**Streaming is off by default.** Normally ouvi records into memory and uploads once, when you stop. Turn on **Stream audio** to see a live preview while you talk; audio then leaves your Mac as you speak, and Cancel can't take back what was already sent.

## Use

| Action | Shortcut |
| --- | --- |
| Record from any app | Hold ⌃⌥Space |
| Cancel | ⌃⌥Esc |
| Copy all (in review) | ⌘⇧C |
| Dismiss (in review) | ⌘⇧D |

You can change these in Settings › Shortcuts. The review box is editable, with an optional Vim mode, and copying is always an explicit click or shortcut. ouvi never pastes into other apps by itself.

## Privacy

- Audio goes only to the provider you chose, over HTTPS (plain HTTP only to `localhost`). There is no telemetry, retry, or fallback to another provider.
- Recordings stay in memory and are never written to disk.
- A short-lived helper inside the app (`Contents/Helpers/ouvi`) does all networking and Keychain access, so the menu bar app itself never talks to the network.
- Vocabulary hints are sent only if you turn on **Send vocabulary to provider** in Settings › Provider.
- Settings live in `~/.config/ouvi/config.json` and logs in `~/.local/state/ouvi/logs/`. Logs record fixed event names, durations, and sizes, never audio or transcripts.

For the full picture, including how to check these claims yourself, see the [security and privacy audit](docs/SECURITY-PRIVACY-AUDIT.md).

## Command line

The cask also links the helper as `ouvi`:

```sh
ouvi transcribe meeting.wav       # upload a whole file with your saved settings
ouvi settings show                # print settings as JSON
ouvi key set openai < key.txt     # store a key from stdin
ouvi uninstall --yes              # delete ouvi's settings, logs, and Keychain keys
```

## Uninstall

```sh
/Applications/ouvi.app/Contents/MacOS/ouvi --unregister-login-item
ouvi uninstall --yes
tccutil reset Microphone com.mattjmcnaughton.ouvi
brew uninstall --zap --cask ouvi
```

Run the first three before `brew uninstall`: only the app itself can turn off **Open at login**, Homebrew can't remove Keychain items, and `tccutil` looks up ouvi through the installed app. Homebrew then quits ouvi, removes the app and the `ouvi` command, and with `--zap` deletes `~/.config/ouvi` and `~/.local/state/ouvi`. This doesn't revoke keys at your provider. If you built from source, run `just uninstall` instead.

## Build from source

You need an Apple silicon Mac with Xcode 16.4 or later and [just](https://github.com/casey/just) (`brew install just`). There's no SwiftPM step and no third-party code.

```sh
git clone https://github.com/mattjmcnaughton/ouvi.git
cd ouvi
just build
just install
```

`just build` writes `.build/ouvi.app` and refuses to overwrite an existing build. Prefix it with `OUVI_VERSION=x.y.z` to stamp a version, or `DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer` to pick an Xcode. `just install` quits a running copy, moves the build to `~/Applications/ouvi.app`, and opens it; set `OUVI_INSTALL_DIR=/Applications` to install there instead, and use the same variable for the other recipes. Don't also install the cask, since both copies share one bundle ID. Because the build is signed ad hoc, macOS asks for microphone access again after each install.

To update, run `git pull && just build && just install`. The replaced app is kept as `.build/ouvi.previous.app` until the next install. `just open` opens the app, `just logs` opens its log folder, and `just icon` rebuilds `Resources/AppIcon.icns` after you edit `AppIcon.svg`. `just uninstall` lists what it will delete and asks once, then turns off **Open at login**, quits ouvi, deletes the app, its builds, settings, logs, and saved keys, and resets microphone access.

`just build` runs `bash bundle.sh`, which works without just. To run the XCTest unit tests and the loopback end-to-end test (the second needs an unlocked Keychain):

```sh
bash Tests/unit.sh
python3 Tests/smoke.py
```

CI builds the app and runs both tests on macOS 15 and macOS 26. Read [AGENTS.md](AGENTS.md) and [the constitution](docs/CONSTITUTION.md) before contributing.

ouvi started as the "Lite" build of [Hagig](https://github.com/mattjmcnaughton/hagig). It's MIT licensed; see [LICENSE](LICENSE).
