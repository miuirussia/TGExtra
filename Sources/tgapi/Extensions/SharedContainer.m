#import "SharedContainer.h"
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>
#include <math.h>

static const NSUInteger packetLimit = 256 * 1024;
// Notices cannot consume either protected reservation, even in a mixed batch.
static const NSUInteger laneCounts[] = {64, 128, 128, 64};
static const NSUInteger laneBytes[] = {2 * 1024 * 1024, 4 * 1024 * 1024, 4 * 1024 * 1024, 512 * 1024};
static const NSUInteger timerLimit = 8192;
#ifdef TGEXTRA_EXTENSION_TESTING
static NSURL *testContainer;
void TGExtraSetSharedContainerForTesting(NSURL *root) { testContainer = root; }
static NSInteger testDeletionWriteFailure = -1;
void TGExtraFailDeletionWriteForTesting(NSInteger index) { testDeletionWriteFailure = index; }
#endif

NSURL *TGExtraSharedContainerURL(void) {
#ifdef TGEXTRA_EXTENSION_TESTING
    return testContainer;
#else
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *group = bundle.infoDictionary[@"TGExtraSharedAppGroup"];
    if (![group isKindOfClass:NSString.class] || ![group hasPrefix:@"group."]) {
        NSString *identifier = bundle.bundleIdentifier;
        if ([bundle.bundlePath.pathExtension isEqual:@"appex"]) {
            NSURL *app = bundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
            identifier = [NSBundle bundleWithURL:app].bundleIdentifier;
        }
        if (!identifier.length) return nil;
        group = [@"group." stringByAppendingString:identifier];
    }
    return [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
#endif
}

static NSURL *directory(void) {
    NSURL *root = TGExtraSharedContainerURL();
    return root ? [root URLByAppendingPathComponent:@"Library/Application Support/TGExtraExtension" isDirectory:YES] : nil;
}

static BOOL locked(BOOL (^body)(NSURL *), NSError **error) {
    NSURL *root = directory();
    if (!root || ![NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES
        attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} error:error]) return NO;
    int fd = open([root URLByAppendingPathComponent:@"queue.lock"].fileSystemRepresentation, O_CREAT | O_RDWR | O_NOFOLLOW, 0600);
    if (fd < 0) return NO;
    // Extensions must never wait for the application's database / UI work.
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) { close(fd); return NO; }
    BOOL result = body(root);
    flock(fd, LOCK_UN); close(fd);
    return result;
}

static NSDictionary *readPlist(NSURL *url, NSUInteger limit) {
    NSNumber *size;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nil] || size.unsignedLongLongValue > limit) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
    id value = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static BOOL writePlist(NSDictionary *value, NSURL *url, NSError **error) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    return data && [data writeToURL:url options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:error];
}

static BOOL syncFile(NSURL *url) {
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
    BOOL durable = fd >= 0 && fsync(fd) == 0;
    if (fd >= 0) close(fd);
    int parent = open(url.URLByDeletingLastPathComponent.fileSystemRepresentation, O_RDONLY);
    durable = durable && parent >= 0 && fsync(parent) == 0;
    if (parent >= 0) close(parent);
    return durable;
}

static BOOL integer(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() &&
        [value doubleValue] == (double)[value longLongValue];
}

BOOL TGExtraPublishExtensionSettings(NSDictionary<NSString *, id> *settings, NSError **error) {
    // An allowlist prevents ghost/send/UI settings leaking into an extension.
    NSArray *keys = @[@"TGExtraAntiRevoke", @"TGExtraAntiEdit", @"TGExtraAntiAutoDelete", @"TGExtraAntiSelfDestruct", @"TGExtraDeletionBanner"];
    NSMutableDictionary *filtered = [NSMutableDictionary new];
    for (NSString *key in keys) {
        id value = settings[key];
        if (value && ![value isKindOfClass:NSNumber.class]) return NO;
        filtered[key] = @([value boolValue]);
    }
    for (NSString *key in @[@"TGExtraAntiRevokePrivate", @"TGExtraAntiRevokeGroups", @"TGExtraAntiRevokeChannels",
                            @"TGExtraDeletionBannerPrivate", @"TGExtraDeletionBannerGroups", @"TGExtraDeletionBannerChannels"]) {
        id value = settings[key];
        if (value && ![value isKindOfClass:NSNumber.class]) return NO;
        filtered[key] = value ?: @YES;
    }
    id exclusions = settings[@"TGExtraAntiRevokeExcludedPeers"] ?: @[];
    if (![exclusions isKindOfClass:NSArray.class] || [exclusions count] > 1000) return NO;
    for (id peer in exclusions) {
        if (![peer isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)peer) == CFBooleanGetTypeID() ||
            [peer longLongValue] == 0 || [peer longLongValue] == LLONG_MIN ||
            [peer doubleValue] != (double)[peer longLongValue]) return NO;
    }
    filtered[@"TGExtraAntiRevokeExcludedPeers"] = exclusions;
    __block NSError *localError;
    BOOL success = locked(^BOOL(NSURL *root) {
        NSURL *url = [root URLByAppendingPathComponent:@"settings.plist"];
        NSDictionary *old = readPlist(url, 16 * 1024);
        NSString *epoch = [old[@"epoch"] isKindOfClass:NSString.class] ? old[@"epoch"] : NSUUID.UUID.UUIDString;
        return writePlist(@{@"version": @1, @"epoch": epoch, @"settings": filtered}, url, &localError);
    }, &localError);
    if (!success && error) *error = localError;
    return success;
}

NSDictionary *TGExtraExtensionSnapshot(void) {
    NSURL *root = directory();
    NSDictionary *value = root ? readPlist([root URLByAppendingPathComponent:@"settings.plist"], 16 * 1024) : nil;
    if ([value[@"version"] integerValue] != 1 || ![value[@"epoch"] isKindOfClass:NSString.class] ||
        ![value[@"settings"] isKindOfClass:NSDictionary.class]) return nil;
    return value;
}

static BOOL validAccount(NSString *account) {
    if (![account isKindOfClass:NSString.class] || ![account hasPrefix:@"account-"] || account.length <= 8 || account.length > 28) return NO;
    return [[account substringFromIndex:8] rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location == NSNotFound;
}

static NSArray<NSURL *> *entries(NSURL *root) {
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:root includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 error:nil];
    NSMutableArray *candidates = [files mutableCopy] ?: [NSMutableArray new];
    for (NSURL *url in files) if ([url.lastPathComponent hasPrefix:@"packet-"] && [url.lastPathComponent hasSuffix:@"-batch-d"]) {
        [candidates addObjectsFromArray:[NSFileManager.defaultManager contentsOfDirectoryAtURL:url
            includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 error:nil] ?: @[]];
    }
    return [[candidates filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL *url, NSDictionary *bindings) {
        return [url.lastPathComponent hasPrefix:@"packet-"] && [url.pathExtension isEqual:@"plist"];
    }]] sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent compare:b.lastPathComponent];
    }];
}

static BOOL removeEntry(NSURL *url, NSURL *root, NSError **error) {
    if (![NSFileManager.defaultManager removeItemAtURL:url error:error]) return NO;
    NSURL *parent = url.URLByDeletingLastPathComponent;
    if (![parent isEqual:root] &&
        [NSFileManager.defaultManager contentsOfDirectoryAtURL:parent includingPropertiesForKeys:nil options:0 error:nil].count == 0)
        return [NSFileManager.defaultManager removeItemAtURL:parent error:error];
    return YES;
}

static BOOL removePendingDeletionBatches(NSURL *root, NSError **error) {
    for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:0 error:error]) {
        if ([url.lastPathComponent hasPrefix:@"pending-packet-"] &&
            ![NSFileManager.defaultManager removeItemAtURL:url error:error]) return NO;
    }
    return YES;
}

static NSUInteger lane(NSURL *url) {
    if ([url.lastPathComponent hasSuffix:@"-h.plist"]) return 0;
    if ([url.lastPathComponent hasSuffix:@"-d.plist"]) return 2;
    if ([url.lastPathComponent hasSuffix:@"-n.plist"]) return 3;
    return 1; // Existing handoffs are never treated as disposable history.
}

static BOOL enqueueLocked(NSDictionary *record, NSURL *root, NSUInteger priority) {
        NSArray *files = [entries(root) filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL *url, NSDictionary *bindings) {
            return lane(url) == priority;
        }]];
        unsigned long long bytes = 0;
        for (NSURL *url in files) { NSNumber *size; [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil]; bytes += size.unsignedLongLongValue; }
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (!data || data.length > packetLimit + 32 * 1024 || data.length > laneBytes[priority]) return NO;
        if (priority && (files.count >= laneCounts[priority] || bytes + data.length > laneBytes[priority])) return NO;
        NSString *name = [NSString stringWithFormat:@"packet-%020llu-%@-%@.plist",
            (unsigned long long)(NSDate.date.timeIntervalSince1970 * 1000000), NSUUID.UUID.UUIDString, @[@"h", @"r", @"d", @"n"][priority]];
        NSURL *url = [root URLByAppendingPathComponent:name];
        if (![data writeToURL:url options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil]) return NO;
        if (!syncFile(url)) { [NSFileManager.defaultManager removeItemAtURL:url error:nil]; return NO; }
        // Commit the new original before reclaiming older, unmodified observations.
        NSUInteger count = files.count + 1;
        bytes += data.length;
        for (NSURL *old in files) {
            if (count <= laneCounts[priority] && bytes <= laneBytes[priority]) break;
            NSNumber *size; [old getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            if (![NSFileManager.defaultManager removeItemAtURL:old error:nil]) {
                [NSFileManager.defaultManager removeItemAtURL:url error:nil]; return NO;
            }
            count--; bytes -= size.unsignedLongLongValue;
        }
        return YES;
}

static BOOL enqueue(NSDictionary *record, NSDictionary *snapshot, NSUInteger priority) {
    return locked(^BOOL(NSURL *root) {
        NSDictionary *current = TGExtraExtensionSnapshot();
        if (![current[@"epoch"] isEqual:snapshot[@"epoch"]]) return NO;
        return enqueueLocked(record, root, priority);
    }, nil);
}

BOOL TGExtraEnqueueExtensionPacket(NSData *packet, NSString *account, int32_t function, NSData *request, NSDictionary *snapshot) {
    if (!validAccount(account) || packet.length < 4 || packet.length > packetLimit || request.length > 4096 || !snapshot) return NO;
    return enqueue(@{@"version": @1, @"account": account, @"function": @(function), @"packet": packet,
        @"request": request ?: NSData.data, @"snapshot": snapshot, @"postboxDeletions": @YES}, snapshot, 0);
}

static BOOL enqueueDeletions(NSArray<NSDictionary *> *events, NSDictionary *snapshot, BOOL notices) {
    if (!events.count || events.count > 4096 || !snapshot) return NO;
    for (NSDictionary *event in events) {
        if (![event isKindOfClass:NSDictionary.class] || !validAccount(event[@"account"]) ||
            !integer(event[@"peer"]) || [event[@"peer"] longLongValue] == 0 || [event[@"peer"] longLongValue] == LLONG_MIN ||
            !integer(event[@"id"]) || [event[@"id"] longLongValue] <= 0 || [event[@"id"] longLongValue] > INT32_MAX ||
            !integer(event[@"namespace"]) || [event[@"namespace"] longLongValue] != 0 ||
            ![event[@"date"] isKindOfClass:NSNumber.class] || !isfinite([event[@"date"] doubleValue]) || [event[@"date"] doubleValue] <= 0 ||
            ![event[@"text"] isKindOfClass:NSString.class] || [event[@"text"] length] > 32768) return NO;
    }
    if (notices) return enqueue(@{@"version": @1, @"deletions": events, @"snapshot": snapshot, @"noticeOnly": @YES}, snapshot, 3);
    // Each envelope stays within the existing reader bound. Keep all identities
    // and full available text; the native reader already bounds aggregate text.
    NSMutableArray<NSData *> *envelopes = [NSMutableArray new];
    NSMutableArray<NSDictionary *> *chunk = [NSMutableArray new];
    NSUInteger estimated = 0;
    for (NSDictionary *event in events) {
        NSUInteger size = [event[@"text"] lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 512;
        if (chunk.count && (chunk.count >= 128 || estimated + size > 192 * 1024)) {
            NSData *data = [NSPropertyListSerialization dataWithPropertyList:@{@"version": @1, @"deletions": chunk,
                @"snapshot": snapshot, @"noticeOnly": @NO} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            if (!data || data.length > packetLimit + 32 * 1024) return NO;
            [envelopes addObject:data]; [chunk removeAllObjects]; estimated = 0;
        }
        [chunk addObject:event]; estimated += size;
    }
    NSData *last = [NSPropertyListSerialization dataWithPropertyList:@{@"version": @1, @"deletions": chunk,
        @"snapshot": snapshot, @"noticeOnly": @NO} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!last || last.length > packetLimit + 32 * 1024) return NO;
    [envelopes addObject:last];
    return locked(^BOOL(NSURL *root) {
        if (![TGExtraExtensionSnapshot()[@"epoch"] isEqual:snapshot[@"epoch"]]) return NO;
        // A previous process may have died before publishing its directory.
        // This lock proves no writer is still using those invisible files.
        if (!removePendingDeletionBatches(root, nil)) return NO;
        NSUInteger count = envelopes.count;
        unsigned long long bytes = 0;
        for (NSData *data in envelopes) bytes += data.length;
        for (NSURL *url in entries(root)) if (lane(url) == 2) {
            NSNumber *size;
            if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nil]) return NO;
            count++; bytes += size.unsignedLongLongValue;
        }
        // Preflight the complete protected batch. Notices and other lanes cannot
        // reserve this space. No existing receipt is evicted or overwritten.
        if (count > laneCounts[2] || bytes > laneBytes[2]) return NO;
        NSString *identifier = [NSString stringWithFormat:@"packet-%020llu-%@",
            (unsigned long long)(NSDate.date.timeIntervalSince1970 * 1000000), NSUUID.UUID.UUIDString];
        NSURL *staged = [root URLByAppendingPathComponent:[@"pending-" stringByAppendingString:identifier] isDirectory:YES];
        NSURL *published = [root URLByAppendingPathComponent:[identifier stringByAppendingString:@"-batch-d"] isDirectory:YES];
        if (![NSFileManager.defaultManager createDirectoryAtURL:staged withIntermediateDirectories:NO
            attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication} error:nil]) return NO;
        NSUInteger index = 0;
        for (NSData *data in envelopes) {
            NSString *name = [NSString stringWithFormat:@"%@-%04lu-d.plist", identifier, (unsigned long)index];
            NSURL *url = [staged URLByAppendingPathComponent:name];
            BOOL saved = YES;
#ifdef TGEXTRA_EXTENSION_TESTING
            saved = testDeletionWriteFailure != (NSInteger)index;
#endif
            saved = saved && [data writeToURL:url options:NSDataWritingAtomic |
                NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil] && syncFile(url);
            if (!saved) {
                // Pending directories are invisible to the consumer, including
                // after a crash or a failed cleanup. Publish only a whole batch.
                [NSFileManager.defaultManager removeItemAtURL:staged error:nil];
                return NO;
            }
            index++;
        }
        if (![NSFileManager.defaultManager moveItemAtURL:staged toURL:published error:nil]) {
            [NSFileManager.defaultManager removeItemAtURL:staged error:nil];
            return NO;
        }
        if (!syncFile(published)) { [NSFileManager.defaultManager removeItemAtURL:published error:nil]; return NO; }
        return YES;
    }, nil);
}

BOOL TGExtraEnqueueExtensionDeletions(NSArray<NSDictionary *> *events, NSDictionary *snapshot) {
    return enqueueDeletions(events, snapshot, NO);
}

BOOL TGExtraEnqueueExtensionNotices(NSArray<NSDictionary *> *events, NSDictionary *snapshot) {
    return enqueueDeletions(events, snapshot, YES);
}

NSDictionary *TGExtraExtensionTimers(void) {
    NSURL *root = directory();
    return root ? readPlist([root URLByAppendingPathComponent:@"timers.plist"], 2 * 1024 * 1024) : nil;
}

// A fact is renewable. Unconsumed originals are pinned; only facts whose original
// is committed in the app archive may leave the bounded recent-fact cache.
static NSDictionary *timerState(NSArray<NSDictionary *> *facts, NSString *account,
                                NSDictionary *snapshot, NSString *receipt) {
    if (!validAccount(account) || facts.count > 2000) return nil;
    NSDictionary *old = TGExtraExtensionTimers();
    if (![old[@"epoch"] isEqual:snapshot[@"epoch"]]) old = nil;
    NSMutableDictionary *values = [old[@"values"] isKindOfClass:NSDictionary.class] ? [old[@"values"] mutableCopy] : [NSMutableDictionary new];
    NSMutableArray *order = [old[@"order"] isKindOfClass:NSArray.class] ? [old[@"order"] mutableCopy] : [values.allKeys mutableCopy];
    NSMutableDictionary *pending = [old[@"pending"] isKindOfClass:NSDictionary.class] ? [old[@"pending"] mutableCopy] : [NSMutableDictionary new];
    if (old && !old[@"pending"]) for (NSString *key in values) pending[key] = @"legacy";
    for (NSDictionary *fact in facts) {
        if (![fact isKindOfClass:NSDictionary.class] || !integer(fact[@"peer"]) || [fact[@"peer"] longLongValue] == 0 ||
            [fact[@"peer"] longLongValue] == LLONG_MIN || !integer(fact[@"id"]) || [fact[@"id"] longLongValue] <= 0 ||
            [fact[@"id"] longLongValue] > INT32_MAX || !integer(fact[@"flags"]) ||
            [fact[@"flags"] longLongValue] < 1 || [fact[@"flags"] longLongValue] > 3) return nil;
        NSString *key = [NSString stringWithFormat:@"%@:%@:%@", account, fact[@"peer"], fact[@"id"]];
        values[key] = @([values[key] intValue] | [fact[@"flags"] intValue]);
        pending[key] = receipt;
        [order removeObject:key]; [order addObject:key];
    }
    for (NSString *key in order.copy) {
        if (values.count <= timerLimit) break;
        if (pending[key]) continue;
        [values removeObjectForKey:key]; [order removeObject:key];
    }
    if (values.count > timerLimit) return nil; // No original may be evicted before durable consumption.
    return @{@"epoch": snapshot[@"epoch"], @"values": values, @"order": order, @"pending": pending};
}

static BOOL saveTimers(NSDictionary *state, NSURL *root) {
    NSURL *url = [root URLByAppendingPathComponent:@"timers.plist"];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return data && data.length <= 2 * 1024 * 1024 &&
        [data writeToURL:url options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil] && syncFile(url);
}

BOOL TGExtraRememberExtensionTimers(NSArray<NSDictionary *> *facts, NSString *account, NSDictionary *snapshot) {
    if (!facts.count) return YES;
    return locked(^BOOL(NSURL *root) {
        if (![TGExtraExtensionSnapshot()[@"epoch"] isEqual:snapshot[@"epoch"]]) return NO;
        NSDictionary *state = timerState(facts, account, snapshot, @"legacy");
        return state && saveTimers(state, root);
    }, nil);
}

BOOL TGExtraEnqueueProtectedExtensionPacket(NSData *packet, NSString *account, int32_t function,
                                           NSData *request, NSDictionary *snapshot, NSArray<NSDictionary *> *facts) {
    if (!validAccount(account) || packet.length < 4 || packet.length > packetLimit || request.length > 4096 || !snapshot) return NO;
    return locked(^BOOL(NSURL *root) {
        if (![TGExtraExtensionSnapshot()[@"epoch"] isEqual:snapshot[@"epoch"]]) return NO;
        NSString *receipt = NSUUID.UUID.UUIDString;
        NSDictionary *state = facts.count ? timerState(facts, account, snapshot, receipt) : nil;
        if (facts.count && !state) return NO;
        NSDictionary *record = @{@"version": @1, @"account": account, @"function": @(function), @"packet": packet,
            @"request": request ?: NSData.data, @"snapshot": snapshot, @"postboxDeletions": @YES, @"timerReceipt": receipt};
        if (!enqueueLocked(record, root, 1)) return NO;
        // Even a failed timer write now has a durable original/receipt to drain.
        // Return original host bytes on failure; never leave an orphan pinned fact.
        return !facts.count || saveTimers(state, root);
    }, nil);
}

static BOOL acknowledgeTimers(NSString *receipt, NSURL *root) {
    if (![receipt isKindOfClass:NSString.class]) return YES;
    NSDictionary *old = TGExtraExtensionTimers();
    if (!old) return YES;
    NSMutableDictionary *pending = [old[@"pending"] mutableCopy] ?: [NSMutableDictionary new];
    BOOL changed = NO;
    for (NSString *key in pending.allKeys) if ([pending[key] isEqual:receipt]) {
        [pending removeObjectForKey:key]; changed = YES;
    }
    if (!changed) return YES;
    NSMutableDictionary *state = old.mutableCopy; state[@"pending"] = pending;
    return saveTimers(state, root);
}

BOOL TGExtraDrainExtensionPackets(BOOL (^consumer)(NSDictionary *)) {
    return locked(^BOOL(NSURL *root) {
        NSDictionary *snapshot = TGExtraExtensionSnapshot();
        for (NSURL *url in entries(root)) {
            NSDictionary *record = readPlist(url, packetLimit + 32 * 1024);
            NSData *packet = record[@"packet"], *request = record[@"request"];
            BOOL packetValid = validAccount(record[@"account"]) &&
                [packet isKindOfClass:NSData.class] && packet.length >= 4 && packet.length <= packetLimit &&
                [request isKindOfClass:NSData.class] && request.length <= 4096;
            BOOL deletionValid = [record[@"deletions"] isKindOfClass:NSArray.class] && [record[@"deletions"] count] > 0;
            BOOL valid = [record[@"version"] integerValue] == 1 && (packetValid || deletionValid) &&
                [record[@"snapshot"] isKindOfClass:NSDictionary.class] &&
                [record[@"snapshot"][@"epoch"] isEqual:snapshot[@"epoch"]];
            if (valid && !consumer(record) && ![record[@"noticeOnly"] boolValue]) return NO;
            if (valid && !acknowledgeTimers(record[@"timerReceipt"], root)) return NO;
            if (!removeEntry(url, root, nil)) return NO;
        }
        // Old-version facts have no per-packet receipt. A complete durable drain
        // is the upgrade receipt; partial/failed drains must keep them pinned.
        return acknowledgeTimers(@"legacy", root);
    }, nil);
}

BOOL TGExtraClearExtensionHistory(NSError **error) {
    __block NSError *localError;
    BOOL success = locked(^BOOL(NSURL *root) {
        if (!removePendingDeletionBatches(root, &localError)) return NO;
        NSDictionary *old = TGExtraExtensionSnapshot();
        if (!writePlist(@{@"version": @1, @"epoch": NSUUID.UUID.UUIDString, @"settings": old[@"settings"] ?: @{}},
            [root URLByAppendingPathComponent:@"settings.plist"], &localError)) return NO;
        NSURL *timers = [root URLByAppendingPathComponent:@"timers.plist"];
        if ([NSFileManager.defaultManager fileExistsAtPath:timers.path] &&
            ![NSFileManager.defaultManager removeItemAtURL:timers error:&localError]) return NO;
        for (NSURL *url in entries(root)) if (!removeEntry(url, root, &localError)) return NO;
        return YES;
    }, &localError);
    if (!success && error) *error = localError;
    return success;
}
