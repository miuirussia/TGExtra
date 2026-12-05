#if TGEXTRA_EXTENSION_TARGET
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <dlfcn.h>
#import "../NativeFeatureHooks.h"
#import "SharedContainer.h"

typedef void __attribute__((swiftcall)) (*InternalDelete)(void *, void *, void *, BOOL, void *, void *);
typedef void __attribute__((swiftcall)) (*PostboxDelete)(void *, void *, void *, void * __attribute__((swift_context)));
typedef void __attribute__((swiftcall)) (*PostboxDelegate)(void *, void *, void *, void *, void * __attribute__((swift_context)));
typedef void * __attribute__((swiftcall)) (*GetMessage)(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)));
typedef struct { void *object; void *witness; } NativePeer;
typedef NativePeer __attribute__((swiftcall)) (*GetPeer)(uint32_t, int64_t, void * __attribute__((swift_context)));
typedef void * __attribute__((swiftcall)) (*ResolveGlobalIds)(void *, void * __attribute__((swift_context)));

static void releaseNative(void *object) {
    if (object) ((void (*)(void *))dlsym(RTLD_DEFAULT, "swift_release"))(object);
}

static BOOL protectionEnabled(void) {
    NSDictionary *settings = TGExtraExtensionSnapshot()[@"settings"];
    return [settings[@"TGExtraAntiRevoke"] boolValue] || [settings[@"TGExtraAntiAutoDelete"] boolValue] ||
        [settings[@"TGExtraAntiSelfDestruct"] boolValue] || [settings[@"TGExtraDeletionBanner"] boolValue];
}

static void *filtered(void *transaction, const void *ids) {
    NSString *point = NSBundle.mainBundle.infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"];
    Class policy = NSClassFromString(@"TGExtraNotificationPostbox");
    SEL selector = NSSelectorFromString(@"filterTransaction:ids:");
    if (![point isEqual:@"com.apple.usernotifications.service"] || !transaction || !ids ||
        ![policy respondsToSelector:selector]) return NULL;
    if (!protectionEnabled()) return NULL;
    // Both 13.5 packages use native Array storage and a trivial 24-byte MessageId.
    // The pinned adapters are never installed on an unreviewed host image.
    intptr_t count; memcpy(&count, (const uint8_t *)ids + 16, sizeof(count));
    if (count <= 0 || count > 4096) return NULL;
#ifndef TGEXTRA_EXTENSION_TESTING
    if (!TGExtraIsReviewedPostboxFunction(dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC10getMessageyAA0D0CSgAA0D2IdVF"))) return NULL;
#endif
    if (!dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC10getMessageyAA0D0CSgAA0D2IdVF") ||
        !dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC7getPeeryAA0D0_pSgAA0D2IdVF") ||
        !dlsym(RTLD_DEFAULT, "swift_release")) return NULL;
    return ((void *(*)(id, SEL, id, const void *))objc_msgSend)(policy, selector, (__bridge id)transaction, ids);

}

// Streaming getters keep only the current message/peer alive in the extension.
void *TGExtraNotificationCopyMessage(void *tx, uint32_t ns, int64_t raw, int32_t messageNS, int32_t id) {
    GetMessage get = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC10getMessageyAA0D0CSgAA0D2IdVF");
    uint64_t message = (uint32_t)messageNS | ((uint64_t)(uint32_t)id << 32);
    return get ? TGE_FEATURE_FUNCTION(get, GetMessage)(ns, raw, message, tx) : NULL;
}
void *TGExtraNotificationCopyPeer(void *tx, uint32_t ns, int64_t raw) {
    GetPeer get = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC7getPeeryAA0D0_pSgAA0D2IdVF");
    return get ? get(ns, raw, tx).object : NULL;
}

// C callbacks used by the reviewed offline adapters and jailbreak trampolines.
// Keep the filtered storage alive until the original Swift operation returns.
void TGExtraNotificationDeleteMessages(void *transaction, void *mediaBox, void *ids, BOOL deleteMedia,
                                      void *each, void *context, void *original) {
    void *replacement = filtered(transaction, ids);
    TGE_FEATURE_FUNCTION(original, InternalDelete)(transaction, mediaBox, replacement ?: ids, deleteMedia, each, context);
    releaseNative(replacement);
}

void TGExtraNotificationPostboxDelete(void *transaction, void *ids, void *each, void *context, void *original) {
    void *replacement = filtered(transaction, ids);
    TGE_FEATURE_FUNCTION(original, PostboxDelete)(replacement ?: ids, each, context, transaction);
    releaseNative(replacement);
}

void TGExtraNotificationGlobalDelete(void *transaction, void *ids, void *each, void *context, void *original) {
    void *replacement = NULL;
    ResolveGlobalIds resolve = dlsym(RTLD_DEFAULT, "$s7Postbox11TransactionC019messageIdsForGlobalD0ySayAA9MessageIdVGSays5Int32VGF");
#ifndef TGEXTRA_EXTENSION_TESTING
    if (!TGExtraIsReviewedPostboxFunction((void *)resolve)) resolve = NULL;
#endif
    void *(*allocate)(const void *, size_t, size_t) = dlsym(RTLD_DEFAULT, "swift_allocObject");
    const void *(*objectType)(void *) = dlsym(RTLD_DEFAULT, "swift_getObjectType");
    NSString *point = NSBundle.mainBundle.infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"];
    if (ids && transaction && resolve && allocate && objectType && [point isEqual:@"com.apple.usernotifications.service"] && protectionEnabled()) {
        intptr_t count = *(intptr_t *)((uint8_t *)ids + 16);
        if (count > 0 && count <= 4096) {
            void *resolved = resolve(ids, transaction);
            intptr_t known = resolved ? *(intptr_t *)((uint8_t *)resolved + 16) : 0;
            BOOL valid = known > 0 && known <= 4096;
            for (intptr_t i = 0; valid && i < known; i++) {
                const uint8_t *item = (const uint8_t *)resolved + 32 + i * 24;
                valid = *(const uint32_t *)item <= 1 && *(const int32_t *)(item + 16) == 0;
            }
            void *allowed = valid ? filtered(transaction, resolved) : NULL;
            if (allowed) {
                NSMutableSet<NSNumber *> *protected = [NSMutableSet new];
                for (intptr_t i = 0; i < known; i++) [protected addObject:@(*(int32_t *)((uint8_t *)resolved + 52 + i * 24))];
                intptr_t live = *(intptr_t *)((uint8_t *)allowed + 16);
                for (intptr_t i = 0; i < live; i++) [protected removeObject:@(*(int32_t *)((uint8_t *)allowed + 52 + i * 24))];
                // Preserve unresolved IDs; they cannot be classified or excluded
                // safely. Only IDs proven protected in this transaction disappear.
                replacement = allocate(objectType(ids), 32 + count * 4, 7);
                intptr_t kept = 0;
                for (intptr_t i = 0; i < count; i++) {
                    int32_t id = *(int32_t *)((uint8_t *)ids + 32 + i * 4);
                    if (![protected containsObject:@(id)]) ((int32_t *)((uint8_t *)replacement + 32))[kept++] = id;
                }
                *(intptr_t *)((uint8_t *)replacement + 16) = kept;
                *(uintptr_t *)((uint8_t *)replacement + 24) = (uintptr_t)count << 1;
            }
            releaseNative(allowed); releaseNative(resolved);
        }
    }
    TGE_FEATURE_FUNCTION(original, PostboxDelete)(replacement ?: ids, each, context, transaction);
    releaseNative(replacement);
}

static InternalDelete originalInternalDelete;
static PostboxDelegate originalPostboxDelegate;
static PostboxDelete originalGlobalDelete;
static void __attribute__((swiftcall)) internalDelete(void *tx, void *media, void *ids, BOOL deleteMedia, void *each, void *ctx) {
    TGExtraNotificationDeleteMessages(tx, media, ids, deleteMedia, each, ctx, (void *)originalInternalDelete);
}
static void __attribute__((swiftcall)) postboxDelete(void *ids, void *each, void *ctx, void *operation,
                                                   void *tx __attribute__((swift_context))) {
    // The delegate body is shared by other Transaction methods. Check the exact
    // operation closure before interpreting its argument as [MessageId]. Hooking
    // this 76-byte body avoids overwriting the next function after a 12-byte thunk.
    void *replacement = TGExtraIsNotificationDeleteOperation(operation) ? filtered(tx, ids) : NULL;
    TGE_FEATURE_FUNCTION((void *)originalPostboxDelegate, PostboxDelegate)(replacement ?: ids, each, ctx, operation, tx);
    releaseNative(replacement);
}
static void __attribute__((swiftcall)) globalDelete(void *ids, void *each, void *ctx, void *tx __attribute__((swift_context))) {
    TGExtraNotificationGlobalDelete(tx, ids, each, ctx, (void *)originalGlobalDelete);
}
static void install(const struct mach_header *header, intptr_t slide) {
    TGExtraInstallFeatureHook(header, slide, 1, (void *)internalDelete, (void **)&originalInternalDelete);
    TGExtraInstallFeatureHook(header, slide, 2, (void *)postboxDelete, (void **)&originalPostboxDelegate);
    TGExtraInstallFeatureHook(header, slide, 3, (void *)globalDelete, (void **)&originalGlobalDelete);
}
__attribute__((constructor)) static void installNotificationPostbox(void) {
    NSString *point = NSBundle.mainBundle.infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"];
    if ([point isEqual:@"com.apple.usernotifications.service"]) _dyld_register_func_for_add_image(install);
}
#endif
