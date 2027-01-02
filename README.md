<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/logo-dark.svg">
    <img src="docs/media/logo-light.svg" alt="ouvi" height="80">
  </picture>
</h1>

ouvi is a small menu bar dictation app for Apple silicon Macs. Click the ouvi ring in the menu bar (or hold ⌃⌥Space from any app), talk, and stop. Your words come back as editable text that you copy with one click. It sends audio to the speech-to-text provider you choose, either when you stop or live as you speak, and never saves recordings.

[![ouvi dictating five sentences into TextEdit while a mascot listens under the menu bar: Ovo in Classic, the raccoon in Lagoon, the ghost and the yeti in Santa hats in Holiday, and the hippo in Yolk, each leaning in while recording, working while transcribing, and showing a check once the text lands](docs/media/mascots.gif)](docs/media/mascots.mp4)

The demo shows ouvi 1.4.0 dictating into TextEdit with the mascot indicator. Each mascot reacts to the voice while it records, works while the provider transcribes, and shows a check when the text is pasted in. The clip cycles through Ovo, the raccoon, the ghost, the yeti and the hippo, in the Classic, Lagoon, Holiday and Yolk color schemes. [Full-quality clip](docs/media/mascots.mp4). The 0.1.1 clips of the full panel are still here: [macOS 27](docs/media/demo-macos27.mp4), [macOS 15](docs/media/demo-macos15.mp4).

> **How the demo was recorded.** It was recorded on a cloud Mac with no microphone. macOS's `say` spoke each sentence into a loopback audio device, so the mascots react to real speech. The app sent that audio to a stand-in provider on the same Mac ([`Tests/demo_provider.py`](Tests/demo_provider.py)), which we set to return each sentence that was spoken; it never transcribes the audio. Everything else is the real app: capture, the helper, the indicator, and pasting into TextEdit. With a real provider, you'll see your own words.

## Install

```sh
brew install --cask mattjmcnaughton/tap/ouvi
```

ouvi needs an Apple silicon Mac running macOS 15.3 or later. It's about 2 MB and has no dependencies.

### Signed and notarized

Releases are signed with ouvi's Apple Developer ID and notarized by Apple, so ouvi opens like any other app you download. The first time you open it, and again after each upgrade, macOS asks whether you want to open an app downloaded from the internet and says Apple checked it for malicious software; click **Open**. [Permissions](docs/PERMISSIONS.md) walks through each permission ouvi uses, why it needs it, and how to check or revoke it.

To check a copy yourself:

```sh
codesign -dv --verbose=2 /Applications/ouvi.app   # Authority=Developer ID Application: … (3PTG9HCAYZ), TeamIdentifier=3PTG9HCAYZ
spctl --assess -vv /Applications/ouvi.app         # accepted, source=Notarized Developer ID
```

Versions before 1.8.1 were signed ad hoc and not notarized, so macOS blocked their first launch until you allowed it in System Settings › Privacy & Security.

### Updates

Homebrew is the only way ouvi updates. Right-click the menu bar icon and choose **Check for Updates…**, or turn on **Check for updates daily** in Settings › General (off by default). When the tap has a newer version, the icon gets a dot and the popover offers **Install…**. After you confirm, ouvi runs `brew update` and `brew upgrade --cask mattjmcnaughton/tap/ouvi`, then reopens as the new version. A copy you didn't install with the cask, such as a build from source, says so and changes nothing.

Because every release carries the same Developer ID signature, macOS keeps your microphone and Accessibility permissions and your Keychain approval across upgrades, whether you upgrade from ouvi's menu or run `brew upgrade` yourself. The one exception is the first upgrade from an ad hoc version to a signed one, which asks for them once more. Homebrew's output from the last in-app upgrade is in `~/.local/state/ouvi/logs/update.log`.

## Set up

The first time ouvi opens, its popover walks you through three short steps:

1. **Provider.** Pick **OpenAI**, **OpenRouter**, or **Custom** and paste an API key. ouvi saves the key in your login Keychain. Custom takes an address and a model, and a key only if the server needs one.
2. **Microphone.** Click **Allow Microphone** and answer the macOS prompt. A live meter then shows what ouvi hears. This check is never recorded or sent anywhere.
3. **Try it.** Hold ⌃⌥Space in any app, say a sentence, and let go. Setup ends with your first transcript, or when you click **Skip**.

If setup isn't finished, the Record shortcut opens it where you left off. To change the model, endpoint, or anything else later, click the gear: under **Speech**, leave Endpoint blank for the preset or enter an API base URL like `https://us.api.openai.com/v1`, click **Save**, then **Add…** to save a key. Each key belongs to one provider and address, and changing either needs a key for the new one.

A Custom server that takes no key, such as Speaches on `http://localhost:8000/v1`, works without one until any Custom address has a key. After that, click **No key** for each keyless address, so a keyed Custom server and a keyless local one can sit side by side. ouvi refuses a Custom address that has neither a key nor **No key** rather than send it without one. Switching provider and back restores the endpoint and model you typed, until you save.

| Provider | Models | Streaming |
| --- | --- | --- |
| OpenAI | GPT Transcribe, GPT Live Transcribe | Yes |
| OpenRouter | Whisper large-v3 turbo (default), GPT Transcribe, MAI-Transcribe 2.5, Voxtral Mini Transcribe 3, Scribe v2 Realtime | Scribe v2 Realtime only |
| Custom | Whatever your server offers | If it speaks OpenAI's realtime API |

**Streaming is off by default.** Normally ouvi records into memory and uploads once, when you stop: OpenAI and OpenRouter batch uploads (including endpoint overrides) are compressed in memory to 32 kbps AAC-LC M4A, while Custom sends uncompressed 16 kHz mono WAV for local and WAV-only servers. A 20-minute recording is about 4.8 MB as M4A and 38 MB as WAV, so a Custom server with a 25 MB upload limit refuses recordings longer than about 13 minutes. Turn on **Stream audio** to see a live preview while you talk; audio then leaves your Mac as you speak, and Cancel can't take back what was already sent. Streaming and [post-processing](#optional-transcript-post-processing-and-history) exclude each other: turning one on turns the other off.

## Use

| Action | Shortcut |
| --- | --- |
| Record from any app | Hold ⌃⌥Space |
| Dictate into the focused app (off until turned on) | Hold ⌃⌥⇧Space |
| Cancel | ⌃⌥Esc |
| Copy all (in review) | ⌘⇧C |
| Dismiss (in review) | ⌘⇧D |

The microphone opens the moment you press Record, before ouvi has finished checking your settings, so your first words are kept; nothing is sent until that check passes. A short system sound marks the start and the stop. Turn it off with **Play sounds when recording starts and stops** in Settings › General. A recording stops on its own at 20 minutes, and the panel warns a minute before.

You can change the shortcuts in Settings › Shortcuts. The review box is editable, with an optional Vim mode, and copying is always an explicit click or shortcut.

**Dictating into apps is off by default.** Turn on **Dictate into apps** in Settings › Shortcuts to get a second shortcut that puts the transcript straight into the text field you were typing in. It needs Accessibility permission, which ouvi asks for only then. ouvi remembers the field that had focus when you pressed the shortcut. If that field still has focus when the text is ready, ouvi pastes with ⌘V and puts your clipboard back. With streaming on and an OpenAI-style provider, it types your words as they arrive instead. If focus moved, a password field is active, or no text field had focus, nothing goes into the app and the transcript opens for review with the reason. ouvi never presses Return.

While you dictate into an app, ouvi shows a small pill under the menu bar instead of the full panel: the ouvi ring following your voice, the time, and the app the text is going into. It appears as the microphone opens, with the start sound. It never takes the keyboard; you stop and cancel with the shortcuts. In Settings › General you can switch it to an orb (the ring alone), Ovo (an egg that leans in to listen, cracks while transcribing and pops its top when the text is in; it holds still under Reduce Motion, and clicking it opens the full panel), the full panel, or nothing but the menu bar icon, move it from under the menu bar to a side or corner of the screen, show it at the text cursor of the field you are dictating into instead (off by default; it keeps its Position in apps that do not say where the cursor is), and use it for the record shortcut too. Drag Ovo or any mascot anywhere while it shows and it opens there next time; Size makes the mascots small, medium or large. Ovo comes as five eggs: the classic face, an egg cut into the voice bars, one wearing headphones, one peeking out of the menu bar ring, and a smiling O. The same Mascot picker has four more friends who listen: a raccoon, a ghost, an owl, a bunny, a yeti and a hippo. Colors in Settings › General paints the whole app in one scheme: Classic, Monochrome (only the system's ink and grays), System accent (your Mac's accent color), Lagoon (teal), Yolk (orange) or Holiday (red and green, with a Santa hat on every mascot). Review and errors always open the full panel. The clip below predates the pill and shows the full panel.

[![ouvi dictating into Ghostty: a commit message at the shell prompt, then prompts for Codex CLI and Claude Code, each pasted into the terminal and run](docs/media/dictate-into-ghostty.gif)](docs/media/dictate-into-ghostty.mp4)

The clip shows the into-app shortcut in [Ghostty](https://ghostty.org), with post-processing on. It dictates a commit message at the shell prompt, then a prompt for Codex CLI ("Add a subtract function to calc.py."), then one for Claude Code ("Write a test for the add and subtract functions in calc.py."). Each lands in the terminal, and the user presses Return. [Full-quality clip](docs/media/dictate-into-ghostty.mp4).

> **What was real.** We recorded on a cloud Mac (macOS 27.2) without a microphone. The words were spoken by macOS's `say` command into a virtual audio loopback ([BlackHole](https://github.com/ExistentialAudio/BlackHole)), so ouvi recorded real speech. Transcription and post-processing were real OpenRouter calls: Whisper large-v3 turbo for the shell and Codex prompts, streamed Scribe v2 Realtime for Claude Code, and GPT-4.1 mini for post-processing. Codex (GPT-5.6 Terra) and Claude Code (Haiku 5.5) also ran through OpenRouter and really edited the files. A script pressed the shortcuts and Return, and macOS permissions were granted ahead of time.

Terminals work the same as other apps. Ghostty exposes its terminal to Accessibility as a text area, so ouvi can tell it has focus. Ghostty's own ⌘V paste worked at the zsh prompt and in both agents. We tested only single-line prompts. Some rough edges:

- **Scribe streaming doesn't type live.** Scribe rewrites earlier words as you speak, so ouvi pastes after Stop. The live preview shows only with the indicator set to Panel in Settings › General. OpenAI-style streaming types live, including into Ghostty.
- **Post-processing is skipped once words have been typed live**, because ouvi won't rewrite text that's already in your terminal.
- **Rebuilding a copy from source breaks the keystroke permission without warning**, because local builds are signed ad hoc. Releases keep it across upgrades. If that happens, ouvi asks you to allow it again instead of reporting a paste that never happened.

### Optional transcript post-processing and history

Both start **off**. You can use either without the other.

**Post-processing and Stream audio exclude each other.** ouvi shows or types a streamed transcript live, as transcribed, and doesn't rewrite it after Stop. Turning one on in Settings turns the other off, with a note beside the switch, and a Speech model that only streams (GPT Live Transcribe, Scribe) leaves post-processing unavailable. Modes need post-processing, so with streaming on the **Mode** menu is hidden and per-app rules aren't used. Your selected mode, rules, instructions, post-processing provider and key stay saved for when you switch back. `ouvi settings set` refuses settings with both on (`config_invalid: streaming with post-processing`). A settings file from an earlier version that has both on keeps streaming and reads post-processing as off, until you turn post-processing on again.

- In **Settings › Post-processing**, enable **Transcript post-processing** and choose the provider, endpoint and model independently of Speech. The default is `gpt-4.1-mini` on OpenAI or `openai/gpt-4.1-mini` on OpenRouter. Save, then add a key with chat completions access. The same provider at the same address shares a key across both tabs.
- After Stop, the model removes fillers and corrects punctuation and spoken numbers. Review **Processed** and **Original** before copying: models can change meaning. Each version keeps your edits until dismissal. If post-processing fails, you still get the original.
- **Instructions** in the same tab say what the model is told. **Default** uses ouvi's built-in guidance ([`post-processing-instructions.md`](Resources/post-processing-instructions.md)): Markdown lists when you dictate a list, punctuation, digits, filler removal, and never answering or carrying out what you dictate. **Amend** adds your own file after it, and yours wins where they conflict. **Replace** sends only your file, which **Edit file…** starts as a copy of the default. Your file is `~/.config/ouvi/post-processing-instructions.md` (or under `$XDG_CONFIG_HOME`), at most 16 KB, and must be writable only by you. If Replace finds it missing or blank, or it is too large, ouvi shows the original transcript and sends nothing. Its text goes to the post-processing provider with each transcript.
- In **Settings › General**, enable **Save transcripts to disk**. Each successful Copy or Cut in review saves exactly what you copied, including edits or just the selection. Dismissing without copying saves nothing. **Browse transcripts…** works even with saving off. Read, copy, reveal in Finder or delete individual files, or confirm **Delete all** for the listed files. Copying the same text twice in a row, or copying from history, doesn't create another file. To fix a transcript in your editor, run `ouvi transcripts edit` (see [Command line](#command-line)); the Transcripts page shows the new text the next time you open it.

### Modes: different writing for different apps

A mode tells post-processing what you're writing, so the same words come out as a chat message in one app and a commit message in another. Modes need post-processing on.

| Mode | What you get |
| --- | --- |
| Default | A clean prompt for a coding agent, as **Instructions** sets it |
| Message | A chat message in your own tone: plain text, no Markdown, named emoji written as emoji |
| Email | Greeting, paragraphs and sign-off laid out as you said them |
| Commit | A Git commit message: a short subject line, then a body; `fix(parser): …` when you say a Conventional Commits type |
| Verbatim | The transcript as it arrives. Nothing is sent to post-processing |

- **Pick a mode** in the popover's **Mode** menu. The Record button uses it, and so does a shortcut in any app without a rule.
- **Give an app its own mode** in **Settings › Post-processing › Modes…**: open the app, choose it from a mode's **Apps** menu, then **Save**. A shortcut pressed in that app uses its mode. The pill and the panel name the mode while you record, and the review note names it afterwards.
- **See and change a mode's instructions.** In **Modes…**, each mode's **Instructions** button shows the text it sends. On Message, Email or Commit, **Edit a copy…** starts your own file from ouvi's text ([`Resources/modes`](Resources/modes)) and opens it. Your copy then replaces ouvi's, and **Reset to ouvi's** moves it to the Trash. `ouvi modes edit message` does the same in your editor, and `ouvi modes show message` prints the whole message, including the fixed opening line every mode shares.
- **Write your own.** Type a name and click **Create…**, or run `ouvi modes edit standup`. A mode is one Markdown file in `~/.config/ouvi/modes/`, started from ouvi's default instructions. Each file follows the same rules as the instructions file: at most 16 KB, writable only by you. If a mode's file is missing, blank or too large, you get the original transcript and nothing is sent.
- **Modes and Instructions don't stack.** Default, Amend and Replace change the Default mode only. Every other mode sends its own file and nothing else, so your Amend or Replace file never reaches Message, Email, Commit or a mode of yours. Put a rule you want everywhere in each mode's file.

ouvi learns which app you're in from the app's identifier, which macOS gives any app without a permission. It never reads the app's windows or text to choose a mode, and it never sends the app's name anywhere. A mode is fixed when the recording starts.

### Optional usage log and cost estimates

Both start **off**, separately, in **Settings › General**.

- **Keep a usage log** records one line per provider request, for Speech and post-processing: when, which provider and model, seconds of audio, bytes sent and received, the tokens the provider reported, and the cost OpenRouter reports. Never audio, transcripts, vocabulary, keys or addresses. Only requests the provider answered are recorded, so a cancelled streaming session may cost a little more than the log shows.
- **Show estimated costs** adds what that usage cost. **View usage…** shows the last 7 days, 30 days or all time, by model. OpenRouter's reported cost is used when it sends one. Otherwise ouvi uses prices built into the app from [OpenAI's pricing page](https://developers.openai.com/api/docs/pricing) and [OpenRouter's models API](https://openrouter.ai/api/v1/models) on the date it shows. ouvi never fetches prices.
- When ouvi has no price for a model, such as anything on a Custom endpoint, **Set price** next to it takes your own price per minute of audio or per million tokens. Your prices also replace built-in ones you disagree with. They live in `~/.config/ouvi/prices.json`.
- **Clear…** deletes the log. Turning the log off keeps what it has recorded.

## Privacy

- Audio goes only to Speech. Post-processing sends the finished transcript text and its instructions, including your own file in Amend or Replace or the file of the mode in use, never audio, to its configured provider. Two services may see the content under separate retention policies. Cancel stops delivery to review but can't recall data already sent. Connections use HTTPS (plain HTTP only on loopback). There is no telemetry, automatic retry, redirect or fallback to another provider.
- History is plain text, one dated `.txt` file (`0600`) in a private folder (`0700`). The default is `$XDG_STATE_HOME/ouvi/transcripts` or `~/.local/state/ouvi/transcripts`, outside iCloud Drive by default. **Change…** uses `ouvi-transcripts` inside the folder you pick, without changing the parent's permissions or moving past files. Choose a local folder to avoid sync. Spotlight may index files and Time Machine may back them up. Disabling history doesn't delete files or backups. There is no automatic expiry.
- Review and history mark copies for this Mac only. Local clipboard managers and destination apps can still retain or transmit the text.
- If a batch upload fails, ouvi keeps that recording in memory. **Try again** resends it with the original settings, which must still match. The provider may have received the first attempt. Success, Dismiss, Cancel, or quitting releases the recording. Streaming keeps no replay copy, so record again if it fails.
- Recordings stay in memory and are never written to disk.
- A short-lived helper inside the app (`Contents/Helpers/ouvi`) does all networking and Keychain access, so the menu bar app itself never talks to the network.
- Checking for updates, from the menu or daily if you turn it on, downloads ouvi's cask file from its Homebrew tap on GitHub. GitHub sees your IP address and macOS's standard user agent; nothing about you or what you dictate is sent. A copy Homebrew didn't install never checks.
- Vocabulary hints are sent only to Speech if you turn on **Send vocabulary to provider** in Settings › Writing.
- Settings live in `~/.config/ouvi/config.json` and logs in `~/.local/state/ouvi/logs/`. Logs record fixed event names, durations, and sizes, never audio, transcripts, file names, or endpoint addresses.
- The opt-in usage log is `~/.local/state/ouvi/usage/usage.jsonl` (`0600` in a `0700` folder), one JSON line per request with the metadata above. It shows when you dictated and for how long, so treat it like the logs. It moves aside to `usage.jsonl.1` past 4 MB, so at most two files are kept.

For the full picture, including how to check these claims yourself, see the [security and privacy audit](docs/SECURITY-PRIVACY-AUDIT.md).

## Command line

The cask also links the helper as `ouvi`:

```sh
ouvi transcribe meeting.wav       # speech only, no post-processing or history; 16, 44.1 or 48 kHz, up to 20 minutes
ouvi postprocess < draft.txt      # send text only, requires post-processing on; --mode ID picks a mode
ouvi settings show                # print settings as JSON
ouvi key set openai               # asks for the key without showing it; or pipe it in: < key.txt
ouvi key set openrouter --post-processing < key.txt  # the saved Post-processing address
ouvi key none custom              # the saved Custom address takes no key
ouvi instructions mode amend       # default, amend or replace
ouvi instructions edit             # open your instructions in $VISUAL, $EDITOR or vi
ouvi instructions show             # print exactly what the Default mode sends
ouvi modes                         # every mode, the selected one, and each app's
ouvi modes show message            # print exactly what a mode sends
ouvi modes edit standup            # create or edit a mode in $VISUAL, $EDITOR or vi
ouvi modes edit message            # start your copy of a built-in mode from ouvi's text
rm "$(ouvi modes path message)"    # go back to ouvi's Message instructions
ouvi modes use message             # select the mode for the Record button and apps without a rule
ouvi modes app com.tinyspeck.slackmacgap message   # or none, to remove the rule
ouvi transcripts list              # saved transcripts, newest first, numbered
ouvi transcripts edit 2            # open number 2 in $VISUAL, $EDITOR or vi
ouvi transcripts show 2            # print number 2
ouvi usage --days 30               # requests, audio, bytes and tokens by model, and costs if shown
ouvi usage price custom my-model --per-minute 0.006  # or --per-million IN OUT, or --remove
ouvi usage clear --yes             # delete the usage log
ouvi update check                  # installed and latest version, as JSON
ouvi uninstall --yes              # delete settings, logs, default history and keys
ouvi --version                    # the installed version; ouvi help lists every command
```

In a terminal, a failure prints a sentence saying what went wrong and what to do, followed by its code, such as `(configuration)`. Piped, it prints only the code, which is what scripts and the app read. Arguments a command can't use print its usage and exit 2.

## Uninstall

Keep a copy of any transcripts you want before uninstalling. The commands below delete the default history. Separately chosen folders outside ouvi's settings and state directories remain.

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

`just build` writes `.build/ouvi.app` and refuses to overwrite an existing build. Prefix it with `OUVI_VERSION=x.y.z` to stamp a version, or `DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer` to pick an Xcode. `just install` quits a running copy, moves the build to `~/Applications/ouvi.app`, and opens it; set `OUVI_INSTALL_DIR=/Applications` to install there instead, and use the same variable for the other recipes. Don't also install the cask, since both copies share one bundle ID. Local builds are signed ad hoc, so macOS asks for microphone access again after each install, and Keychain asks again for saved keys. Only releases get the Developer ID signature, on the maintainer's build Mac; [RELEASING.md](docs/RELEASING.md) describes how. `bundle.sh` signs with a Developer ID only when `OUVI_SIGN_IDENTITY` names one.

To update, run `git pull && just build && just install`. The replaced app is kept as `.build/ouvi.previous.app` until the next install. `just open` opens the app, `just logs` opens its log folder, and `just icon` rebuilds `Resources/AppIcon.icns` after you edit `AppIcon.svg`. `just uninstall` lists what it will delete and asks once, then turns off **Open at login**, quits ouvi, deletes the app, its builds, settings, logs, and saved keys, and resets microphone access.

`just build` runs `bash bundle.sh`, which works without just. To run the XCTest unit tests and the loopback end-to-end test (the second needs an unlocked Keychain):

```sh
bash Tests/unit.sh
python3 Tests/smoke.py
```

CI builds the app and runs both tests on macOS 15 and macOS 26. Read [AGENTS.md](AGENTS.md) and [the constitution](docs/CONSTITUTION.md) before contributing.

ouvi started as the "Lite" build of [Hagig](https://github.com/mattjmcnaughton/hagig). It's MIT licensed; see [LICENSE](LICENSE).
