#!/usr/bin/env python3
"""Run signed exception storage, profile reflection and API peer policy checks."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent

STORAGE = r'''
#import <Foundation/Foundation.h>
#import "GhostExceptions.h"
#import "Constants.h"
BOOL TGExtraIsGhostException(int64_t peerId);
BOOL TGExtraSavePreferences(void) { return YES; }
int main(void) { @autoreleasepool {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id saved = [defaults objectForKey:kGhostExceptions];
    [defaults setObject:@[@{@"id": @42, @"name": @"Legacy user"}] forKey:kGhostExceptions];
    [NSNotificationCenter.defaultCenter postNotificationName:@"TGExtraSettingsImported" object:nil];
    NSCAssert(TGExtraIsGhostException(42), @"Load existing positive user IDs without migration");
    for (NSNumber *key in @[@(-42), @(-1000000000042LL)]) {
        [TGExtraGhostExceptions addPeerId:key.longLongValue name:@"Group or channel" username:nil];
        [TGExtraGhostExceptions setCustomName:@"  Custom name  " forPeerId:key.longLongValue];
        [TGExtraGhostExceptions addPeerId:key.longLongValue name:@"Updated title" username:nil];
    }
    NSCAssert([TGExtraGhostExceptions all].count == 3, @"Same raw ID in all namespaces stays distinct");
    NSCAssert(TGExtraIsGhostException(-42) && TGExtraIsGhostException(-1000000000042LL), @"Signed exceptions are active");
    NSCAssert(!TGExtraIsGhostException(0) && !TGExtraIsGhostException(43), @"Unrelated peers are not exceptions");
    NSCAssert([[[TGExtraGhostExceptions all][1] objectForKey:@"customName"] isEqual:@"Custom name"], @"Refresh preserves rename");
    [TGExtraGhostExceptions removePeerId:-42];
    NSCAssert(!TGExtraIsGhostException(-42) && TGExtraIsGhostException(42) && TGExtraIsGhostException(-1000000000042LL), @"Removing a group preserves same-ID user and channel");
    [NSNotificationCenter.defaultCenter postNotificationName:@"TGExtraSettingsImported" object:nil];
    NSCAssert(TGExtraIsGhostException(-1000000000042LL), @"Reload signed IDs from stored settings");
    [TGExtraGhostExceptions removePeerId:-1000000000042LL];
    NSCAssert([TGExtraGhostExceptions all].count == 1, @"Channels are removable");
    if (saved) [defaults setObject:saved forKey:kGhostExceptions];
    else [defaults removeObjectForKey:kGhostExceptions];
    puts("PASS ghost exception persistence: legacy users, namespace isolation, signed IDs, rename, reload and removal");
} return 0; }
'''

SWIFT = r'''
import Foundation
final class TLRecord {
    let constructorName: String
    var fields: [String: Any]
    init(_ name: String, _ fields: [String: Any]) { self.constructorName = name; self.fields = fields }
    subscript(_ name: String) -> Any? { fields[name] }
}
final class TLParser {}
var exceptions: Set<Int64> = []
func TGExtraIsGhostException(_ key: Int64) -> Bool { exceptions.contains(key) }
struct PeerId { struct Namespace { let rawValue: Int32 }; struct Id { let rawValue: Int64 }; let namespace: Namespace; let id: Id }
struct User { let id: PeerId }
enum EnginePeer { case user(User), legacyGroup(User), channel(User) }
func peer(_ ns: Int32, _ id: Int64) -> User { User(id: PeerId(namespace: .init(rawValue: ns), id: .init(rawValue: id))) }
assert(GhostExceptionPeerId.displayedKey(in: EnginePeer.user(peer(0, 42))) == 42)
assert(GhostExceptionPeerId.displayedKey(in: EnginePeer.legacyGroup(peer(1, 42))) == -42)
assert(GhostExceptionPeerId.displayedKey(in: EnginePeer.channel(peer(2, 42))) == -1_000_000_000_042)
assert(GhostExceptionPeerId.displayedKey(in: peer(2, 42).id) == -1_000_000_000_042)
assert(GhostExceptionPeerId.displayedKey(in: EnginePeer.user(peer(3, 42))) == nil)
assert(GhostExceptionPeerId.key(namespace: 1, id: 1_000_000_000_042) == nil)
assert(GhostExceptionPeerId.key(namespace: 2, id: Int64.max) == nil)
for ns: Int64 in [0, 1, 2] { assert(GhostExceptionPeerId.key(namespace: ns, id: 0) == nil) }
let cases: [(String, String, String, Int64)] = [
    ("peer", "inputPeerUser", "userId", 42),
    ("peer", "inputPeerUserFromMessage", "userId", 42),
    ("peer", "inputPeerChat", "chatId", -42),
    ("peer", "inputPeerChannel", "channelId", -1_000_000_000_042),
    ("peer", "inputPeerChannelFromMessage", "channelId", -1_000_000_000_042),
    ("channel", "inputChannel", "channelId", -1_000_000_000_042),
    ("channel", "inputChannelFromMessage", "channelId", -1_000_000_000_042),
    ("peer", "peerUser", "userId", 42), ("peer", "peerChat", "chatId", -42),
    ("peer", "peerChannel", "channelId", -1_000_000_000_042)
]
for (field, constructor, idField, canonical) in cases {
    let input = TLRecord(constructor, [idField: Int64(42), "peer": TLRecord("inputPeerUser", ["userId": Int64(99)]), "msgId": Int32(7)])
    let request = TLRecord("readHistory", [field: input])
    exceptions = [99]
    assert(!TLParser.exceptionPeer(request), "FromMessage must use the target, not its containing peer")
    exceptions = [canonical]
    assert(TLParser.exceptionPeer(request), constructor)
    exceptions = Set([Int64(42), -42, -1_000_000_000_042].filter { $0 != canonical })
    assert(!TLParser.exceptionPeer(request), "Same raw ID in another namespace cannot bypass ghost mode")
}
exceptions = [42]
assert(!TLParser.exceptionPeer(TLRecord("readHistory", ["peer": TLRecord("inputPeerSelf", [:])])))
assert(!TLParser.exceptionPeer(TLRecord("readEncryptedHistory", ["peer": TLRecord("inputEncryptedChat", ["chatId": Int32(42)])])))
assert(!TLParser.exceptionPeer(TLRecord("readHistory", ["peer": TLRecord("inputPeerUser", ["userId": Int64(-42)])])))
print("PASS ghost exception peer policy: profile namespaces, all peer/channel forms, FromMessage target identity, overflow and collision rejection")
'''

with tempfile.TemporaryDirectory(prefix='tgextra-ghost-peers-') as tmp:
    work = Path(tmp)
    storage = work / 'storage.m'
    storage.write_text(STORAGE)
    binary = work / 'storage'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Werror', '-framework', 'Foundation',
                    '-I', str(ROOT / 'Sources/tgapi'), str(storage),
                    str(ROOT / 'Sources/tgapi/GhostExceptions.m'), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

    # Compile the actual function body without pulling unrelated request policies
    # into the harness. The wire-level integration cases live in ghost_peers.swift.
    source = (ROOT / 'Sources/tgapi/RequestPolicies.swift').read_text()
    function = source[source.index('    static func exceptionPeer('):source.index('    @objc static func fakeResponseForPayload')]
    main = work / 'main.swift'
    main.write_text(SWIFT + '\nextension TLParser {\n' + function + '\n}\n')
    binary = work / 'peers'
    subprocess.run(['xcrun', 'swiftc', str(ROOT / 'Sources/tgapi/HostValueReader.swift'),
                    str(ROOT / 'Sources/tgapi/GhostExceptionPeerId.swift'), str(main),
                    '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

    # Reuse the production navigation action in the existing native harness, and
    # add signed rows to verify it never dispatches into the user-only loader.
    navigation = (ROOT / 'Tests/ghost_exception_navigation.py').read_text()
    namespace = {'__file__': str(ROOT / 'Tests/ghost_exception_navigation.py')}
    exec(navigation[:navigation.index('with tempfile.TemporaryDirectory')], namespace)
    checks = r'''
int main(void) { @autoreleasepool {
    TGExtra *settings = [TGExtra new];
    for (NSNumber *key in @[@(-42), @(-1000000000042LL)]) {
        [settings openProfileForException:@{@"id": key}];
        NSCAssert(requests == 0 && !settings.isOpeningGhostProfile && !settings.dismissalCompletion,
            @"Signed peers must never enter the user loader or dismiss settings");
    }
    NSCAssert(failures == 2, @"Report unavailable native navigation while preserving removal and rename");
    puts("PASS ghost exception navigation: group/channel rows never invoke user-only lookup");
} return 0; }
'''
    harness = work / 'navigation.m'
    harness.write_text(namespace['support'] + namespace['action'] + '\n@end\n' + checks)
    binary = work / 'navigation'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Werror', '-framework', 'Foundation',
                    '-I', str(ROOT / 'Sources/tgapi'), str(harness), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
