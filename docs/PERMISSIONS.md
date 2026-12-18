# Permissions

ouvi needs one macOS permission to work: the **microphone**. You also allow it
past Gatekeeper once, because it isn't notarized yet. Everything else here is
optional or only shows up after an update.

| Permission | Needed? | Where you grant it |
| --- | --- | --- |
| [Gatekeeper first launch](#gatekeeper-first-launch) | Once per install | System Settings › Privacy & Security › Security |
| [Microphone](#microphone) | Yes | System Settings › Privacy & Security › Microphone |
| [Keychain](#keychain) | Only if you save an API key | A Keychain prompt, after updates |
| [Open at login](#open-at-login) | Optional, off by default | System Settings › General › Login Items |
| [Accessibility](#accessibility) | Optional, only for Dictate into apps | System Settings › Privacy & Security › Accessibility |

ouvi doesn't ask for [anything else](#what-ouvi-doesnt-ask-for). Screenshots
are from macOS 27, except where a section says otherwise. Earlier versions
look slightly different but use the same steps.

<!-- The app links to these section anchors. Keep the headings as they are. -->

## Gatekeeper first launch

**What it's for.** macOS blocks apps from the internet until Apple has checked
them, a process called notarization. ouvi is signed on the build machine
("ad hoc") instead of with an Apple Developer ID, so Apple hasn't checked it.
You approve it once yourself.

**When it happens.** The first time you open ouvi after installing it.

**How to allow it.**

1. Open ouvi. macOS shows **"ouvi" Not Opened**. Click **Done**, not Move to
   Trash.

   ![The "ouvi" Not Opened dialog with Move to Trash and Done buttons](media/permissions/gatekeeper-not-opened.png)

2. Open **System Settings › Privacy & Security** and scroll down to
   **Security**. Next to **"ouvi" was blocked to protect your Mac**, click
   **Open Anyway**.

   ![The Security section of Privacy & Security, showing "ouvi" was blocked to protect your Mac with an Open Anyway button](media/permissions/gatekeeper-open-anyway.png)

3. macOS asks **Open "ouvi"?** Click **Open Anyway** again.

   ![The Open "ouvi"? dialog with Move to Trash, Open Anyway and Done buttons](media/permissions/gatekeeper-open-dialog.png)

4. Enter your Mac's administrator name and password, then click **OK**.

   ![A dialog asking for an administrator's name and password to continue with Privacy & Security](media/permissions/gatekeeper-admin-password.png)

**Or with one command.** Before you open ouvi the first time, run this in
Terminal instead of the steps above:

```sh
xattr -dr com.apple.quarantine /Applications/ouvi.app
```

This removes the "downloaded from the internet" mark that makes Gatekeeper
check the app. Run it only on a copy of ouvi you installed yourself from
Homebrew or built from source.

**How to check it.** If ouvi's ring appears in the menu bar, it's allowed. If
macOS blocks a new version after an update, repeat these steps.

**What breaks without it.** ouvi doesn't open at all.

## Microphone

**What it's for.** ouvi records your voice so your speech-to-text provider can
turn it into text. It records only after you press **Record** or hold the
record shortcut, keeps the audio in memory, and never saves it to disk. While
it records, ouvi's ring in the menu bar turns red and macOS shows its own
microphone indicator.

**When ouvi asks.** The first time you press Record or the record shortcut.
macOS shows its own prompt with ouvi's explanation. Click **Allow**.

![macOS asking: Allow "ouvi" to access your microphone? ouvi sends audio to your transcription provider when you stop recording, or as you speak if you turn on streaming. It never saves recordings.](media/permissions/microphone-prompt.png)

**If you clicked Don't Allow.** ouvi shows **Microphone access is off**.

![ouvi's popover saying Microphone access is off, with Back and Microphone Settings buttons](media/permissions/microphone-off.png)

1. Click **Microphone Settings**, or open **System Settings › Privacy &
   Security › Microphone**.
2. Turn on **ouvi**.

   ![The Microphone list in System Settings with ouvi switched on](media/permissions/microphone-settings.png)

3. macOS says ouvi won't have access until it quits. Click **Quit & Reopen**.

   ![macOS saying "ouvi" will not have access to your microphone until it is quit, with Quit & Reopen and Later buttons](media/permissions/microphone-quit-reopen.png)

**How to check or revoke it.** Use the same switch in **System Settings ›
Privacy & Security › Microphone**. If you turn it off while ouvi is recording,
the recording stops. To make macOS ask again from the start, run:

```sh
tccutil reset Microphone com.mattjmcnaughton.ouvi
```

**After an update.** macOS ties the permission to the exact build it approved,
and each ouvi build is signed separately, so macOS may ask again after you
update or rebuild ouvi. Click **Allow** again.

**What breaks without it.** ouvi can't record, so it can't dictate. Settings,
transcript history and the command line (`ouvi transcribe`, which reads a
file) still work.

## Keychain

**What it's for.** ouvi saves your provider API keys in your login Keychain,
the macOS store for passwords, under names starting with
`com.mattjmcnaughton.ouvi.api-key`. Only the small helper inside the app
(`Contents/Helpers/ouvi`) reads them, right before it contacts your provider.
This isn't a Privacy & Security permission, and you never grant it in System
Settings.

**When macOS asks.** When you save a key, macOS records which build of ouvi's
helper may read it without asking. That is the exact helper binary, since ouvi
is signed ad hoc. After you update or rebuild ouvi, the new helper is a
different binary, so macOS asks whether ouvi may use the saved key. The prompt
usually appears the next time you record, or as soon as ouvi starts if you use
a Custom address.

**How to allow it.** Enter your login password and click **Always Allow**. That
lets this build read the key until the next update. **Allow** works only once.

**If you clicked Deny.** ouvi shows **Check your API key**. Record again to get
the prompt again, or replace the key in **Settings › Speech** (or **Post-processing**).

**How to check or revoke it.** Open the **Keychain Access** app and search for
`com.mattjmcnaughton.ouvi`. The **Access Control** tab of each item lists the
apps that may read it. To delete keys, use **Remove** in ouvi's Settings, or
from Terminal:

```sh
ouvi key remove openai          # or openrouter, custom; add --post-processing for that tab's key
ouvi key none custom            # the saved Custom address takes no key
ouvi uninstall --yes            # removes every key ouvi saved, plus settings and logs
```

Neither revokes the key at your provider. Do that on the provider's website.

**What breaks without it.** ouvi can't send your key, so providers that need
one (OpenAI, OpenRouter) refuse the request and ouvi shows **Check your API
key**. A Custom server that needs no key works with no key saved. Once any
Custom address has a key, choose **No key** for each keyless one in
**Settings**; ouvi records that choice in the Keychain for that one address.

## Open at login

**What it's for.** It starts ouvi when you log in, so the record shortcut works
without opening ouvi first. It's **off** by default.

**When ouvi asks.** Only when you turn on **Open at login** in ouvi's
**Settings › General**. ouvi applies it right away; there's no Save step.

![ouvi's Settings with Open at login switched on](media/permissions/login-toggle.png)

macOS then lists ouvi in **System Settings › General › Login Items** under
**Open at Login**, and in the background list below it (**Background App
Activity**, or **Allow in the Background** on older macOS). Keep ouvi switched
on there.

![The Login Items pane listing ouvi under Open at Login](media/permissions/login-items.png)

**If ouvi says "Allow ouvi in Login Items to finish."** You or macOS turned ouvi
off under background activity. Turning it off there also quits ouvi. Click
**Open Login Items**, turn ouvi back on, then open ouvi again.

![ouvi's Settings showing Open at login with the note Allow ouvi in Login Items to finish and an Open Login Items button](media/permissions/login-approval.png)

**How to check or revoke it.** Turn off **Open at login** in ouvi's Settings.
Removing ouvi from System Settings works too. Before you uninstall, run:

```sh
/Applications/ouvi.app/Contents/MacOS/ouvi --unregister-login-item
```

Only the app itself can remove its login item, so do this before you delete it.

**What breaks without it.** Nothing. You open ouvi yourself after logging in.

## Accessibility

> **Only for Dictate into apps.** ouvi never asks for Accessibility unless you
> turn that feature on. Versions before Dictate into apps never ask for it.

**What it's for.** **Dictate into apps** is an optional second shortcut
(⌃⌥⇧Space by default) that puts the transcript straight into the text field
you were typing in. To do that, ouvi needs to know which field has focus and
to press ⌘V or type the words for you. macOS allows that only for apps you
trust with Accessibility.

ouvi uses it only for that shortcut. It reads which field has focus and
whether it's a password field, never the field's text. It never presses
Return, and it skips password fields. Recording, review, Copy and the regular
record shortcut don't use Accessibility.

**When ouvi asks.** Only after you turn on **Dictate into apps** in
**Settings › Shortcuts**. ouvi shows **Needs Accessibility** with an
**Allow…** button. If you press the into-app shortcut before allowing it, ouvi
shows **Allow ouvi to paste** with an **Open Accessibility** button.

![ouvi's Shortcuts settings with Dictate into apps on, showing Needs Accessibility and an Allow button](media/permissions/accessibility-setting.png)

**How to allow it on macOS 15 and 26.** (Screenshots from macOS 26.)

1. Click **Allow…**. ouvi adds itself to **System Settings › Privacy &
   Security › Accessibility**, switched off, and opens that page.
2. Turn on **ouvi**.

   ![The Accessibility list with ouvi switched off](media/permissions/accessibility-macos26-list.png)

3. Enter your password and click **Modify Settings**.

   ![Privacy & Security asking for your password to modify system settings](media/permissions/accessibility-macos26-password.png)

**How to allow it on macOS 27.** macOS 27 moved this permission. Its
Accessibility page now lists only assistive apps such as screen readers;
apps that control other apps live in **System Settings › Privacy & Security ›
System & App Protection Override**, which **Allow…** opens.

1. Click **+** below the list, then choose **ouvi** under **Recently
   Requested**.

   ![The add menu with Choose App and ouvi under Recently Requested](media/permissions/accessibility-macos27-add.png)

2. macOS asks how much ouvi may control. **Choose Apps** limits ouvi to the
   apps you list, such as your editor and chat app. **Override System
   Protections** lets it control every app.

   ![macOS asking Choose Apps for "ouvi" to Control, with Override System Protections, Cancel and Choose Apps buttons](media/permissions/accessibility-macos27-choose-apps.png)

3. Add at least one app, click **Done**, and enter your password if macOS
   asks.

These steps were captured on macOS 27.3. We haven't yet confirmed that
Dictate into apps works with **Choose Apps**. If
it doesn't paste into an app you listed, use Override System Protections
instead.

**Allow it to control the computer too.** Pressing ⌘V or typing for you needs
a second permission: macOS must also let ouvi send keystrokes. Without it,
macOS silently drops ouvi's keystrokes. Once Accessibility is on, ouvi asks
for this the next time you click **Allow…** or press the into-app shortcut.
Depending on your macOS version, ouvi appears for it in Accessibility or in
**Privacy & Security › Input Monitoring**. Turn ouvi on wherever macOS shows
it. ouvi shows **Accessibility allowed** only when it has both.

**How to check or revoke it.** In ouvi, **Settings › Shortcuts** shows
**Accessibility allowed** or **Needs Accessibility**, with a **How to allow
it** link to this section. To revoke it, turn ouvi
off in System Settings or remove it with **−**, or run:

```sh
tccutil reset Accessibility com.mattjmcnaughton.ouvi
```

Turning off **Dictate into apps** also stops ouvi from using the permission.

**After an update.** As with the microphone, macOS ties the permission to the
build it approved. If Dictate into apps stops working after an update even
though ouvi is still switched on, remove ouvi from the list and allow it again.

**What breaks without it.** Only Dictate into apps. The into-app shortcut
doesn't record and shows **Allow ouvi to paste** instead. Everything else
works.

## What ouvi doesn't ask for

- **Input Monitoring, to read keys.** The global shortcuts use a macOS
  hot-key API that reports only ouvi's own key combinations, so ouvi never
  sees other keys. (Dictate into apps may list ouvi under Input Monitoring,
  because macOS files the permission to send keystrokes there on some
  versions. ouvi sends keys but never reads them.)
- **Screen Recording, Contacts, Location, Camera, Notifications.** Not used.
- **Files and folders.** ouvi's settings, logs and default transcript folder
  live in your home folder outside Desktop, Documents and Downloads, which
  need no permission. If you point **Save transcripts to disk** at a folder
  inside one of those, or in iCloud Drive, macOS may ask to let ouvi access it.
- **Local network.** ouvi talks to OpenAI, OpenRouter, or the Custom address
  you enter. If that address is another device on your local network, macOS
  may ask to let ouvi find devices on your network. A server on this Mac
  (`localhost`) needs no permission.

See the [security and privacy audit](SECURITY-PRIVACY-AUDIT.md) for what ouvi
sends, stores, and logs.
