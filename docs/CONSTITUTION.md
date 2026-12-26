# ouvi Constitution

Adopted: 2026-12-17

ouvi is a privacy-conscious macOS menu bar dictation application for dictating
spoken instructions to coding agents, using a transcription provider the user
chooses and configures. These principles govern its design and development. They
are obligations, not certification that the current implementation satisfies
them.

## 1. Explicit, user-configured transcription

ouvi sends audio only to the transcription provider the user configures (OpenAI,
OpenRouter, or a custom OpenAI-compatible URL), and only when they stop
recording or as they speak if they turn on streaming. No telemetry, no silent
provider changes, no automatic retries or fallbacks, and no HTTP redirects.

Optional vocabulary terms leave the Mac only when separately enabled. API keys
live in the macOS login Keychain, never in the settings file, process arguments,
or logs. Changing a custom provider's base URL must never inherit a key saved
for another address.

## 2. No application-maintained content history

ouvi must not persist captured recordings or transcripts by default, including
through logs or diagnostics. Captured audio is held in memory only. Existing
audio files supplied to the CLI are user-owned inputs, not recordings for ouvi
to delete.

Provider, clipboard, and destination-application retention are separate
boundaries that must be documented. API keys, vocabulary, provider error bodies,
and other sensitive configuration must not leak through error messages or
diagnostic logs.

## 3. User-controlled delivery

ouvi must never automatically submit text or press Enter, and it must never
deliver text anywhere the user did not explicitly choose. By default,
transcripts land in the review editor with explicit Copy, Cut, and Dismiss
controls rather than pasting automatically or stealing focus.

Into-app delivery is the one exception, and it is opt-in and off by default.
When the user turns it on, a separate global shortcut may put that dictation's
transcript into the text field that had focus when the shortcut was pressed,
by pressing ⌘V or typing synthetic text. ouvi must deliver nothing if that
field no longer has focus, if secure input (a password field) is active, or if
no text field had focus; the transcript then lands in the review editor with
the reason. The record shortcut and Record button keep their review-only
behavior. Delivery must never press Return, Enter, or Tab, and must never read
the destination field's contents. A paste may borrow the clipboard only for
that paste, writing with `currentHostOnly`, and puts the user's earlier
contents back unless something else wrote to it in the meantime.
Besides whether that field has focus, ouvi may ask it only where its text
cursor is on screen (the selection's range, and the position and size of that
range, of the characters beside it and of the field; never text), to place the
recording indicator there. That read is opt-in as well: it may happen only
during an into-app dictation, and only while the user has turned on showing
the indicator at the text cursor, a setting that is off by default. With the
setting off, ouvi must never make it.

Explicit Copy and Cut writes must disable Universal Clipboard sharing using the
macOS `currentHostOnly` option. This does not prevent local clipboard managers
or destination applications from retaining or independently transmitting text;
ouvi must not claim otherwise.

## 4. Cancellation prevents delivery

A cancelled request must not subsequently display, copy, or deliver its result.
This remains true if the helper or provider completes after cancellation, or if
settings change during recording (which must never redirect an already recorded
utterance). Cancellation cannot undo delivery already initiated.

## 5. Networking and credentials stay in the helper

All provider networking and Keychain access run in a short-lived paired helper
(`Contents/Helpers/ouvi`), not in the long-lived menu bar process. A helper or
provider failure must not crash the macOS application or corrupt request state,
and no background server stays running after a request finishes.

## 6. Privacy and dependency claims require evidence

ouvi builds directly with `swiftc` against Apple system frameworks, with no
third-party runtime packages. Any proposed dependency requires owner approval
and a privacy review covering transitive dependencies, binary linkage,
networking, and local writes.

Evidence must distinguish source inspection, loopback or hosted CI checks, and
physical-Mac observation. Finite tests must not be presented as absolute privacy
or platform guarantees.

## 7. Native macOS only

ouvi is a small, Swift-only Apple Silicon macOS application (macOS 15.3+) built
with `swiftc` and system frameworks. Keep the app native to macOS conventions
(system colors, materials, standard controls, and Microphone-only permissions
by default) rather than adding cross-platform layers or build frameworks.
Accessibility may be requested only when the user turns on into-app delivery
(§3), and may be used only during an into-app dictation: to deliver its text
and, only while the user has turned on showing the recording indicator at the
text cursor (§3), to place it there. Nothing else may depend on it. Every
other feature must work, and ouvi must stay fully usable, without it.

## Governance

These principles were adapted from Hagig's constitution when ouvi was extracted
as a standalone Swift-only application.

Changes to their meaning require explicit project-owner agreement. Record the
date and rationale of an amendment here. Do not silently weaken a principle to
match existing code; identify the conflict and resolve it explicitly.

Implementation plans and reviews must identify relevant principles and the
evidence needed to check them. Document unverified behavior and platform-testing
limitations rather than treating a written policy as executable enforcement.

### Amendments

- 2026-12-18, agreed by the project owner: §3 and §7 allow opt-in into-app delivery through a separate shortcut,
  with Accessibility requested only for it. Rationale: pasting into the
  focused field is the main workflow gap compared with other dictation apps,
  and a separate, off-by-default shortcut keeps review as the default path and
  keeps every other feature free of Accessibility.
- 2026-12-26, agreed by the project owner on condition that it is opt-in:
  §3 and §7 allow an into-app dictation to ask the focused field where its
  text cursor is on screen, to place the recording indicator beside it, only
  while the user has turned on showing the indicator at the text cursor.
  Rationale: the indicator is most useful where the user is already looking.
  The read is geometry only (the selection's range, and the position and size
  of that range, of the characters beside it and of the field; never the
  field's text), happens only during an into-app dictation, and needs no
  permission beyond the one into-app delivery already has. The setting is off
  by default: until the user turns it on, ouvi never makes the read and the
  indicator stays where its Position setting puts it.

## Document ownership

- This constitution owns the governing commitments.
- `README.md` owns the product introduction, installation, and user-facing
  status.
- `AGENTS.md` owns developer commands, architecture boundaries, CI rules, and
  working conventions.
