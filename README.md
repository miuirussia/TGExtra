# TGExtra

A tweak for Telegram on iOS by **KDevLab**, based on an idea by **Chocolatefluffy**.

Open **Telegram Settings → TGExtra**, below **My Profile** or Swiftgram's settings.

## Screenshots

![Screenshot 1](Screenshots/1.png)
![Screenshot 2](Screenshots/2.png)

## Features

- Remove ads in chats, channels and both News feeds, and disable iOS content restrictions.
- Ghost Mode: hide online status, typing and activity indicators. Control message,
  discussion, reaction, mention and story read receipts, including secret-chat reads.
- Keep voice and round-video playback hidden, or mark chats read only after replying.
- Set typing and read-receipt exceptions for users, groups and channels.
  Online status stays hidden for everyone.
- Save protected content and forward photos, videos, documents, audio and voice
  messages as new copies, preserving formatting, captions and albums.
- Save purchased and secret-chat photos and videos from the gallery.
- Ignore copy protection in private chats.
- Keep deleted messages and messages with auto-delete timers. Configure chat-type
  filters and per-chat exceptions under **Message History → Chat Rules**.
- Show deletion notices: tap to open the chat, swipe up to dismiss, or hold to disable.
- View edit history by tapping the pencil beside a message.
- Browse deleted and edited messages in a local journal, filtered by event type and account.
- Log changes to other users' names, usernames and profile photos under **Profiles**.
- Keep received deleted stories until their original expiry.
- View disappearing media without starting its timer.
- Allow screenshots in secret-chat galleries and disable screenshot notifications.
- Send trimmed video audio as a voice message, or convert selected audio files to
  AAC voice messages with a waveform.
- Forward ordinary messages without the original author header by default.
- Send videos as round messages: a centered square crop, up to 60 seconds of the
  selected trim. Enable **Video to Round Message** to show the preview button.
- Save high-frame-rate videos and stories to Photos at 30 fps in H.264/AAC.
  Videos at 24/30 fps are unchanged.
- Fix the Files picker and clean up temporary upload and conversion files.
- Set a fake location using the map, address search or coordinates.
- Choose from ten interface languages; export and import settings as JSON.
- Disable double-tap reactions; hide proxy sponsor chats and PSA banners.
- Confirm outgoing audio and video calls.
- Change the account's **Content Access → Sensitive Content** setting where Telegram allows it.
- Open News on the **Added** tab by default (requires a restart).
- Show a mutual-contact icon and a copyable ID in profiles.
- Hide the voice/round-video recording button (requires a restart).
- Enable local Swiftgram Pro features when building an IPA.

New features default to off. Updates preserve existing preferences.

## Installation and compatibility

[Releases](https://github.com/miuirussia/TGExtra/releases) include rootful, rootless
and roothide DEBs and matching `.ipatch` files. Install the DEB on a jailbroken
device, or patch an IPA as described below.

Tested builds: **Telegram 13.5 (37946)** and **Swiftgram 13.5.1 (372)**.
Rust MTProto clients need a matching patch profile. Secret-chat deletion and timer
protection require an IPA patched with the arm64 profiles. Privacy and message
protection require the app's TLS1 v3 schema.

**Message Data → Debug Log** shows schema and hook status. Swiftgram may report
its copy-protection UI hook as unavailable while protocol protection still works.
See [Patches/README.md](Patches/README.md) for profile details.

Restart Telegram after an update to refresh iOS content restrictions. After
changing private-chat copy protection, reopen the other person's profile.

### Patching an IPA

Download a TGExtra `.ipatch` from [Releases](https://github.com/miuirussia/TGExtra/releases)
or the [prerelease](https://github.com/miuirussia/TGExtra/releases/tag/prerelease).
It includes the matching DEB. Use an original, decrypted IPA of a supported client.

Download the `ipatch` CLI; no sign-in is required:

| Platform | Download |
| --- | --- |
| macOS Apple Silicon | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/darwin-arm64) |
| macOS Intel | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/darwin-amd64) |
| Linux x86_64 | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/linux-amd64) |
| Linux ARM64 | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/linux-arm64) |

Save it as `ipatch` and replace the filenames below with your downloads:

```sh
chmod +x ipatch
./ipatch -apply -ipa Telegram.ipa -package TGExtra.ipatch -output Telegram-TGExtra.ipa
```

To preview the changes:

```sh
./ipatch -dry-run -explain -ipa Telegram.ipa -package TGExtra.ipatch
```

The output IPA has an ad hoc signature. Sign and install it with your sideloading
tool. Add `-sideload` to the patching command if you need sideload compatibility.

### Notification and Swiftgram share extensions

Jailbreak packages install `TGExtraExtension.dylib` using an extension filter.
For IPA builds, install it before final signing. Extract the patched IPA, then run:

```sh
unzip Payload/Telegram.app/TGExtraExtensionInstaller.zip -d /tmp/TGExtraExtensionInstaller
python3 /tmp/TGExtraExtensionInstaller/install.py --app Payload/Telegram.app
```

Substitute the actual app directory for Swiftgram. Repackage, then sign the dylibs,
extensions and app with the same signer.

Notification history needs a shared App Group entitlement in the app and notification
extension. Use `--app-group group.example` to select a group already entitled in
both. The installer cannot grant missing entitlements.

Notification protection covers direct Postbox deletions, including `MESSAGE_DELETED`
push notifications, on supported builds. If the account cannot be identified, the
schema is unsupported or the capture queue is full, Telegram handles the notification
normally. Clearing the message database also clears pending notification captures.
Very old messages may lose timer protection in the notification extension after its
timer cache is evicted; timer markers saved by the main app remain available.

The Swiftgram share extension decodes supported photo thumbnails at the requested
size to reduce memory use.

### Swiftgram Pro

Enable the optional **Swiftgram Pro** component when building the IPA:

```sh
./ipatch -apply -ipa Swiftgram.ipa -package TGExtra.ipatch \
  -feature TGExtra.ipatch:swiftgram-pro -output Swiftgram-TGExtra.ipa
```

Use the same package path for `-package` and the prefix of `-feature`. The option
is off by default. To disable it, rebuild from the original IPA with the option off.

This enables local Pro features only. Telegram Premium and server services are
not included. New accounts need one online launch to initialize their status.
Unsupported clients fail the build.

Support Swiftgram's author by purchasing Pro officially.

## Limitations

### Privacy

Telegram acknowledges mentions, reactions and media playback together for each
message. Hiding one can suppress the others. If TGExtra cannot identify the message
or account, content-privacy and disappearing-media protection block the receipt.
Disappearing-media protection takes priority over Ghost Mode exceptions.

**Read on Reply** requires Ghost Mode. After a successful reply, it releases history
receipts queued during the current launch for the same account and chat; discussion
reads also need a matching thread. Failed and scheduled sends do not release reads.
Playback and story receipts follow their own settings. Disabling the mode clears
its queue.

On Rust MTProto, hiding activity requires a network connection: suppressed requests
are replaced with `help.getNearestDc`.

Call confirmation covers supported profile and message-redial actions. Call-history
and whole-bubble actions that use unhooked Swift paths are not covered.

### Saving and forwarding

Protected forwarding downloads and uploads a copy without the original author.
You need access to the source, permission to send in the destination and temporary
disk space. If TGExtra cannot determine the source's protection, forwarding fails.
Polls, stickers, custom emoji media, paid or disappearing media, rich-message bodies
and some forwarding options are unsupported. Unprotected messages use ordinary
forwarding.

To save purchased or secret-chat media, enable **Save Protected Content** and tap
the gallery's top-right download button. Keep the gallery open until it finishes.
Purchased media must be unlocked; if its file reference has expired, reopen the
purchase and retry. Errors appear in **Message Data → Debug Log**. The setting also
allows screenshots of purchased media.

Secret media is saved from Telegram's decrypted cache. Enable **View Disappearing
Media Freely** before opening timed media to prevent its countdown from starting.

**Audio File to Voice Message** asks how to send audio selected in Files. Conversion
to M4A/AAC starts after you choose voice messages. Other documents in a mixed
selection remain files. Unsupported audio or a conversion failure cancels the
selection. This setting requires a relaunch and is unavailable in secret chats.
Video-to-round conversion is also unavailable in secret chats. Conversion cannot
undo slow motion already rendered into a video.

**Forward Without Author** uses Telegram's `drop_author` option for ordinary
forwards. Protected messages are sent as downloaded copies.

Deleted-story protection keeps only stories received while enabled, until their
original expiry. Restored stories show a deletion mark; their media must still be
available from Telegram or the local cache.

### Message history

Edit history saves other people's messages received while enabled, including
formatting and attachment changes. Versions TGExtra never received are not saved.
Each message keeps its first version and up to 19 recent revisions,
separately for each account. Removed words appear red and struck through; added
words appear green and underlined. Attachment files are not saved.

Deletion recovery needs a previously saved message snapshot. Attachments must
remain on the server or in Telegram's cache. In secret chats, **Save Deleted
Messages** blocks the other participant's deletion and history-clearing commands
on your device. You can still clear history yourself.

**View Disappearing Media Freely** and **Save Auto-Delete Messages** prevent local
expiry. Existing secret-chat countdowns continue, but expired messages remain while
protection is enabled. After disabling it, active accounts delete them within
30 seconds; inactive accounts do so when opened. Existing cloud auto-delete timers
are not removed.

History is stored locally in SQLite and survives updates. The journal holds up to
2,000 events across accounts. Timestamps record when TGExtra detected a change.
Profile history starts with the first observed user object; photo entries record
the change, not the image.

When a deletion's chat type is unknown, Anti-Revoke keeps the message if any
possible chat type is protected. Notices require all possible types to be enabled.
Unknown peers cannot match a per-chat exception. Timer protection is independent
of Anti-Revoke exceptions.

### Settings and cleanup

Use **Transfer Settings → Export Settings** to save `TGExtra-settings.json`, or
**Import Settings** to review and apply a file. Transfers include Ghost Mode
exceptions, labels and fake-location coordinates. They exclude message history,
Telegram settings and the account's server-side sensitive-content setting.
Relaunch Telegram after importing settings.

Open the account while online before changing **Sensitive Content**. Telegram may
disallow changes; failed requests restore the last confirmed value.

**Message Data → Force Clear Temporary Files** removes picker files, converted
media, temporary exports and legacy logs. Wait for sends, conversions and saves
to finish first. Settings, message history and forward-recovery data are kept.
Interrupted exports are also cleaned up at the next launch.

**Message Data → Clear Message Database** removes histories, snapshots, journals,
cached stories and deletion/timer markers for all accounts. It also deletes messages
retained by protection from Telegram's local history. Inactive accounts are cleaned
when opened. Other messages, settings and forward-recovery data are kept.
Clearing only the journal preserves edit history and retained messages.

## Building

Build with Theos and an iOS SDK:

```sh
make package
```

To run the checks and build arm64 DEBs and iPatches for all three jailbreak schemes
on macOS with Xcode:

```sh
brew install make ldid
./build-arm64.sh
```

On first use, the script downloads `waruhachi/theos` and `waruhachi/sdks` from `main`.
Set `THEOS=/path/to/theos` to use an existing installation. Output goes to
`packages/arm64/`.

Remove compiler caches, Theos intermediates and generated patch binaries with:

```sh
bash Tools/clean.sh
```

Cleanup preserves SDKs, Theos, research drafts and `packages/`, including original
IPAs. Run it after builds and tests finish. Rebuild patch binaries with
`python3 Tools/build_payloads.py` or `bash Tests/run.sh`.

Update client patches from decrypted IPAs in `packages/`:

```sh
python3 Tools/update_patches.py
```

Add `--check` to compare without writing, or `--engine /path/to/ipatch` to validate
with the engine. See [Patches/README.md](Patches/README.md#generating-a-profile)
and the update guides: [English](Patches/UPDATING.en.md) · [Русский](Patches/UPDATING.ru.md).

After editing translations, regenerate embedded fallbacks:

```sh
python3 generate_langs.py
```

Update typed policy views and the test schema from a decrypted IPA:

```sh
python3 Tools/update_telegram_api.py packages/Telegram_v13.5.ipa
```

After adding API types in `Sources`, regenerate views from the existing fixture:

```sh
python3 Tools/update_telegram_api.py
```

The test schema lives in `Tests/Fixtures`; the tweak reads the installed app's schema
at runtime. Message policies are in
[MessagePatches.swift](Sources/tgapi/TL/MessagePatches.swift), revision storage in
[MessageHistory.swift](Sources/tgapi/MessageHistory.swift).

## Checks

Run protocol and regression tests on macOS:

```sh
bash Tests/run.sh
```

Tests run on Intel and Apple Silicon. UIKit checks need the Mac Catalyst SDK;
Logos hooks need the Logos preprocessor. Tests that execute arm64 code need
Apple Silicon.

Downloader diagnostics and benchmarks:

```sh
python3 Tests/paid_media_download.py --sanitize
bash Tests/run.sh --benchmark
bash Tests/run.sh --native-benchmark
```

Compile the menu and hooks for arm64/arm64e against iOS 16.5:

```sh
docker build -f Tests/Dockerfile -t tgextra-menu-tests .
docker run --rm -v "$PWD:/work:ro" tgextra-menu-tests
```

Video export checks require macOS and FFmpeg:

```sh
bash Tests/story_video_export.sh
bash Tests/round_video_export.sh
```

Set `THEOS` or `LOGOS_PL` to include Photos hook checks, or pass a video path to
test your own sample.

## Releases

Versions use the Telegram version's digits followed by a revision: Telegram 13.5
uses `1.3.5-N`, with the Git tag `v1.3.5-N`.

Pushes to `main` publish to `prerelease` after checks pass. Tags publish versioned
releases. Each `.ipatch` contains a matching DEB and client profiles. The workflow
needs `GITHUB_TOKEN` release permissions.

## Acknowledgements

Some features and the menu are adapted from the **mxgram / Mx** fork. Protocol and
hook implementations refer to the official
[Telegram-iOS sources](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f).

TGExtra is not affiliated with Telegram. Use at your own risk.
