# TGExtra

A tweak for Telegram on iOS.

Developed by **KDevLab**. Original idea by **Chocolatefluffy**.

Open **Telegram Settings → TGExtra**, below **My Profile** or Swiftgram's settings.

## Screenshots

![Screenshot 1](Screenshots/1.png)
![Screenshot 2](Screenshots/2.png)

## Features

- Disable ads in chats, channels and both News feeds, and remove iOS content restrictions.
- Ghost Mode: hide online status, typing and activity indicators. Control message,
  reaction, mention and story read receipts separately.
- Ghost Mode also covers discussion reads, profile story views, and secret-chat
  typing and history read receipts. Optionally keep voice/round playback hidden
  and mark a chat read only after successfully sending a reply.
- Add Ghost Mode exceptions for typing and read receipts. Online status stays
  hidden for everyone.
- Ghost Mode exceptions also support groups and channels, keeping user, group and
  channel IDs distinct. Existing user exceptions remain valid.
- Save protected content and forward photos, videos, documents, audio and voice
  messages as new copies, preserving formatting, captions and albums.
- Save purchased and secret-chat photos and videos from the gallery.
- Ignore copy protection in private chats.
- Keep deleted messages and messages with auto-delete timers.
- Choose whether Anti-Revoke covers private chats, groups and channels, and exclude
  individual chats in **Message History → Chat Rules** or the journal's context menu.
- Optionally show deletion notices with independent chat-type filters. Tap a notice
  to open the original account's chat, swipe up to dismiss, or hold to disable notices.
- Keep edit history; tap the pencil beside a message to view revisions.
- Browse deleted and edited messages in a local journal, including the time each
  change was detected, with filters by event type and account.
- Log observed changes to other users' names, usernames and profile photos in the
  journal's **Profiles** filter. Photo entries record the change, not the image.
- Keep previously received deleted stories until their original expiry.
- View disappearing media without starting its timer.
- Allow screenshots in secret-chat galleries and disable screenshot notifications.
- Send a video's trimmed audio as a voice message from the video preview.
- Choose whether to send audio selected in Files as ordinary files or AAC voice
  messages with a waveform.
- Forward ordinary messages without the original author header by default.
- Send a video as a round message: centered square crop, up to 60 seconds of the
  selected trim. Enable **Video to Round Message** in media settings to show the
  preview button. Unavailable in secret chats.
  Both conversion buttons also appear in the current media editor. TGExtra routes
  only selected conversions through the legacy-item send adapter and keeps the
  client's editor and built-in round-video mode enabled.
- Save high-frame-rate videos and stories to Photos at 30 fps in H.264/AAC.
  Videos at 24/30 fps are unchanged.
- Fix the Files picker and clear its temporary cache.
- Automatically remove temporary upload sources after Telegram copies them to its media cache.
- Set a fake location on the map, by searching for an address, or by entering coordinates.
- Choose from ten interface languages.
- Export and import TGExtra settings as a JSON file.
- Disable double-tap reactions.
- Hide proxy sponsor chats and PSA banners while retaining Telegram's other suggestions.
- Confirm outgoing audio/video calls through Telegram's shared call manager.
- Change the selected account's server-side sensitive-content setting under
  **Content Access → Sensitive Content**, where Telegram permits it.
- Open News on the **Added** tab by enabling **Added by Default** under
  **Interface and gestures**, then restarting the app.
- Show a mutual-contact icon beside profile names and a copyable profile ID in
  the information block.
- Hide the voice/round-video recording button under **Interface and gestures**.
  Requires a relaunch.
- Enable local Swiftgram Pro features when building an IPA.

New features default to off. Updates preserve existing preferences.

New hooks and protocol behavior are checked against the official
[Telegram-iOS sources](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f),
including NotificationService, Postbox deletion transactions, notification routing, the call manager,
ContentSettings, ManagedProxyInfoUpdates and the ShareItems image-provider contract.

## Installation and compatibility

Releases include rootful, rootless and roothide DEBs and matching `.ipatch` files.
Install the DEB or build an IPA with `ipatch` as described below.
Rust MTProto clients need a matching compatibility profile.

Reference builds: Telegram 13.5 (37946) and Swiftgram 13.5
(370, `app.swiftgram.ios`). Newer builds may need updated profiles or UI hooks.
Privacy and message protection require the app's TLS1 v3 schema.

Secret-chat notification, deletion and timer protection require an IPA built
with the `.ipatch`. The profiles target arm64.

**Message Data → Debug Log** shows schema and hook status. Swiftgram may report
its copy-protection UI hook as unavailable while protocol protection still works.
Profile details: [Patches/README.md](Patches/README.md).

Restart Telegram after installing an update to refresh iOS content restrictions.
After changing the private-chat copy protection option, reopen the other person's
profile to refresh its cached settings.

### Patching an IPA with ipatch

Download a TGExtra `.ipatch` from [Releases](https://github.com/miuirussia/TGExtra/releases)
or the [latest prerelease](https://github.com/miuirussia/TGExtra/releases/tag/prerelease).
Use an original, decrypted Telegram or Swiftgram IPA compatible with the profiles
listed above. The `.ipatch` already includes the matching TGExtra DEB.

The `ipatch` CLI is available directly, **without signing in**:

| Platform | Download |
| --- | --- |
| macOS Apple Silicon | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/darwin-arm64) |
| macOS Intel | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/darwin-amd64) |
| Linux x86_64 | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/linux-amd64) |
| Linux ARM64 | [ipatch](https://ios-patch-engine.kdevlab.com/api/tools/ipatch/linux-arm64) |

Save the binary as `ipatch`, then apply the patch locally (replace the IPA
and package filenames with your downloads):

```sh
chmod +x ipatch
./ipatch -apply -ipa Telegram.ipa -package TGExtra.ipatch -output Telegram-TGExtra.ipa
```

To preview the patch plan before applying it:

```sh
./ipatch -dry-run -explain -ipa Telegram.ipa -package TGExtra.ipatch
```

The resulting `Telegram-TGExtra.ipa` uses ad hoc signing. Sign and install it with
your preferred sideloading tool, then open **Settings → TGExtra**. Add `-sideload`
to the patching command to enable sideload compatibility.

### Notification and Swiftgram share extensions

The DEB also includes a separate, smaller `TGExtraExtension.dylib` and an extension
filter for jailbreak installation. For IPA builds, the packager removes this library
from automatic main-app injection and includes `TGExtraExtensionInstaller.zip` in the
patched app instead. Before final signing, extract the IPA and installer bundle, then run:

```sh
unzip Payload/Telegram.app/TGExtraExtensionInstaller.zip -d /tmp/TGExtraExtensionInstaller
python3 /tmp/TGExtraExtensionInstaller/install.py --app Payload/Telegram.app
```

Use the actual app directory for Swiftgram or other clients. Repackage, then sign
the embedded dylibs, extensions and application with the same signer. The installer
checks the real App Group entitlements; it does not grant missing entitlements.
Notification history needs a shared entitled App Group in the app and notification
extension. `--app-group group.example` selects a group already entitled in both.

Notification network responses use the installed client's TLS1 v3 schema. Original
packets enter bounded, account-isolated queues before rewriting, then enter
TGExtra's existing history store. Recent ordinary history has a separate,
replaceable reservation, and notice-only events have an independent best-effort
queue. Neither consumes protected-original or deletion capacity. Each protected
queue holds up to 128 records/4 MiB. Clearing the message
database clears these queues. Unbound accounts, unsupported schemas, oversized
packets and exhausted/busy protected queues preserve the original client flow.
Large native deletion batches keep all message identities and split their
captures into bounded envelopes; the largest batches use shortened text previews.
The extension preserves Rust MTProto when its loaded framework matches the existing
ABI-5 profile; it does not force the legacy engine.

The reviewed Telegram/Swiftgram 13.5 profiles also intercept direct Postbox
deletions, including `MESSAGE_DELETED` APNs payloads. Scope and exception decisions
use the transaction's actual peer metadata. Deletion events are queued before
the deletion is blocked. These native adapters and the shared call-confirmation
gate require matching framework fingerprints; newer clients need reviewed profiles.
The NSE timer cache retains 8,192 facts. Original packets stay pinned until durable
import; older acknowledged facts may then be evicted. Very old messages whose
native timer attributes were stripped can consequently lose NSE-only timer
classification. The main application's archived timer markers remain available.

In Swiftgram's share extension, supported image-provider requests decode photos at
the requested thumbnail size through ImageIO. Cancellation, fallback to the original
provider and temporary-file cleanup are preserved. Other share-provider paths are
unchanged. Device memory behavior still depends on the client and iOS version.

### Swiftgram Pro

Enable the optional **Swiftgram Pro** component in the TGExtra `.ipatch` when
building the IPA. This option is off by default and available only when building
an IPA. To disable it, rebuild from the original IPA with the option off.

For Swiftgram, enable it with `-feature TGExtra.ipatch:swiftgram-pro`:

```sh
./ipatch -apply -ipa Swiftgram.ipa -package TGExtra.ipatch \
  -feature TGExtra.ipatch:swiftgram-pro -output Swiftgram-TGExtra.ipa
```

Use the same package path for `-package` and the prefix of `-feature`.

This enables local Swiftgram Pro features. Telegram Premium and server-provided
services are not included. New accounts need one online launch to initialize
their status. The build fails if the client is unsupported.

Support Swiftgram's author by purchasing Pro officially.

## Limitations

### Privacy

Telegram acknowledges mentions, reactions and media playback together for each
message. Hiding one category can suppress the other receipts for that message.
With content privacy or disappearing-media protection enabled, TGExtra blocks
receipts if it cannot identify the message or account. Message classification
updates when the message is received again. Disappearing-media protection takes
priority over Ghost Mode exceptions.

**Read on Reply** requires Ghost Mode and hides history receipts until a reply. It releases
only history receipts captured during the current launch, after a successful send
in the same account and chat; discussion receipts also require a matching thread.
Failed or scheduled sends do not release reads. Playback and story receipts remain
subject to their own privacy switches. Disabling the mode discards its queue.

On Rust MTProto, hiding activity still requires a network connection: TGExtra
replaces suppressed requests with `help.getNearestDc`.

### Saving and forwarding

Protected forwarding downloads and uploads a copy without the original author
header. With the setting enabled, TGExtra checks the source before forwarding
and copies protected messages directly, without first sending a forward request
that Telegram would reject with `CHAT_FORWARDS_RESTRICTED`. Unprotected messages
use ordinary forwarding after this check, including a full-user lookup for
private chats. If protection cannot be determined,
the operation fails locally instead of attempting a forward. You need access to
the source, permission to send in the destination and temporary disk space.
Polls, stickers, custom emoji media, paid or disappearing
media, rich-message bodies and some forwarding options are unsupported.

To save purchased or secret-chat media, enable **Save Protected Content** and tap
the gallery's top-right download button. Keep the gallery open until the download
finishes. Purchased media must be unlocked; if its file reference has expired,
reopen the purchase and retry. Errors appear in **Message Data → Debug Log**.
The setting also allows screenshots of purchased media.

Secret media is saved from Telegram's decrypted cache. Enable **View Disappearing
Media Freely** before opening timed media to prevent its countdown from starting.

Video conversion cannot undo slow motion rendered into a file.

With **Audio File to Voice Message** enabled, choosing audio in Telegram's Files
picker opens a prompt before upload: send as voice messages, send as ordinary files,
or cancel. Conversion to M4A/AAC starts only after choosing voice messages. A mixed
selection shows one prompt for its audio; other documents remain ordinary files.
The setting requires a relaunch and is unavailable in secret chats. Unsupported
audio or a failed conversion cancels that selection instead of sending the original
file.

**Forward Without Author** sets Telegram's `drop_author` option for ordinary
forwards; it does not download and reupload those messages. Protected messages
still use the protected-copy mechanism described above.

Deleted-story protection caches only stories TGExtra received while the setting
was enabled. It preserves their original expiry and restores cached bodies in
deletion updates, peer lists and requested-ID lookups. Restored stories have a
deletion mark; their media must still be available from Telegram or its local
cache. This is not a permanent media backup.

### Message history

Edit history records other people's messages received while the feature is
enabled, including formatting and attachment changes. Each message keeps its
first version and up to 19 recent revisions, stored separately for each account.
Removed words appear red and struck through; added words appear green and
underlined. Attachment files and versions TGExtra never received are not saved.

Deletion protection can restore messages TGExtra previously received. Recovery
requires a saved message snapshot; attachments must remain on the server or in
Telegram's local cache.

In secret chats, **Save Deleted Messages** blocks the other participant's deletion
and history-clearing commands. Individually deleted messages show the deletion
icon. **View Disappearing Media Freely** and **Save Auto-Delete Messages** prevent
local expiry. You can still clear history yourself. Protection only affects
your device.

Existing secret-chat countdowns continue, but expired messages stay while
protection is enabled. After disabling protection, expired messages are deleted
within 30 seconds for active accounts, or when an inactive account is opened.
Existing cloud auto-delete timers are not removed.

History is stored locally in SQLite and survives updates.

Chat-type rules use account-scoped peer metadata. When Telegram omits the chat from
a deletion and no snapshot identifies it, Anti-Revoke keeps it if any possible chat
type is enabled; notices require all possible types to be enabled. Unknown peers
cannot be matched to a specific exclusion. Timer protection is independent of
Anti-Revoke exceptions. Profile history records only full user objects observed by
this client and uses the local observation time. First observation establishes a
baseline; it does not invent an earlier change.

Sensitive-content state belongs to the selected Telegram account and is never
imported or exported as a local preference. Open an account while online before
using this screen. The server may disallow changes; failures restore the confirmed
server state. Call confirmation covers the supported profile and message-redial
actions; pure Swift call-history and whole-bubble actions require additional hooks.

The message journal keeps up to 2,000 events across accounts. Its timestamps show
when TGExtra observed a deletion or edit, rather than a guaranteed server-side
deletion time. It can show text only when that content was received. Clearing the
journal preserves edit history and retained messages. Clearing the message
database also removes the journal and cached stories.

### Settings transfer

Use **Transfer Settings → Export Settings** to save or share `TGExtra-settings.json`.
Use **Import Settings** to choose that file and review the number of settings before
applying them. Transfers include Ghost Mode exceptions, their custom labels and
fake-location coordinates; message history and Telegram's own settings are excluded.
Invalid values are rejected before applying changes. Relaunch Telegram after an
import to activate settings whose hooks are installed at launch.

**Message Data → Force Clear Temporary Files** removes TGExtra's picker files,
converted voice messages and video notes, temporary media exports, and legacy
TGExtra logs in Documents and the app's shared containers. The
confirmation shows their file count and total size. Wait for
sends, conversions and saves to finish first; forcing cleanup can interrupt them.
Saved message history, settings and forward-recovery journals are kept.
Interrupted media exports are also cleaned up at the next app launch. Clearing
the message database compacts its SQLite file to release disk space.

**Message Data → Clear Message Database** clears TGExtra's histories, snapshots
and deletion/timer markers for all accounts. Messages retained after deletion
are also removed from Telegram's local history. Inactive accounts are cleaned
when opened. Other messages, tweak settings and protected-forward recovery data
are kept.

## Building

Build with Theos and an iOS SDK:

```sh
make package
```

To run the GitHub Actions checks and build arm64 DEBs and matching iPatches for
all three jailbreak schemes on macOS with Xcode:

```sh
brew install make ldid
./build-arm64.sh
```

The script downloads `waruhachi/theos` and `waruhachi/sdks` from `main` on first
use. Set `THEOS=/path/to/theos` to use an existing installation. Packages are
written to `packages/arm64/` and contain arm64 code only.

To remove compiler caches, Theos intermediates and generated patch binaries:

```sh
bash Tools/clean.sh
```

This preserves SDKs and Theos in `.build/`, research drafts, and everything in
`packages/`, including original IPAs. Patch binaries are rebuilt by
`Tools/build_payloads.py` or `Tests/run.sh`. Run cleanup after builds and tests
have finished.

To attempt client patch updates from decrypted IPAs in `packages/`, run
`python3 Tools/update_patches.py`. Add `--check` to compare without writing and
`--engine /path/to/ipatch` to validate through the engine. See
[Patches/README.md](Patches/README.md#generating-a-profile) for client selection
and compatibility limits.

Step-by-step patch update guides, including ARM64 basics and manual updates:
[English](Patches/UPDATING.en.md) · [Русский](Patches/UPDATING.ru.md).

After editing translations, regenerate the embedded fallbacks:

```sh
python3 generate_langs.py
```

To update the typed policy views and test fixture from an original decrypted IPA:

```sh
python3 Tools/update_telegram_api.py packages/Telegram_v13.5.ipa
```

The fixture schema is stored in `Tests/Fixtures`; the tweak reads the installed
app's schema at runtime. After using additional API types in Swift, regenerate
the views from the existing fixture:

```sh
python3 Tools/update_telegram_api.py
```

The generator scans `Sources`. Tests generate their own views with `--test-output`.

Message policies: [MessagePatches.swift](Sources/tgapi/TL/MessagePatches.swift).
Revision storage: [MessageHistory.swift](Sources/tgapi/MessageHistory.swift).
Patch generation and packaging: [Patches/README.md](Patches/README.md).

## Checks

Run the protocol and regression tests on macOS:

```sh
bash Tests/run.sh
```

Tests run natively on Intel and Apple Silicon; CI uses Intel. UIKit checks require
the Mac Catalyst SDK, and Logos hooks require the Logos preprocessor. Tests that
execute arm64 machine code require Apple Silicon.

Downloader diagnostics:

```sh
python3 Tests/paid_media_download.py --sanitize
```

To run benchmarks:

```sh
bash Tests/run.sh --benchmark
bash Tests/run.sh --native-benchmark
```

To compile the menu and hooks for arm64/arm64e against iOS 16.5:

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

Pushes to `main` publish packages to `prerelease` after checks pass. Tags publish
versioned releases. Each `.ipatch` contains a matching DEB and client profiles.
The workflow requires `GITHUB_TOKEN` release permissions.

## Acknowledgements

Some features and the menu are adapted from the **mxgram / Mx** fork.

## Disclaimer

TGExtra is unaffiliated with Telegram and intended for personal and educational
use. Use at your own risk; the author accepts no responsibility for damage.
