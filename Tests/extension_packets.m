#import <Foundation/Foundation.h>
#import "../Sources/tgapi/Extensions/SharedContainer.h"
#import "../Sources/tgapi/Extensions/NotificationPacket.h"
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>

NSData *TGExtraHostTLSchema(void) { return nil; }
static NSData *words(const uint32_t *values, NSUInteger count) { return [NSData dataWithBytes:values length:count * 4]; }
static NSData *deletion(void) {
    uint32_t values[] = {DELETE_SIGNATURE, 0x1cb5c415, 2, 101, 102, 27, 2};
    return words(values, 7);
}
static void publish(BOOL revoke, BOOL edits, BOOL ttl) {
    NSCAssert(TGExtraPublishExtensionSettings(@{@"TGExtraAntiRevoke": @(revoke), @"TGExtraAntiEdit": @(edits),
        @"TGExtraAntiAutoDelete": @(ttl), @"TGExtraAntiSelfDestruct": @(ttl), @"TGExtraGhostModeEnabled": @YES}, nil), @"publish entitled settings");
    NSCAssert(!TGExtraExtensionSnapshot()[@"settings"][@"TGExtraGhostModeEnabled"], @"no ghost state in extension");
}
int main(int argc, char **argv) { @autoreleasepool {
    NSURL *root = [NSURL fileURLWithPath:@(argv[1])];
    TGExtraSetSharedContainerForTesting(root);
    TGExtraSetNotificationSchemaForTesting([NSData dataWithContentsOfFile:@(argv[2])]);
    publish(YES, YES, YES);
    NSData *original = deletion();
    NSData *patched = TGExtraProcessNotificationPacket(original, @"account-1", 0, nil);
    const uint32_t *p = patched.bytes;
    NSCAssert(patched.length == original.length && p[3] == 101 && p[4] == 102 && p[5] == 27 && p[6] == 2, @"peer-less TL deletes must reach the exact Postbox scope gate");
    TGExtraEnqueueExtensionPacket(original, @"account-1", 0, nil, TGExtraExtensionSnapshot());
    TGExtraEnqueueExtensionPacket(original, @"account-2", 99, words((uint32_t[]){99}, 1), TGExtraExtensionSnapshot());
    __block NSMutableArray *accounts = [NSMutableArray new];
    TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) {
        [accounts addObject:entry[@"account"]];
        NSCAssert([entry[@"packet"] isEqual:original], @"handoff original, not zeroed IDs");
        return YES;
    });
    NSCAssert(([accounts isEqual:@[@"account-1", @"account-2"]]), @"isolate accounts and preserve handoff ordering");
    for (NSString *account in @[@"", @"account-", @"account-x", @"account-../2"]) {
        NSCAssert([TGExtraProcessNotificationPacket(original, account, 0, nil) isEqual:original], @"unbound/invalid accounts pass through");
    }
    for (NSUInteger length = 0; length < original.length; length++) {
        NSData *truncated = [original subdataWithRange:NSMakeRange(0, length)];
        NSCAssert([TGExtraProcessNotificationPacket(truncated, @"account-1", 0, nil) isEqual:truncated], @"truncated TL passes through");
    }
    NSMutableData *damaged = original.mutableCopy;
    ((uint32_t *)damaged.mutableBytes)[2] = UINT32_MAX;
    NSCAssert([TGExtraProcessNotificationPacket(damaged, @"account-1", 0, nil) isEqual:damaged], @"malformed vector passes through");
    uint32_t photoWords[] = {PHOTO_SIGNATURE, 4, 17};
    NSData *photo = words(photoWords, 3);
    patched = TGExtraProcessNotificationPacket(photo, @"account-1", 0, nil);
    NSCAssert(patched.length == 8 && ((uint32_t *)patched.bytes)[1] == 0, @"remove media TTL and clear presence flag");
    uint32_t messageWords[] = {MESSAGE_SIGNATURE, 1u << 25, 0, 900, PEER_SIGNATURE, 42, 0, 123, 0, 60};
    NSData *message = words(messageWords, 10);
    NSData *withoutTTL = TGExtraProcessNotificationPacket(message, @"account-1", 0, nil);
    NSCAssert(withoutTTL.length == message.length - 4, @"Remove TTL from a full message");
    NSCAssert([TGExtraExtensionTimers()[@"values"][@"account-1:42:900"] intValue] == 1,
        @"Retain account/peer/message timer classification before removing its TL presence bit");
    TGExtraClearExtensionHistory(nil);
    NSDictionary *old = TGExtraExtensionSnapshot();
    NSCAssert(TGExtraEnqueueExtensionPacket(original, @"account-1", 0, nil, old), @"queue packet");
    NSCAssert(TGExtraClearExtensionHistory(nil), @"clear and rotate epoch");
    NSCAssert(!TGExtraExtensionTimers(), @"Clear timer facts with the message database");
    NSCAssert(!TGExtraEnqueueExtensionPacket(original, @"account-1", 0, nil, old), @"reject writes from pre-clear extension work");
    __block NSUInteger count = 0;
    TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { count++; return YES; });
    NSCAssert(count == 0, @"no resurrection after clear");
    publish(NO, NO, NO);
    NSCAssert([TGExtraProcessNotificationPacket(original, @"account-1", 0, nil) isEqual:original], @"disabled means pass through");
    publish(YES, YES, YES);
    for (NSUInteger i = 0; i < 64; i++) NSCAssert(TGExtraEnqueueExtensionPacket(original, @"account-1", 0, nil, TGExtraExtensionSnapshot()), @"reserve queue before mutation");
    NSCAssert([TGExtraProcessNotificationPacket(original, @"account-1", 0, nil) isEqual:original], @"full queue must not silently lose protected deletion");
    NSCAssert(!TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return NO; }), @"Propagate failed import for retry scheduling");
    TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { count++; return YES; });
    NSCAssert(count == 64, @"consumer failure retains the complete queue");
    NSString *lockPath = [root.path stringByAppendingPathComponent:@"Library/Application Support/TGExtraExtension/queue.lock"];
    int fd = open(lockPath.fileSystemRepresentation, O_RDWR);
    NSCAssert(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0, @"hold cross-process lock");
    NSCAssert(!TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return YES; }), @"A busy queue schedules retry");
    NSCAssert([TGExtraProcessNotificationPacket(original, @"account-1", 0, nil) isEqual:original], @"busy lock passes through without waiting");
    flock(fd, LOCK_UN); close(fd);
    TGExtraClearExtensionHistory(nil);
    publish(YES, YES, NO);
    for (NSUInteger i = 0; i < 200; i++) {
        NSMutableData *ordinary = message.mutableCopy;
        ((uint32_t *)ordinary.mutableBytes)[3] = 10000 + (uint32_t)i;
        NSCAssert([TGExtraProcessNotificationPacket(ordinary, @"account-1", 0, nil) isEqual:ordinary], @"Unmodified originals use only the renewable history lane");
    }
    NSDictionary *event = @{@"account": @"account-2", @"peer": @42, @"id": @99, @"namespace": @0,
        @"text": @"protected after 200 observations", @"date": @(NSDate.date.timeIntervalSince1970)};
    NSCAssert(TGExtraEnqueueExtensionDeletions(@[event], TGExtraExtensionSnapshot()), @"Ordinary history must never consume the deletion reservation");
    __block NSUInteger history = 0, deletions = 0;
    NSCAssert(TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) {
        if (entry[@"deletions"]) { deletions++; NSCAssert([entry[@"deletions"][0][@"account"] isEqual:@"account-2"], @"Keep exact deletion account"); }
        else history++;
        return YES;
    }), @"Drain all independent lanes");
    NSCAssert(history == 64 && deletions == 1, @"Bound ordinary history and retain the independent protected event");
    NSDictionary *noticeSnapshot = TGExtraExtensionSnapshot();
    for (NSUInteger i = 0; i < 64; i++) NSCAssert(TGExtraEnqueueExtensionNotices(@[event], noticeSnapshot), @"Fill only the optional notice reservation");
    NSCAssert(!TGExtraEnqueueExtensionNotices(@[event], noticeSnapshot), @"Saturated notices are best-effort");
    NSCAssert(TGExtraEnqueueExtensionDeletions(@[event], noticeSnapshot) &&
        TGExtraEnqueueProtectedExtensionPacket(message, @"account-1", 0, nil, noticeSnapshot, @[]),
        @"Saturated notices cannot consume either protected original/deletion reservation");
    __block NSUInteger protectedReceipts = 0;
    NSCAssert(TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) {
        if ([entry[@"noticeOnly"] boolValue]) return NO;
        protectedReceipts++; return YES;
    }) && protectedReceipts == 2, @"Failed notice consumers cannot stall mandatory protected imports");
    NSCAssert(TGExtraClearExtensionHistory(nil) && !TGExtraEnqueueExtensionNotices(@[event], noticeSnapshot),
        @"Clear epoch rejects notice writers just like protected writers");
    // Rewritten originals must not be evicted by either ordinary traffic or a
    // failed consumer. Fill the reservation, then verify original-byte fallback.
    publish(YES, YES, YES);
    for (NSUInteger i = 0; i < 128; i++) NSCAssert(TGExtraEnqueueProtectedExtensionPacket(message, @"account-1", 0, nil, TGExtraExtensionSnapshot(), @[]), @"Reserve a rewritten original");
    NSCAssert([TGExtraProcessNotificationPacket(message, @"account-1", 0, nil) isEqual:message], @"A full protected lane cannot rewrite without saving its original");
    NSCAssert(TGExtraEnqueueExtensionDeletions(@[event], TGExtraExtensionSnapshot()), @"Rewritten originals also cannot consume the deletion reservation");
    NSCAssert(!TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return NO; }), @"Failure keeps all protected receipts");
    TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return YES; });
    TGExtraClearExtensionHistory(nil);
    // More than a full renewal window, with successful durable drains, must
    // keep accepting new timers rather than hitting a lifetime count cap.
    for (int batch = 0; batch < 6; batch++) {
        NSMutableArray *facts = [NSMutableArray new];
        for (int i = 1; i <= 1600; i++) [facts addObject:@{@"peer": @42, @"id": @(batch * 1600 + i), @"flags": @1}];
        NSCAssert(TGExtraRememberExtensionTimers(facts, @"account-1", TGExtraExtensionSnapshot()), @"Renew timer facts beyond both 2000 and 8192 lifetime observations");
        NSCAssert(TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return YES; }), @"Durable drain acknowledges legacy facts");
    }
    NSCAssert([TGExtraExtensionTimers()[@"values"] count] == 8192, @"Recent fact storage stays bounded after renewal");
    NSMutableData *newTimer = message.mutableCopy;
    ((uint32_t *)newTimer.mutableBytes)[3] = 10001;
    NSCAssert(TGExtraProcessNotificationPacket(newTimer, @"account-1", 0, nil).length == newTimer.length - 4, @"A newly observed timer still loses its TTL after successful drains");
    NSCAssert(!TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return NO; }), @"Failed durable import cannot acknowledge the new original");
    NSCAssert(TGExtraExtensionTimers()[@"pending"][@"account-1:42:10001"], @"Keep failed-import timer fact pinned");
    NSCAssert(!TGExtraExtensionTimers()[@"values"][@"account-2:42:10001"], @"Renewal cannot leak timer classification across accounts");
    TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return YES; });
    NSCAssert(!TGExtraExtensionTimers()[@"pending"][@"account-1:42:10001"], @"A durable receipt makes the fact renewable");
    TGExtraClearExtensionHistory(nil);
    for (int first = 1; first <= 8192; first += 2000) {
        NSMutableArray *facts = [NSMutableArray new];
        for (int i = first; i < first + 2000 && i <= 8192; i++) [facts addObject:@{@"peer": @42, @"id": @(i), @"flags": @1}];
        NSCAssert(TGExtraEnqueueProtectedExtensionPacket(message, @"account-1", 0, nil, TGExtraExtensionSnapshot(), facts), @"Pin an unconsumed original and its timer facts");
    }
    NSCAssert(!TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return NO; }), @"A failed consumer keeps the entire fact reservation pinned");
    NSCAssert([TGExtraProcessNotificationPacket(newTimer, @"account-1", 0, nil) isEqual:newTimer] &&
        TGExtraExtensionTimers()[@"values"][@"account-1:42:1"], @"Never evict an unconsumed timer to rewrite a new packet");
    TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { return YES; });
    NSCAssert(TGExtraProcessNotificationPacket(newTimer, @"account-1", 0, nil).length == newTimer.length - 4,
        @"The same new timer recovers immediately after durable receipts free the renewal reservation");
    TGExtraSetSharedContainerForTesting(nil);
    NSCAssert(!TGExtraExtensionSnapshot() && !TGExtraPublishExtensionSettings(@{}, nil), @"no entitled group means no extension state");
    puts("PASS extension packet rewriting, TTL flags, account isolation, original-byte handoff, clear epoch, malformed input, queue pressure and lock contention");
} return 0; }
