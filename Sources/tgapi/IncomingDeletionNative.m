#import <Foundation/Foundation.h>
#import "NativeFeatureHooks.h"
#import "NativeIncomingProfiles.h"

@interface TGExtraIncomingPolicy : NSObject
+ (id)transactionForReplay:(id)replay;
+ (void *)filterIncomingTransaction:(id)transaction ids:(const void *)ids;
+ (BOOL)protectIncomingRange:(id)transaction namespace:(uint32_t)namespace peer:(int64_t)peer maximum:(int32_t)maximum;
@end
@interface TLParser : NSObject
+ (NSDictionary *)incomingDeletionSnapshot;
+ (BOOL)captureIncomingDeletions:(NSArray *)events snapshot:(NSDictionary *)snapshot;
+ (BOOL)captureIncomingNotices:(NSArray *)events snapshot:(NSDictionary *)snapshot;
+ (BOOL)captureIncomingRange:(NSDictionary *)event snapshot:(NSDictionary *)snapshot;
+ (int32_t)incomingTimerBits:(NSString *)account peer:(int64_t)peer id:(int32_t)identifier;
@end

typedef void __attribute__((swiftcall)) (*ReplayDelete)(void *, void * __attribute__((swift_context)));
typedef void __attribute__((swiftcall)) (*ReplayRange)(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)));
typedef void * __attribute__((swiftcall)) (*GetMessage)(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)));
typedef struct { void *object; void *witness; } NativePeer;
typedef NativePeer __attribute__((swiftcall)) (*GetPeer)(uint32_t, int64_t, void * __attribute__((swift_context)));
typedef void * __attribute__((swiftcall)) (*ResolveGlobalIds)(void *, void * __attribute__((swift_context)));
static ReplayDelete originals[3];
#ifdef TGEXTRA_INCOMING_TESTING
static BOOL testAvailable;
void TGExtraSetIncomingAvailableForTesting(BOOL value) { testAvailable = value; }
#endif

NSDictionary *TGExtraIncomingSnapshot(void) { return [NSClassFromString(@"TLParser") incomingDeletionSnapshot]; }
BOOL TGExtraCaptureIncomingDeletions(NSArray *events, NSDictionary *snapshot) {
    return [NSClassFromString(@"TLParser") captureIncomingDeletions:events snapshot:snapshot];
}
BOOL TGExtraCaptureIncomingNotices(NSArray *events, NSDictionary *snapshot) {
    return [NSClassFromString(@"TLParser") captureIncomingNotices:events snapshot:snapshot];
}
BOOL TGExtraCaptureIncomingRange(NSDictionary *event, NSDictionary *snapshot) {
    return [NSClassFromString(@"TLParser") captureIncomingRange:event snapshot:snapshot];
}
int32_t TGExtraIncomingTimerBits(NSString *account, int64_t peer, int32_t identifier) {
    return [NSClassFromString(@"TLParser") incomingTimerBits:account peer:peer id:identifier];
}
void *TGExtraIncomingCopyMessage(void *tx, uint32_t ns, int64_t raw, int32_t messageNS, int32_t identifier) {
    GetMessage get = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC10getMessageyAA0D0CSgAA0D2IdVF");
    uint64_t message = (uint32_t)messageNS | ((uint64_t)(uint32_t)identifier << 32);
    return get ? TGE_FEATURE_FUNCTION(get, GetMessage)(ns, raw, message, tx) : NULL;
}
void *TGExtraIncomingCopyPeer(void *tx, uint32_t ns, int64_t raw) {
    GetPeer get = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC7getPeeryAA0D0_pSgAA0D2IdVF");
    return get ? TGE_FEATURE_FUNCTION(get, GetPeer)(ns, raw, tx).object : NULL;
}
static void releaseNative(void *object) {
    if (object) ((void (*)(void *))dlsym(RTLD_DEFAULT, "swift_release"))(object);
}

static BOOL reviewedPostbox(void) {
    void *message = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC10getMessageyAA0D0CSgAA0D2IdVF");
    void *peer = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC7getPeeryAA0D0_pSgAA0D2IdVF");
    void *resolve = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC019messageIdsForGlobalD0ySayAA9MessageIdVGSays5Int32VGF");
#ifdef TGEXTRA_INCOMING_TESTING
    return message && peer && resolve;
#else
    return TGExtraIsReviewedPostboxFunction(message) && TGExtraIsReviewedPostboxFunction(peer) &&
        TGExtraIsReviewedPostboxFunction(resolve);
#endif
}

static BOOL readableCode(const struct mach_header *raw, intptr_t slide, const void *address, size_t size) {
    const struct mach_header_64 *header = (const void *)raw;
    const uint8_t *command = (const void *)(header + 1), *end = command + header->sizeofcmds;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (end - command < sizeof(struct load_command)) return NO;
        const struct load_command *load = (const void *)command;
        if (load->cmdsize < sizeof(*load) || load->cmdsize > end - command) return NO;
        if (load->cmd == LC_SEGMENT_64 && load->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *segment = (const void *)load;
            uintptr_t start = (uintptr_t)(slide + segment->vmaddr), pointer = (uintptr_t)address;
            if ((segment->initprot & (VM_PROT_READ | VM_PROT_EXECUTE)) == (VM_PROT_READ | VM_PROT_EXECUTE) &&
                pointer >= start && pointer - start <= segment->vmsize && size <= segment->vmsize - (pointer - start)) return YES;
        }
        command += load->cmdsize;
    }
    return NO;
}

// Used before wire filtering: only defer to native replay once all three reviewed
// adapters are installed. Compare the entire offline gate except relocation bits.
BOOL TGExtraIncomingDeletionAvailable(void) {
#ifdef TGEXTRA_INCOMING_TESTING
    return testAvailable;
#endif
    Class policy = NSClassFromString(@"TGExtraNotificationPostbox");
    if ([NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"appex"] || !reviewedPostbox() ||
        ![policy respondsToSelector:@selector(filterIncomingTransaction:ids:)] ||
        ![policy respondsToSelector:@selector(protectIncomingRange:namespace:peer:maximum:)]) return NO;
    if (originals[0] && originals[1] && originals[2]) return YES;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct mach_header *header = _dyld_get_image_header(i);
        const uint8_t *uuid = TGExtraFeatureUUID(header);
        if (!uuid) continue;
        unsigned matched = 0;
        for (size_t j = 0; j < sizeof(TGEFeatureProfiles) / sizeof(*TGEFeatureProfiles); j++) {
            const TGEFeatureProfile *profile = &TGEFeatureProfiles[j];
            if (profile->feature < 4 || profile->feature > 6 || memcmp(uuid, profile->uuid, 16)) continue;
            const uint8_t *entry = (const uint8_t *)(_dyld_get_image_vmaddr_slide(i) + profile->address);
            if (!readableCode(header, _dyld_get_image_vmaddr_slide(i), entry, 4)) continue;
            uint32_t branch; memcpy(&branch, entry, 4);
            if ((branch & 0xfc000000) != 0x14000000) continue;
            int64_t delta = branch & 0x03ffffff;
            if (delta & 0x02000000) delta -= 0x04000000;
            const uint8_t *gate = (const void *)((uintptr_t)entry + (uintptr_t)(delta * 4));
            Dl_info image;
            const TGEIncomingGate *expected = &TGEIncomingGates[profile->feature - 4];
            if (!readableCode(header, _dyld_get_image_vmaddr_slide(i), gate, expected->size) ||
                !dladdr(gate, &image) || image.dli_fbase != (const void *)header) continue;
            BOOL valid = YES;
            for (size_t byte = 0; byte < expected->size; byte++) {
                if ((gate[byte] & expected->mask[byte]) != (expected->bytes[byte] & expected->mask[byte])) { valid = NO; break; }
            }
            if (valid) matched |= 1u << (profile->feature - 4);
        }
        if (matched == 7) return YES;
    }
    return NO;
}

static void *filtered(id transaction, const void *ids) {
    if (!transaction || !ids || !reviewedPostbox()) return NULL;
    Class policy = NSClassFromString(@"TGExtraNotificationPostbox");
    if (![policy respondsToSelector:@selector(filterIncomingTransaction:ids:)]) return NULL;
    return [(id)policy filterIncomingTransaction:transaction ids:ids];
}

static void *filteredGlobals(id transaction, void *ids) {
    if (!transaction || !ids || !reviewedPostbox()) return NULL;
    ResolveGlobalIds resolve = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC019messageIdsForGlobalD0ySayAA9MessageIdVGSays5Int32VGF");
    void *(*allocate)(const void *, size_t, size_t) = dlsym(RTLD_DEFAULT, "swift_allocObject");
    const void *(*objectType)(void *) = dlsym(RTLD_DEFAULT, "swift_getObjectType");
    intptr_t count = *(intptr_t *)((uint8_t *)ids + 16);
    if (!allocate || !objectType || count <= 0 || count > 4096) return NULL;
    void *resolved = TGE_FEATURE_FUNCTION(resolve, ResolveGlobalIds)(ids, (__bridge void *)transaction);
    intptr_t known = resolved ? *(intptr_t *)((uint8_t *)resolved + 16) : 0;
    BOOL valid = known > 0 && known <= 4096;
    for (intptr_t i = 0; valid && i < known; i++) {
        const uint8_t *item = (const uint8_t *)resolved + 32 + i * 24;
        valid = *(const uint32_t *)item <= 1 && *(const int32_t *)(item + 16) == 0;
    }
    void *allowed = valid ? filtered(transaction, resolved) : NULL;
    void *replacement = NULL;
    if (allowed) {
        NSMutableSet<NSNumber *> *protected = [NSMutableSet new];
        for (intptr_t i = 0; i < known; i++) [protected addObject:@(*(int32_t *)((uint8_t *)resolved + 52 + i * 24))];
        intptr_t live = *(intptr_t *)((uint8_t *)allowed + 16);
        for (intptr_t i = 0; i < live; i++) [protected removeObject:@(*(int32_t *)((uint8_t *)allowed + 52 + i * 24))];
        replacement = allocate(objectType(ids), 32 + count * 4, 7);
        intptr_t kept = 0;
        for (intptr_t i = 0; i < count; i++) {
            int32_t identifier = *(int32_t *)((uint8_t *)ids + 32 + i * 4);
            if (![protected containsObject:@(identifier)]) ((int32_t *)((uint8_t *)replacement + 32))[kept++] = identifier;
        }
        *(intptr_t *)((uint8_t *)replacement + 16) = kept;
        *(uintptr_t *)((uint8_t *)replacement + 24) = (uintptr_t)count << 1;
    }
    releaseNative(allowed); releaseNative(resolved);
    return replacement;
}

void TGExtraIncomingReplayDelete(void *replay, void *ids, BOOL global, void *original) {
    void *replacement = NULL;
    // These callbacks are installed exclusively on ReplayContext's incoming
    // methods. Shared Transaction and manual deletion entry points remain intact.
    if (replay && ids && ![NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"appex"]) {
        Class policy = NSClassFromString(@"TGExtraNotificationPostbox");
        if ([policy respondsToSelector:@selector(transactionForReplay:)]) {
            id transaction = [(id)policy transactionForReplay:(__bridge id)replay];
            replacement = global ? filteredGlobals(transaction, ids) : filtered(transaction, ids);
        }
    }
    TGE_FEATURE_FUNCTION(original, ReplayDelete)(replacement ?: ids, replay);
    releaseNative(replacement);
}

void TGExtraIncomingReplayRange(void *replay, uint32_t ns, int64_t peer, uint64_t message, void *original) {
    if (replay && !(uint32_t)message && ![NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"appex"] && reviewedPostbox()) {
        Class policy = NSClassFromString(@"TGExtraNotificationPostbox");
        if ([policy respondsToSelector:@selector(transactionForReplay:)] &&
            [policy respondsToSelector:@selector(protectIncomingRange:namespace:peer:maximum:)]) {
            id transaction = [(id)policy transactionForReplay:(__bridge id)replay];
            if ([(id)policy protectIncomingRange:transaction namespace:ns peer:peer maximum:(int32_t)(message >> 32)]) return;
        }
    }
    TGE_FEATURE_FUNCTION(original, ReplayRange)(ns, peer, message, replay);
}

static void __attribute__((swiftcall)) replayGlobals(void *ids, void *replay __attribute__((swift_context))) {
    TGExtraIncomingReplayDelete(replay, ids, YES, (void *)originals[0]);
}
static void __attribute__((swiftcall)) replayMessages(void *ids, void *replay __attribute__((swift_context))) {
    TGExtraIncomingReplayDelete(replay, ids, NO, (void *)originals[1]);
}
static void __attribute__((swiftcall)) replayRange(uint32_t ns, int64_t peer, uint64_t message, void *replay __attribute__((swift_context))) {
    TGExtraIncomingReplayRange(replay, ns, peer, message, (void *)originals[2]);
}
static void install(const struct mach_header *header, intptr_t slide) {
    TGExtraInstallFeatureHook(header, slide, 4, (void *)replayGlobals, (void **)&originals[0]);
    TGExtraInstallFeatureHook(header, slide, 5, (void *)replayMessages, (void **)&originals[1]);
    TGExtraInstallFeatureHook(header, slide, 6, (void *)replayRange, (void **)&originals[2]);
}
__attribute__((constructor)) static void installIncomingDeletion(void) {
    if (![NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"appex"]) _dyld_register_func_for_add_image(install);
}
