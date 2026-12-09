The bridge targets C ABI 5 of TelegramMessenger/mtproto-engine. The initial ABI
contract was reviewed at da4b2170210aab0430c4ff18c032991f3030cf45, pinned by
Telegram-iOS 1dd3e7f4ed. The Telegram 13.5 and Swiftgram 13.5 functions are reviewed from their
decrypted binaries; their exact source commits are not established.

The offline generator identifies reviewed function bodies by normalized arm64
instruction fingerprints, derives all addresses from the input Mach-O and checks
call targets, the ABI marker and the Rust session's usage-manager and context lookup call sites.
It supports renamed/relinked clients such as Swiftgram when they contain the
same reviewed Rust engine. Unrecognized machine code fails closed. Clients
without Rust keep the existing MtProtoKit hooks.

No application bundle ID, framework name, UUID or file offset is used for source
recognition. The generator now emits ipatch v4 documents with engine-specific
`arm64-reloc-v1` fingerprints, counted calls, relocatable payloads and generated
metadata. The old review fingerprints in `abi5.json` remain separate and gate
which input code may produce a new profile. The engine can reuse a profile for
other builds only when all its structural checks match. The profile's explicit
bundle IDs still constrain selection. Use `--patch-set-dir Patches` to include
a profile in future GitHub releases. See [Patches/README.md](../../Patches/README.md)
for engine requirements, validation and offline application.

The current reviewed references are Telegram 13.5 (37946) and Swiftgram 13.5.1 (372,
`app.swiftgram.ios`). Their 4640-byte `engineCreate` bodies have four link-time
differences retained by the review fingerprint: stores at body offsets
`0x11c4`, `0x11e0`, `0x11e8` and `0x11f0` use the relocated global's page offset
`0xc58` (Telegram) or `0x498` (Swiftgram).
Disassembly confirms that each store uses the same global as its preceding
ADRP/load pair across a conditional branch. All other normalized `engineCreate`
instructions match between the clients.
`abi5.json` retains Swiftgram's constructor as an explicit reviewed variant;
unknown hashes and multiple matching constructors remain rejected. Portable
engine fingerprints stay conservative, so each client has a separate profile.
Telegram 13.5 uses `rust-abi5-39ebe0c91ee30c17`; Swiftgram uses
`rust-abi5-f7e4db9796656ded` for build 372. Its framework code, UUIDs and checked
fingerprints are identical to build 370; only code signatures differ, so no
duplicate profile is generated. The build 369 profile is removed.
The reviewed ABI-5 hashes and payloads are unchanged; the conservative fingerprints
for `engineCreate`, `sessionCreate`, `send` and `sessionInit` differ. Telegram
13.2.1, 13.3 and 13.4 and Swiftgram 13.2 profiles and constructor fingerprints
have also been removed.

Telegram 13.5 and Swiftgram 13.5 use the same reviewed 296-byte `send`,
including bit 8 of the existing request flags at offset `0x18`. Request ID, body pointer,
length, expected-response size and dependency remain at offsets `0`, `8`,
`0x10`, `0x1c` and `0x20`; the function still takes engine, session and request
in x0–x2 and copies the body before submission. Internal Rust command packing
changes, while the external ABI, ownership and adapter payloads stay unchanged.
The recognizer pins size and fingerprint together. Swiftgram's former 288-byte
implementation has been removed. Runtime tests include bit 8 when
checking preservation of request flags.

Protected-forward recovery shares ForwardCopy's journal/transfer state machine.
A request-service adapter sends its helpers through the active Rust session with
IDs from the native atomic allocator; foreign-DC media workers use the bound
MTContext. Helper replies update the host's liveness bookkeeping without entering
its RPC parser. Synthetic completion buffers implement the same no-copy ownership
contract through the data/length/free thunks. Cancellation, session teardown and
deferred dependent requests are synchronized with helper submission.

Regenerate archives produced before recovery was added. New metadata includes
BufferFree, NextRequestID, Send and Cancel, and the offline patch adds a context
lookup thunk. Older metadata retains ordinary TL transformations but cannot
start protected-forward recovery.

Each `Patches/rust-abi5-*/payloads/<name>.c` compiles into an adjacent `<name>.bin`.
Only C sources are versioned; binaries are generated and ignored by Git.
These C sources implement the class lookup, named Objective-C call and
missing-tweak fallback; the Python code no longer hand-encodes their instructions.
`portable.py` emits the initial standalone sources for new profiles, and
`Tools/payloads.py` compiles them and reads their Mach-O relocation tables.
Existing profiles rebuild directly from their adjacent C files:

~~~sh
python3 Tools/build_payloads.py
python3 Tools/build_payloads.py --check
~~~

Both commands require macOS with Apple Clang. Rebuilding updates payload blocks
and their relocations, preserving the reviewed host-code checks. Rust directory
identities change when the generated binary payload changes. The offline patch
path links the same compiled C adapters. `.ipatch` archives include the C sources
beside the binary payloads. See [Patches/README.md](../../Patches/README.md) for
compiler reproducibility and validation requirements.
