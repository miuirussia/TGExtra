# Portable client profiles and optional features

Detailed beginner guide to updating Telegram and Swiftgram patches:
[English](UPDATING.en.md) · [Русский](UPDATING.ru.md).

Client profiles included in every GitHub ipatch release live in separate folders:

~~~text
Patches/<profile-id>/patch.json
Patches/<profile-id>/payloads/<bridge-name>.c
Patches/<profile-id>/payloads/<bridge-name>.bin  # generated, ignored by Git
~~~

Each `patch.json` is a complete ipatch v4 author document with `components`,
`variants` and flattened `binaries`. All mandatory profiles share the `required`
component, displayed as **TGExtra**, with `match: "all_matching"`, preserving the previous base-group
selection behavior. `swiftgram-pro` is a separate optional component, disabled
by default; its name, description and defaults live in its own document.
Payload sources are relative to the profile folder. Packaging rebases them under
the archive's `payloads/` root.

Profiles: **Native TL Decoder**, **Rust MTProto Bridge**, **Secret Chat Protection**,
**Notification protection and call confirmation**
and optional **Swiftgram Pro**. Rust profile IDs include the payload hash.

The current Swiftgram reference is **13.5.1 (372)**. Its MtProtoKit, TelegramCore,
TelegramUI and Postbox frameworks match build 370 byte for byte outside
`LC_CODE_SIGNATURE`. All five profiles and the runtime UUID table are reused;
no duplicate or replacement Rust profile is needed. Retired Swiftgram profiles
are already absent from `Patches/`.

For the Rust bridge, the engine discovers exactly one
compatible Mach-O, validates functions and call counts, allocates header padding,
links the payloads and generates TGExtraRustBridge.plist from that image's UUID
and function offsets. No compatibility SHA-256, fixed framework path or copied
metadata is needed. The engine still captures a full-file digest and exact
preimages to protect application after planning.

## Payload sources and rebuilding

Only the standalone `.c` sources and profile definitions are versioned; `.bin`
files are generated beside their same-named C sources and ignored by Git. This
includes all ten Rust bridges in each profile. Rust adapters look up
`TGExtraRustBridge`, register their named selector,
and forward the original arguments plus the host function pointer to the class
method. If the class is missing, they call the original host implementation.
The register-sized parameters transport the reviewed generic arm64 ABI; the
request types and ownership contract are in `Sources/tgapi/RustBridge.h`.

Secret-chat adapter sources are generated from `Tools/SecretChats/gate.c.in`
and the callback/argument table in `Tools/prepare_secret_chats.py`. Edit those
inputs, then run `Tools/build_payloads.py` to refresh the standalone `.c` files
and their binaries. `--check` also verifies that these generated sources are current.

On macOS with Apple Clang:

~~~sh
python3 Tools/build_payloads.py
python3 Tools/build_payloads.py --check
~~~

No reference IPA is needed to rebuild existing payloads. The script compiles each
adjacent source, updates block sizes and relocations, and renames Rust profiles
when their binary identity changes. Reviewed anchors and compatibility checks are
preserved. New Rust profiles export standalone C sources automatically; their
initial source template lives in `Tools/RustBridge/portable.py`.

`Tools/payloads.py` reads the compiler's Mach-O relocation tables rather than
inferring instruction locations. Unsupported imports, sections and relocation
forms are rejected. Payloads are compiled for generic arm64 with `-O2`, without
stack-protector or unwind dependencies. Different Clang versions can produce
different code and profile identities. Run the native bridge and engine tests
after rebuilding. `bash Tests/run.sh` rebuilds all payloads automatically, so it
also works in a fresh checkout with no `.bin` files. Before running individual
Python tests, compiling DEBs or packaging manually, run `python3 Tools/build_payloads.py` first.
The release packager includes the adjacent C sources in `.ipatch` archives too.
GitHub Actions rebuilds payloads from these sources before running checks. It
uploads the tested profiles as `compiled-payloads`; the ipatch job packages that
artifact, including its generated sizes, relocations and Rust profile identities.
The artifact also carries `RuntimeIncomingPatterns.h`. DEB jobs use that exact
matcher data, keeping incoming-deletion detection consistent with the compiler
that produced the shipped iPatch adapters.

## Notification protection and outgoing calls

`notification-calls-v1` checks the reviewed Telegram/Swiftgram 13.5 call-manager
entry and Core deletion ABI. It redirects the shared outgoing-call entry and the
Core deletion entry, plus all 19 calls and two tail calls to Core's qualified
Postbox deletion import and the reviewed global-ID deletion caller. Separate
incoming-replay adapters cover full IDs, global IDs and channel ranges in the main
application, resolving scopes through the actual transaction. The Postbox
framework stays unchanged in IPA builds;
this avoids exhausting its header space when TelegramUI's load-command reserve
is included. Missing callback functions preserve the original client behavior.

The extension installer loads `TGExtraExtension.dylib` into the notification and
share extensions before final signing. Notification callbacks bind to the actual
transaction's account and peer metadata, and queue history before filtering IDs.
The main-app call callback defers the original request until confirmation.
These adapters target generic arm64; unknown ABIs must be reviewed before use.

Swiftgram 13.5.1 (372) retains build 370's 1820-byte call entry at `0x29f2584` in
TelegramUI UUID `cfffa959-eb93-33b0-8157-02f7eb6824b2`. The
`PresentationCallManagerImpl` conformance to `PresentationCallManager` identifies
the request witness at `0x29f96e4`, which calls that entry without rearranging
arguments. The entry retains context and witness in x0/x1, peer namespace and ID
in w2/x3, video and replacement flags in w4/w5, manager in x20, and the
x0/x1/w2 result. The existing gate and trampoline are reused. Core and Postbox
UUIDs, deletion entries and incoming-replay fingerprints are unchanged.

To regenerate the reviewed profile and runtime UUID table from reference IPAs:

~~~sh
python3 Tools/prepare_notification_calls.py --telegram packages/Telegram_v13.5.ipa --swiftgram packages/Swiftgram_v13.5.1.ipa
~~~

## Native TL decoder

`native-tl-v1` accelerates the MtProtoKit response path on the reviewed Telegram
13.5 (37946) and Swiftgram 13.5.1 (372) generic arm64 engines. The profile checks
the constructor parser, its object-body parser, the function-result parser and
the Swift top-level wrapper. Exactly one constructor call in that wrapper and
one function-result call are redirected. Recursive native calls stay unchanged.

`payloads/constructor.c` and `payloads/result.c` are the compiled bridge sources.
Each resolves the exported TGExtra bridge with `dlsym` and passes it the parser
arguments and original parser address. A missing tweak falls through to the
original parser. TL field offsets and policy conditions stay in the runtime.

The engine generates `TGExtraNativeTL.plist` with the image UUID, parser offsets,
bridge offsets and checked call sites. TGExtra verifies those locations and the
native root-class ABI before using the decoder. DEB installs use the same code
matcher and `MSHookFunction`; unavailable native integration falls back to the
byte codec. Rust responses retain that fallback because their asynchronous
queue boundary needs a separate account-aware integration.

Matching iPatch metadata selects the parser addresses directly after UUID,
bounds and code-mask checks. Missing or stale metadata retains the unique
full-text search used by DEB installs. Matching metadata with invalid addresses
or code is rejected without attempting another installation path.

Rules stay in `Sources/tgapi/TL/MessagePatches.swift`; `nativeRules` compiles the
simple named flags into field-index operations. Stateful rules run through lazy
native-backed views and preflight their writes before touching the host objects.
Only successful complete root decodes can publish policy state.

Regenerate or verify the profile and runtime matcher from a reviewed reference:

~~~sh
python3 Tools/prepare_native_tl.py packages/Telegram_v13.5.ipa
python3 Tools/prepare_native_tl.py packages/Swiftgram_v13.5.1.ipa --check
IPATCH_ENGINE_CLI=/path/to/ipatch python3 Tests/native_tl_profile.py
~~~

Changed parser code requires a new review. These tests verify both reference IPA
plans and execute the bridges against the fixture engine on macOS; they do not
replace device testing. Native arm64e binary profiles are not currently provided.

## Secret-chat protection

`secret-chats-v1` supports Telegram 13.5 (37946) and Swiftgram 13.5.1 (372),
generic arm64, through the required TGExtra component. It works with both MTProto
transports and requires rebuilding the IPA; a DEB alone does not install it.

The profile redirects five calls: screenshot reporting, incoming deletion,
incoming history clearing, expiry lookup and media-consumption lookup. Suppressed
deletions still acknowledge incoming operations. Protected expiry returns nil to
the host's lookup so it clears the queue entry without deleting the message.
Before that lookup returns, TGExtra journals the expired message's exact identity.
The local cleanup coordinator retries every 30 seconds and deletes it once timer
protection is disabled, including after a restart or account switch.
Local deletion and history clearing remain available.

The incoming deletion bridge also passes the transaction and resolved message IDs
to TGExtra. It saves account- and secret-chat-scoped deletion markers and refreshes
visible badges. The history-clearing bridge enumerates the transaction's messages
and records both sent and received IDs before blocking the clear. These markers
also let Clear Message Database remove the retained messages later.

Checks cover caller fingerprints, adapter ABIs, original targets and call bytes.
Postbox stubs require exact bytes. Payloads preserve x0–x8, x20, x21 and stack
arguments; without the TGExtra callback, they call the original function.
Original-target fingerprints and stub bytes are pinned in
`Tools/SecretChats/reviewed.json`; regeneration rejects changed targets even
when the caller fingerprint still matches. Updating these proofs requires a
new review of the target code and ABI.
Postbox stub bindings additionally pin the exact imported symbol and dylib
install name. Both generation and engine planning follow the real chained bind;
changing a GOT ordinal, symbol name or library cannot reuse the profile.
This requires an engine supporting the `dylib` field on v4 `import_stub` anchors.
Older engines reject the updated profiles and must be updated first.

The Telegram 13.5 (37946) review retains the deletion and clearing calls at
incoming-body offsets 5876 and 6096, the expiry lookup at 168 and the consumption
lookup at 56. Their argument registers, original targets, imported symbols and
dylib bindings keep the reviewed ABI. The incoming body remains 7664 bytes.
The 2624-byte consumption body changes two internal field loads from `0x560` to `0x200`, after
the lookup. The screenshot body remains 620 bytes and its transaction thunk
remains 12 bytes. Caller fingerprints and exact Postbox stub bytes are refreshed;
the existing bridge payloads are reused.

The Swiftgram 13.5.1 (372) review uses a 7668-byte incoming body, with deletion
and clearing calls at 5880 and 6100. The expiry lookup stays at 168; consumption
lookup moves from 52 to 56 in a 2624-byte body. Compared with Telegram 13.5,
the incoming body passes an extra argument to an unrelated Postbox call, and
the consumption body uses field offset `0xce0`. The patched calls retain their
argument registers and original targets. The screenshot body is 620 bytes,
with the same 12-byte transaction thunk. Updated fingerprints and Postbox stub
bytes replace the Swiftgram 13.2 proofs; bridge payloads are unchanged.

`MediaCapture.x` handles screenshots. Saving copies the account's completed
decrypted `SecretFileMediaResource` cache entry after checking its length. Missing
files wait for Telegram's fetcher; encrypted containers are never exported.

Regenerate and test:

~~~sh
python3 Tools/prepare_secret_chats.py --telegram packages/Telegram_v13.5.ipa --swiftgram packages/Swiftgram_v13.5.1.ipa
python3 Tools/build_payloads.py --check
IPATCH_ENGINE_CLI=/path/to/ipatch python3 Tests/secret_chats.py
~~~

Bridge execution tests require Apple Silicon. Engine planning requires the CLI
and reference IPAs. Debug Log reports observed callbacks; device testing is still
needed.

## Swiftgram Pro feature

`swiftgram-pro` is disabled by default. Select it using the gear beside the
uploaded ipatch in iOSPatchingEngine. The corresponding set contains only binary
edits and a 20-byte arm64 payload; the TGExtra DEB contains no Pro implementation,
preference or menu item. Disabling it requires rebuilding the original IPA with
the feature off. The feature does not require the TGExtra runtime to execute.

`swiftgram-pro-status-v1/patch.json` uses v4 Swift metadata anchors to require:

- The nongeneric struct `TelegramUIPreferences.SGStatus` with exactly one mutable
  `status: Swift.Int64` field (field flags 2).
- Exactly one unconditional `Swift.Decodable` conformance and its `init(from:)`
  witness, found without exported Swift symbols.
- The reviewed 40-byte witness and 268-byte decoder body, each checked with an
  `arm64-reloc-v1` fingerprint.

The witness preserves the original decoder call and branches around result
storage when Swift's error register x21 is nonzero. The patch redirects only the
successful store at witness +24 to `payloads/status.bin`. That payload computes
signed `max(2, x0)`, stores the value through x19, and returns to the existing
epilogue at +28. The stack, preserved registers and error path are unchanged.
`payloads/status.c` is the reviewable source. It includes the C meaning of the
operation and a five-instruction naked adapter: this insertion uses the enclosing
Swift witness's registers and stack, so an ordinary C function is unsuitable. The
native test checks the compiled adapter against the shipped bytes and exercises
both success and error paths.

The reviewed reference is Swiftgram 13.5.1 (372, `app.swiftgram.ios`), generic
arm64. V4 engine planning has been checked against that decrypted IPA. The type
and code checks permit relinking that preserves those constraints; changed code,
metadata or architecture needs another reviewed profile. No arm64e compatibility
is claimed. Device validation of the complete Pro behavior is still required.
The feature covers local Swiftgram Pro behavior, with the same initial-account
status limitation as the former decoder hook; Telegram Premium and server
services remain separate. We strongly recommend supporting Swiftgram's author
by purchasing Pro officially.

## Generating a profile

To attempt all supported updates from decrypted Telegram and Swiftgram IPAs:

~~~sh
python3 Tools/update_patches.py
python3 Tools/update_patches.py --telegram packages/Telegram_new.ipa --swiftgram packages/Swiftgram_new.ipa
python3 Tools/update_patches.py --check --engine /path/to/ipatch
~~~

By default, the script discovers `Telegram*.ipa` and `Swiftgram*.ipa` in
`packages/` (case-insensitive client prefix). If several versions are present,
select one explicitly. It requires macOS with Xcode command-line tools.
Native TL is regenerated against all supplied clients; Secret Chats needs both
clients. Rust profiles are generated per client, retaining older profiles.
Clients without Rust are reported and skipped.

Each attempt runs in a temporary copy. Only successful results are copied back,
including the Native TL runtime matcher. A failure keeps that profile unchanged
and does not stop independent attempts; the final exit status is 1 if any attempt
fails, 0 otherwise. `--check` compares generated source files without writing to
the checkout; ignored `.bin` files need not already exist. Invalid arguments or
ambiguous IPA discovery return 2.

With `--engine` (or `IPATCH_ENGINE_CLI`), every generated profile must also pass
the engine's dry-run planner before it is copied back. This additionally checks
the existing Swiftgram Pro profile with its optional component enabled; there is
no automatic generator for changed Pro code. Without the CLI, engine validation
and Pro checks are explicitly skipped. Skipped checks do not affect the exit
status. Unknown code, fingerprints or ABI still require manual review; the
script does not relax the generators' compatibility checks. Input IPAs are
never modified. Review the diff and run the profile tests before release.

~~~sh
python3 Tools/prepare_rust_patch.py Client.ipa Client.ipatch --patch-set-dir Patches
~~~

Commit the resulting folder. Its identity includes the profile and payload
contents, not the input binary hash. Source recognition still uses the reviewed
ABI 5 instruction fingerprints in Tools/RustBridge/abi5.json; unsupported code
is rejected. From that reviewed input the generator computes the engine's more
conservative arm64-reloc-v1 fingerprints, including the session constructor.
The old Python hashes are never relabelled as engine hashes.

One profile can match relinked builds with the same checked code, constructor,
function cluster and call counts. A changed constructor or conservative
fingerprint can require a separate profile even if the Rust ABI is unchanged.
Bundle IDs remain explicit; the generator adds the input client's ID and retains
previously authorized IDs when exporting the same profile again.
The current portable profiles have been checked on Telegram 13.5 (37946) and
Swiftgram 13.5.1 (372, app.swiftgram.ios), including engine planning and application
to extracted copies of both clients. Swiftgram needs its own profile because its
engine constructor and session initializer have different conservative
fingerprints. These checks do not replace on-device validation.

Telegram 13.5 uses `rust-abi5-39ebe0c91ee30c17` with ABI 5. The four reviewed
global stores in `engineCreate` move from page offset `0x8b8` to `0xc58`.
Its `send` function remains 296 bytes and reads request flag bit 8; the C request layout and buffer
ownership are unchanged. The shared native TL parser profile remains included.
Swiftgram 13.5.1 (372) uses `rust-abi5-f7e4db9796656ded` and the same reviewed
296-byte `send` as Telegram 13.5, including request flag bit 8. Its constructor
global stores use page offset `0x498`. The reviewed ABI-5 hashes and bridge
payloads are unchanged; build 370 changes the conservative fingerprints of
`engineCreate`, `sessionCreate`, `send` and `sessionInit`. The build 369 Rust
profile is removed. Each previous conservative hash is reproduced by changing
only unpaired ADRP immediates one page higher in the normalized build 370 body;
no other normalized instructions differ. The Telegram 13.2.1, 13.3 and 13.4 and Swiftgram 13.2 Rust
profiles and their constructor fingerprints have also been removed.

The bridge's C ABI 5 contract was originally reviewed against
TelegramMessenger/mtproto-engine@da4b2170210aab0430c4ff18c032991f3030cf45,
pinned by Telegram-iOS 1dd3e7f4ed. Telegram 13.5's changed code is reviewed from
the decrypted reference binary; this does not identify its exact source commit.
Profile generation currently accepts unencrypted thin generic arm64 reference
images. The engine can apply these Rust profiles to a generic arm64 slice in
a thin or FAT input. These profiles do not target arm64e.

## Engine validation and application

Build the v4 CLI from iOSPatchingEngine's server directory:

~~~sh
go build -o /path/to/ipatch ./cmd/ipatch
~~~

The engine's fingerprint normalization must support references to zero-fill globals.
Rust engineCreate code references zero-fill globals, which are valid normalization
targets. Patch writes must still target file-backed bytes.

~~~sh
python3 Tools/prepare_rust_patch.py Client.ipa Client.ipatch --patch-set-dir Patches --engine /path/to/ipatch --plan-file plan.json
~~~

The --engine option validates the package through the engine's actual dry-run
planner. With --apply-app Client.app, the generator applies that plan's verified
edits and generated metadata to an extracted copy. The input IPA is never modified.

Without --engine, --apply-app retains the standalone offline application path:
it derives hash-pinned edits and metadata for the exact input and applies them
locally without a private engine checkout. The exported release archive still
uses portable v4 operations.
Both paths use the same reviewed bridge code; their allocation addresses can
differ. Modified binaries still need signing.

## Packaging and migration

~~~sh
python3 Tools/build_payloads.py
python3 Tools/package_ipatch.py --deb TGExtra.deb --patches Patches --output TGExtra.ipatch
~~~

Every DEB variant embeds its matching DEB and all committed profiles in a
version 4 archive. Payload files and their adjacent C sources are included
automatically. Mandatory variants install the DEB; the optional Pro component
does not reference or depend on it. The packager accepts v4 archives for updates
and preserves component metadata, match policies, other client variants and the
embedded DEB. Older archives must be migrated to v4 before merging.
Composable profiles with the same original compatibility proofs are replaced on
update, preserving their combined explicit bundle IDs; distinct profiles remain
separate. Conflicting component definitions and duplicate IDs are rejected.
Exclusive (`exactly_one`) components retain their selection policy and update
variants by ID.

Each source can also be checked and packed directly with the engine:

~~~sh
/path/to/ipatch -check Patches/native-tl-v1/patch.json
/path/to/ipatch -pack Patches/native-tl-v1/patch.json -output NativeTL.ipatch
~~~

The generator's `--legacy` option selects hash-pinned full-file edits instead of
portable operations; both modes emit v4 documents.

Clients without Rust generate no new package and keep existing MtProtoKit hooks.
Protected-forward recovery retains the shared ForwardCopy state machine,
request allocator, buffer ownership and session teardown behavior described in
Tools/RustBridge/README.md.

## Checks

~~~sh
python3 Tests/ipatch_packaging.py
python3 Tests/swiftgram_pro_ipatch.py
IPATCH_ENGINE_CLI=/path/to/ipatch SWIFTGRAM_REFERENCE_IPA=/path/to/Swiftgram.ipa python3 Tests/swiftgram_pro_ipatch.py
IPATCH_ENGINE_CLI=/path/to/ipatch python3 Tests/rust_portable.py
~~~

The Pro test executes the shipped payload against the reviewed witness calling
convention on Apple Silicon. With a v4 CLI and a compatible reference IPA it also
checks default-off, explicit off/on selection and the resolved binary edits.

On Apple Silicon macOS the Rust test builds two native layouts, asks the engine to
allocate/link production thunk templates, compares the linked bytes with the
offline C-payload linker and executes Objective-C argument, return, original-call and
missing-tweak fallback checks. It also checks fingerprint semantics. Native
engine execution is skipped if the CLI or platform is unavailable. Device
validation of the full Telegram/Rust integration is still required.
