# Repository guidance

Read [the constitution](docs/CONSTITUTION.md) before planning, implementing, or
reviewing changes. It contains the project's agreed commitments, not a claim of
implemented functionality. Keep proposals and unverified behavior distinct from
working features, and identify any conflict with the constitution rather than
silently changing its meaning.

## Architecture and layout

ouvi is a standalone Swift-only macOS menu bar dictation app (~4k lines of
Swift, arm64, macOS 15.3+) with no SwiftPM packages and no Python runtime.
`bundle.sh` builds `.build/ouvi.app` directly with `xcrun swiftc`, strips both
binaries, signs the helper and then the app (the app with `ouvi.entitlements`,
whose one entitlement, `com.apple.security.device.audio-input`, lets the
hardened runtime use the microphone), and verifies the seal
(`codesign --verify --deep --strict`). It signs ad hoc (`--sign -`) unless
`OUVI_SIGN_IDENTITY` names a Developer ID Application identity, which adds
`--options runtime --timestamp`. Local and CI builds stay ad hoc; releases
are built, signed (team `3PTG9HCAYZ`), notarized and stapled on the
maintainer's build Mac by `scripts/release.sh` (see `docs/RELEASING.md`), and
ship through a Homebrew cask in `mattjmcnaughton/homebrew-tap`. Keychain,
Accessibility, the login item and the updater need no entitlement outside the
App Sandbox, which ouvi doesn't use; add one to `ouvi.entitlements` only for a
new hardened-runtime capability.

- `Sources/Helper/` builds `Contents/Helpers/ouvi`: a short-lived executable
  that owns all provider networking (OpenAI, OpenRouter, or a custom
  OpenAI-compatible URL over HTTPS or loopback HTTP; optional streaming
  WebSockets; an optional endpoint override for the OpenAI and OpenRouter
  presets; opt-in transcript post-processing (internally "cleanup") through `chat/completions`, with its own
  provider, endpoint, and model; streaming and post-processing exclude each
  other (`StoredSettings.exclusive`): `settings set` refuses both with
  `config_invalid: streaming with post-processing`, `Settings.load` reads an
  older file that has both as streaming on and post-processing off, and
  `SettingsView.Draft` turns one off when the other turns on), config validation
  (`~/.config/ouvi/config.json`, `0600` in a `0700` directory, honoring
  `XDG_CONFIG_HOME`), Keychain access (`com.mattjmcnaughton.ouvi.api-key`,
  scoped per config directory and bound to its address: a preset's default
  address keeps the original item, and each override gets its own item under
  `com.mattjmcnaughton.ouvi.api-key.<provider>:<profile>`), and the
  `transcribe`, `postprocess`, `settings`, `key`, `transcripts`, `instructions`,
  `modes`, `usage`, `update`, and `uninstall --yes` commands, plus `--help`
  and `--version`. A failure writes one stderr line: the bare code when stderr
  is a pipe, which is how the app reads it, or a sentence from
  `Helper.explain` (`Sources/Helper/Explain.swift`) ending in the code when it
  is a terminal; keep codes stable and change only those sentences. Arguments
  a command can't use print its usage to stderr and exit 2 (`Helper.usageError`),
  and `key set` asks for the key with `readpassphrase` when stdin is a terminal.
  `update check` and `update install`
  (`Sources/Helper/Update.swift`) are the only update path, and only through
  Homebrew: a copy counts as cask-installed only when `<prefix>/bin/ouvi`
  (`/opt/homebrew` or `/usr/local`) links to this helper; any other copy
  reports `homebrew: false` without a request. `check` reads the version from
  the tap's `Casks/ouvi.rb` on `raw.githubusercontent.com`. `install` runs
  `brew update` then `brew upgrade --cask --no-quit mattjmcnaughton/tap/ouvi`
  (brew's output to `<state>/logs/update.log`). It leaves Homebrew's
  `com.apple.quarantine` on the new copy, which Gatekeeper accepts because
  releases are notarized, after one "downloaded from the internet" prompt. `--no-quit` matters: Homebrew would otherwise quit
  ouvi while it waits for the helper; the app reopens itself instead. Post-processing instructions compose in
  `Sources/Shared/PostProcessingInstructions.swift` from the shipped
  `Resources/post-processing-instructions.md` (copied into
  `Contents/Resources` by `bundle.sh`) and the user's file of the same name
  beside `config.json`, per the `post_processing_instructions` mode
  (`default`, `amend` or `replace`). Modes (`Sources/Shared/Modes.swift`) choose
  what post-processing is told per dictation: `default` is that Instructions
  setting, `verbatim` skips post-processing, and any other mode is one
  Markdown file, the user's `modes/<id>.md` beside `config.json` or else the
  shipped `Resources/modes/<id>.md` (`message`, `email`, `commit`; copied into
  `Contents/Resources/modes` by `bundle.sh`). The `mode` setting is the
  selected mode and `mode_apps` is a list of `{app, mode}` rules by bundle
  identifier (a list, because the settings file's snake-case key strategy
  would rewrite dictionary keys). The shell passes the frontmost app's bundle
  identifier (`NSWorkspace`, no permission) to `DictationController.record`,
  which fixes the mode when the request starts and hands it to
  `postprocess --checked --mode ID`; `ouvi modes` lists, shows, edits and
  chooses them. `Modes.sent` is the one place that says what a mode sends:
  Default follows the Instructions setting, and every other mode sends its
  own file alone, so Amend, Replace and the user's instructions file never
  reach it. A mode file is read as privately as the instructions file,
  and a problem with the user's copy fails with `mode_missing` rather than
  sending the shipped text. A missing or unreadable key fails closed with
  `credential_unavailable`; only a Custom address with no key saved at all may
  send a request without one.
- `Sources/App/` and `Sources/MenuBar/` build `Contents/MacOS/ouvi`: the menu
  bar popover, nonactivating shortcut panel, microphone capture, review editor
  (Standard and bounded Vim modes writing only through `LocalClipboard` with
  `currentHostOnly`), settings UI, and login item (`SMAppService.mainApp`).
  With saving on, `TranscriptStore` (in `Sources/Shared/`) writes the text of each review Copy or Cut
  to its own `0600` file in a `0700` folder (`$XDG_STATE_HOME/ouvi/transcripts`
  by default) and `TranscriptsView` browses and deletes them. The store lists
  and deletes only files it named (`ouvi-<time>-<UUID>.txt`), refuses a folder
  that is not private to the user instead of changing its permissions, and the
  folder picker uses an `ouvi-transcripts` folder inside the one chosen. The
  helper only lists, prints and edits existing transcripts through the same
  store (`ouvi transcripts`); it never creates or deletes them. Editing hands
  `$VISUAL`/`$EDITOR` a private copy and writes the result back into the
  original file, which keeps its name, inode, mode and creation date.
  With `track_usage` on (off by default), the helper appends one metadata
  record per provider request it got a 200 for (`recordUsage` in
  `Sources/Helper/UsageCommand.swift`, called from `Upload.swift` and
  `Streaming.swift`) to `UsageLog` (`Sources/Shared/UsageLog.swift`):
  `$XDG_STATE_HOME/ouvi/usage/usage.jsonl`, `0600` in `0700`, rotating past
  4 MiB to `usage.jsonl.1`. Records hold time, stage, mode, provider, model,
  audio seconds, bytes each way, reported tokens and cost, and duration;
  never audio, text, vocabulary, keys or addresses. It is separate from
  transcript history on purpose. `UsageView` (from Settings › General) and
  `ouvi usage` summarize it; with `show_costs` on they add costs: the
  provider's reported cost, else the user's `prices.json` beside
  `config.json` (`CustomPrices`), else `Prices.builtIn` from the generated
  `Sources/Shared/PriceTable.swift`. Refresh that file only with
  `just prices` (`scripts/update-prices.py`, stdlib Python, which reads
  OpenAI's pricing Markdown and OpenRouter's models API and llms.txt), then
  review and commit it; nothing fetches prices at run time or in
  `bundle.sh`.
  `AutoPaste.swift` owns opt-in into-app delivery (constitution §3): the
  `paste_shortcut` setting (absent or null means off) registers a third
  global shortcut, which records the focused text field through Accessibility
  when pressed. When the result arrives, it pastes with ⌘V through
  `ClipboardSwap` (which restores the earlier clipboard) or, with OpenAI-style
  streaming, types appended deltas as they arrive. Keep every Accessibility
  call in that file and behind that setting; never press Return or read a
  field's value.
  `IndicatorView.swift` and `IndicatorPlacement.swift` are the compact
  recording indicator a shortcut dictation may show instead of the panel: a
  pill or an orb built on the menu bar ring (`RingGlyph`, `RingBars`), or
  Ovo, an egg mascot (`OvoGlyph.swift`: SwiftUI shapes posed by `OvoPose`,
  which holds every part still under Reduce Motion) or another mascot chosen
  by `ovo_style` (the eggs in `EggStyles.swift` and the raccoon, ghost, owl,
  bunny, yeti and hippo in `Mascots.swift`, all posed by `EggPose`), under the
  menu bar or
  at a side or corner of the screen (`indicator_position`: `top`,
  `top_left`, `top_right`, `left`, `right`, `bottom_left`, `bottom`,
  `bottom_right`), or for a mascot where it was last dragged (`custom`, with
  `indicator_offset` holding fractions of the visible screen so it stays on
  any display and at any size; the pill and orb treat `custom` as `top`).
  With `indicator_at_cursor` on (off by default), an into-app dictation
  shows the pill, orb or mascot beside the text cursor of the field it is
  going to instead (`StoredSettings.placesAtCursor`); the record shortcut,
  the panel, and apps that do not say where the cursor is keep
  `indicator_position`, and a mascot dragged from the cursor moves for that
  dictation only.
  `ovo_size` (`small`, `medium`, `large`) scales every mascot.
  `MenuBar/IndicatorPanel.swift` is its clear window, which
  never becomes key: click-through for the pill and orb, while a press on
  Ovo that moves under 3 points is a click that moves the request into the
  full panel, and a longer one drags the window. The shell keeps a dropped
  spot in memory and saves it only once no request is active or retryable,
  since every helper run checks the settings fingerprint it started with.
  The `indicator_style` (`pill`,
  `orb`, `ovo`, `panel`, `off`) and `indicator_for_record` settings choose
  it; the record shortcut keeps the panel unless `indicator_for_record` is
  on. Review and issues always open the panel. The indicator uses
  Accessibility only for `indicator_at_cursor`: `AutoPaste.caretRect` asks
  for the selection's range and for where that range, the characters beside
  it and the field are on screen, never text, and only for an into-app
  dictation with that setting on (constitution §3).
  `IndicatorPlacement.caret(afterLast:)` and `caret(below:)` work out the
  cursor at the end of the text, where apps disagree.
  `Updater.swift` drives those helper commands: once a day while the
  `check_for_updates` setting is on (off by default) and from the status
  item's right-click **Check for Updates…**. A newer version dots the menu bar
  ring and adds **Install…** to the ready page; Install confirms, waits for
  the helper, then the shell starts a `/bin/sh` waiter that opens the app
  again once this process has quit.
  `--synthetic-demo` enables synthetic demo controls; normal launch never falls
  back to fake results. `ModesView.swift` is the ready page's Mode menu (`ModePicker`, which
  saves the selected mode at once) and Settings › Post-processing › Modes…
  (`ModesView`), whose selection and per-app rules belong to the Settings
  draft while its mode files change at once. Each row's Instructions button
  shows that mode's text (without the fixed opening every mode shares) with
  Edit a copy… or Edit file…, Show in Finder, and Reset to ouvi's or Move to
  Trash; Default's shows what the Instructions setting sends and leads back
  to it. `Setup.swift` and `SetupView.swift` are the first-run
  pages in the popover (provider and key, microphone prompt and a live meter
  that is never recorded, then practice); they show only while something is
  missing and end on the first transcript, Finish or Skip.
  `DictationController.record` opens the microphone before the helper has
  checked the settings and sends nothing until it has; the start and stop
  sounds (`play_sounds`, on by default) play through its injected `cue`.
  A shortcut's panel or indicator waits for that open microphone
  (`Shell.showDue`, 0.15 s at most), so it arrives already recording, with
  the start sound; the indicator and the menu bar ring say Recording from
  then, before the helper admits the request.
- `Sources/Shared/` compiles into both binaries (`Contract.swift`,
  `BatchAudio.swift`, `Preferences.swift`, `MicrophoneCapture.swift`,
  `Shortcut.swift`, `AppLog.swift`, `TranscriptStore.swift`, `UsageLog.swift`,
  `PriceTable.swift`).
  `BatchAudio.swift` encodes canonical 16 kHz mono Float32 PCM purely in memory
  via `AudioToolbox`: 32 kbps AAC-LC M4A for `openai` and `openrouter` batch
  uploads (including endpoint overrides) and 16-bit WAV for `custom`.
  Content-free JSONL logs live at
  `~/.local/state/ouvi/logs/app.log` (honoring `XDG_STATE_HOME`), `0600` with
  fixed event names and token-sanitized fields, rotating past 1 MiB to
  `app.log.1`.

Keep `OuviView` native: paint no custom backgrounds, gradients behind content,
shadows, or fixed light or dark schemes; let macOS materials, Reduce
Transparency, Increase Contrast, light and dark mode govern appearance. The
user's color scheme (the `theme` setting: `classic`, the default, `monochrome`,
`system` for the Mac's accent color, `lagoon`, `yolk` and `holiday`) is the one exception
to the system accent: it chooses the app's own colors (primary buttons and
their label, control tint, the voice spectrum, the recording and done marks,
warnings, and the menu bar ring's recording fill) from system colors, plus
ouvi's iris in Classic. They come only from `Theme` in `Sources/App/Theme.swift`
through the `\.theme` environment value; never hard-code one elsewhere.
Preserve the macOS 26 popover
fixes in `Shell.swift` (`sizingOptions = .preferredContentSize` and reflecting
stage changes one main-queue turn later via `receive(on:)`). The shortcut panel
pins the surface to its top edge at the surface's own height and follows its
frame changes; key-value observing `preferredContentSize` reports nothing on
macOS 26 and later. The panel shows once the microphone is open, sets
`animationBehavior = .none`, and fades itself.

## Dependency boundaries

Inject external effects at meaningful ownership boundaries through explicit
initializer or function inputs (for example `HelperRequest`, `LocalClipboard`,
`LoginItem`, `AppLog.inert`, and `Preferences`'s runner closure). Use Swift
protocols when a cohesive multi-operation contract warrants them, closures for
simple effects, and concrete types otherwise. Do not introduce an interface for
every type or speculative future implementations. Keep dependency wiring
explicit; no service locators or DI containers.

Test observable behavior through public interfaces, not mock call order.
Controlled substitutes and loopback peers help exercise failures, races, and
cancellation, but do not establish real provider, microphone, TCC, or clipboard
locality behavior; retain native integration evidence for those boundaries.

## Dependency approval

Ask the owner before adding any third-party dependency, SwiftPM package, or new
build/test tool. Agreed starting set:

- Runtime: Swift and Apple system frameworks only. Linked binaries may depend
  only on `/System/Library/`, `/usr/lib/`, and `@rpath/libswift*`.
- Build: `bash`, `xcrun swiftc`, `strip`, `plutil`, and `codesign`.
- Local install: `just` runs the `justfile` recipes. It wraps `bundle.sh`
  and is never required to build; CI and releases call `bundle.sh` directly.
- Prices: `just prices` runs `python3 scripts/update-prices.py` (stdlib only)
  to rewrite `Sources/Shared/PriceTable.swift` from the providers' own
  pricing data. Run it by hand, then review and commit the result.
- Icon: `just icon` renders `Resources/AppIcon.icns` from
  `Resources/AppIcon.svg` with the system `sips` and `iconutil`. Run it only
  after editing the SVG, then inspect and commit the result; `bundle.sh` copies
  the committed file and never renders it.
- Release: `ditto`, `hdiutil`, `shasum`, `security find-identity`,
  `xcrun notarytool`, `xcrun stapler` and `spctl` on macOS, and `gh` (on the
  build Mac and preinstalled on runners) for the draft and the publish.
- Test: XCTest from the selected Xcode (`xcrun swiftc` and `xcrun xctest`) for
  `Tests/unit.sh`; `python3` (stdlib only) for `Tests/smoke.py` and
  `Tests/fake_provider.py`, plus `otool` and `security` (for a throwaway
  unlocked Keychain in headless runs).

No dependency-injection framework. Review transitive dependencies, binary
linkage, and network/telemetry behavior as part of any proposed adoption.

## Commands and verification (macOS required)

From the repository root on an Apple Silicon Mac:

```sh
bash bundle.sh
bash Tests/unit.sh
python3 Tests/smoke.py
```

`bundle.sh` refuses to overwrite an existing `.build/ouvi.app` (move or remove
it aside first). Set `OUVI_VERSION` to stamp `CFBundleShortVersionString`.

For a local install, the `justfile` (adapted from Hagig's) wraps the same
script: `just build` runs `bash bundle.sh`; `just install` quits the running
app (matched by its full executable path, since the helper and the cask's CLI
are also named `ouvi`), keeps the replaced copy as `.build/ouvi.previous.app`,
moves the build to `~/Applications/ouvi.app` (`OUVI_INSTALL_DIR` overrides),
and opens it. `just open`, `just logs`, and `just uninstall` cover the rest;
`just uninstall` asks first, then runs the app's `--unregister-login-item`,
`ouvi uninstall --yes`, and `tccutil reset Microphone`. Keep `bundle.sh`
usable on its own: CI and releases do not use `just`.

`Tests/unit.sh` compiles `Sources/Shared`, `Sources/App` and `Tests/Unit` into
one XCTest bundle (`.build/unit/OuviTests.xctest`) with `xcrun swiftc` and runs
it with `xcrun xctest`; extra arguments pass to `xctest`, such as
`-XCTest PresentationTests`. There is no SwiftPM manifest: the tests share the
app's module, so they import nothing from ouvi and reach internal types
directly. They cover the review editor, shortcut parsing, dictation
cancellation and late-result races (through controlled `DictationRequest` and
`NativeCapture` substitutes), capture conversion, in-memory WAV/M4A batch
encoding and format selection, presentation state, first-run setup,
preferences against a scripted helper, Stream audio and post-processing turning each other off, every Settings tab fitting the popover, logs, usage records, rotation and cost math, the post-processing stage (cancellation,
denial, and its log events), modes (IDs, the list, the user's file winning over
the shipped one without ever falling back to it, a file mode sending the same
text whatever Instructions is set to, per-app rules, and a
dictation keeping the mode it started in), the transcript store (what Copy saves, private
modes, deleting only its own files, and editing in place), the recording
indicator (what it says per stage, where it is placed, and which shortcut uses
it), and the updater (version comparison, and what each `update check` and
`update install` outcome offers). They need Xcode, not only the
Command Line Tools, and touch no Keychain, microphone or network.

`Tests/smoke.py` requires an unlocked macOS Keychain; in headless or CI runs,
use a throwaway Keychain so tests never touch a real login Keychain. It verifies
the bundle signature and system-only linkage (`otool -L`), compiles
`Tests/RequestProbe.swift`, and exercises settings validation, Keychain
save/read/remove and base-URL binding, loopback HTTP upload
(`Tests/fake_provider.py` and `Tests/fixtures/speech.wav`, checking WAV for
Custom and M4A for OpenAI/OpenRouter), loopback WebSocket
streaming, streaming and post-processing excluding each other (new settings
refused, an older file read as streaming only), cancellation and mid-recording settings-change guards, error codes
without leaking provider bodies, endpoint overrides with a key per address,
`postprocess` against the fake provider's chat route, `modes` (what each mode
sends, Amend and Replace changing only Default, editing a copy with a `$VISUAL`, the selected mode and per-app rules,
and Verbatim sending nothing), opt-in usage records
for upload, streaming and post-processing with `ouvi usage`, `price` and
`clear`, `transcripts list`,
`show` and `edit` with a rename-saving `$VISUAL`, and `uninstall --yes`
(which removes the default transcripts folder and every saved key but leaves a
folder the user chose), then re-verifies the seal.

Linux static checks are not native build, render, interaction, or physical-Mac
acceptance evidence. Hosted macOS CI runs verify compilation, unit tests and
loopback smoke behavior, not physical microphones, TCC grants across rebuilds
(Microphone, and Accessibility for into-app delivery), pasting or typing into
real apps,
global shortcut edge cases (Secure Input, full-screen Spaces, multiple
displays), live provider calls, or second-device Universal Clipboard locality.

Do not add real user audio, transcripts, or live API keys to fixtures, logs, or
CI artifacts. This is a public repository: GitHub Actions logs and artifacts are
public.

## CI and release workflow

`.github/workflows/ci.yml` runs on `push` and `pull_request` across `macos-15`
(pinned to `/Applications/Xcode_16.4.app/Contents/Developer`) and `macos-26`
(runner default Xcode). Neither follows `macos-latest`. GitHub's runner images
are mutable: record OS, architecture, Xcode, Swift, and `HEAD` in the run logs
rather than claiming an immutable OS pin.

A release has three stages, described in `docs/RELEASING.md`: the Release
workflow tests the tag, the build Mac signs and notarizes it into a draft, and
the Publish workflow checks and publishes that draft.

`.github/workflows/release.yml` runs when a `vX.Y.Z` tag is pushed. Its one
job, `package` (`macos-26`, runner default Xcode), builds ad hoc with
`OUVI_VERSION=X.Y.Z`, runs `Tests/unit.sh` and `Tests/smoke.py`, packages
`ouvi-X.Y.Z.zip` (`ditto -c -k --keepParent`) and `ouvi-X.Y.Z.dmg`
(`hdiutil`; `ouvi.app` plus an `Applications` link) with `.sha256` files the
way `scripts/release.sh` does, and runs `Tests/check-release.sh` on them. It
uploads and publishes nothing.

`scripts/release.sh X.Y.Z` runs on the build Mac (Amp runner
`op-dirac-amp-app`, which holds the Developer ID certificate, the App Store
Connect key and the `signing-demo` notarytool profile). It builds the pushed
tag from a clean worktree with `OUVI_SIGN_IDENTITY` set to the team's one
Developer ID Application identity, notarizes the app (`notarytool submit
--wait`), staples it, packages the zip and a Developer ID signed DMG,
notarizes and staples the DMG, runs `codesign --verify --deep --strict`,
`stapler validate`, `spctl --assess` and `Tests/check-release.sh … 3PTG9HCAYZ`,
then uploads the four files to a draft release `vX.Y.Z` titled `ouvi X.Y.Z`
whose notes end in ``sha256 `<zip hash>` ``, after a ``DMG sha256 `<hash>` ``
line, and dispatches `publish.yml`. Build the release with Xcode 26 or later
so macOS 26 and later get Liquid Glass.

`.github/workflows/publish.yml` (`workflow_dispatch` with a `tag` input,
validated before use and passed through `env`) has four jobs. `fetch`
(`ubuntu-24.04`, `contents: write` because only a writer can read drafts,
plus `actions: read`) requires a passing Release run for the tag's commit and
copies the draft's files to an artifact. `check` (`macos-15`, read-only,
checks out the tag) runs `Tests/check-release.sh` with team `3PTG9HCAYZ`:
besides the checksums, zip layout, version, bundle identifier, seal, macOS
15.3 deployment target, the helper running through a bin link, and the DMG's
contents, it requires Developer ID signatures from that team with the
hardened runtime, the microphone entitlement, stapled tickets, and `spctl`
reporting `source=Notarized Developer ID` for the quarantined app and the
DMG. `publish` (`ubuntu-24.04`, `contents: write`) publishes the draft only if
its files are byte-identical to the checked ones. `confirm` (`macos-15`,
read-only) downloads the public files and runs the same check. If `check`
waits for a `macos-15` runner until GitHub cancels it, rerun the workflow.

The cask in `mattjmcnaughton/homebrew-tap` downloads
`releases/download/vX.Y.Z/ouvi-X.Y.Z.zip` and installs `ouvi.app` from its
root, so keep that name and layout. This repository does not write the cask:
update its `version` and `sha256` (from the `.sha256` asset or the notes' last
line) after `confirm` passes. To cut a release, tag a commit on `main` that
passed CI, push the tag, wait for the Release run to pass, then run
`scripts/release.sh X.Y.Z` on the build Mac. Edit the notes afterwards to add
a summary of what changed.

Workflow security rules:

- Pin all third-party actions to full commit SHAs.
- Set `persist-credentials: false` on checkout.
- Keep token permissions read-only (`permissions: contents: read`). The one
  exception is `publish.yml`'s `fetch` and `publish` jobs, which get
  `contents: write` to read and publish the draft (and `fetch` gets
  `actions: read` to see the Release run). They check out no code and run no
  repository scripts; the read-only `check` job does the checking.
- No Apple credentials in GitHub: no certificates, `.p8` keys, notary
  profiles or their IDs in secrets, variables, logs or artifacts. Signing and
  notarization happen only on the build Mac.
- Set explicit job timeouts and use a throwaway unlocked Keychain.
- No secrets, other write token permissions, arbitrary shell inputs (the
  one dispatch input, `publish.yml`'s `tag`, must match `vX.Y.Z` before use),
  `pull_request_target`, deployment beyond publishing a checked draft, or real
  user fixtures.

Pushing, tagging or publishing releases, updating the Homebrew cask, and
manually dispatching remote workflows require explicit owner permission.
Running `scripts/release.sh` publishes a release once `publish.yml` passes.
