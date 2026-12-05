#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdint.h>

extern void *TGETestCopyMessage(void *, uint32_t, int64_t, int32_t, int32_t);
extern void *TGETestCopyPeer(void *, uint32_t, int64_t);
typedef struct { void *object, *witness; } NativePeer;
void * __attribute__((swiftcall)) testGetMessage(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)))
    __asm__("_$s7Postbox11TransactionC10getMessageyAA0D0CSgAA0D2IdVF");
void * __attribute__((swiftcall)) testGetMessage(uint32_t ns, int64_t peer, uint64_t message, void *tx __attribute__((swift_context))) {
    return TGETestCopyMessage(tx, ns, peer, (int32_t)message, (int32_t)(message >> 32));
}
NativePeer __attribute__((swiftcall)) testGetPeer(uint32_t, int64_t, void * __attribute__((swift_context)))
    __asm__("_$s7Postbox11TransactionC7getPeeryAA0D0_pSgAA0D2IdVF");
NativePeer __attribute__((swiftcall)) testGetPeer(uint32_t ns, int64_t peer, void *tx __attribute__((swift_context))) {
    return (NativePeer){TGETestCopyPeer(tx, ns, peer), NULL};
}

extern void *TGETestResolveGlobal(void *, void *);
void * __attribute__((swiftcall)) testResolveGlobal(void *, void * __attribute__((swift_context)))
    __asm__("_$s7Postbox11TransactionC019messageIdsForGlobalD0ySayAA9MessageIdVGSays5Int32VGF");
void * __attribute__((swiftcall)) testResolveGlobal(void *ids, void *tx __attribute__((swift_context))) { return TGETestResolveGlobal(tx, ids); }
extern void __attribute__((swiftcall)) TGEGlobalGate(void *, void *, void *, void * __attribute__((swift_context)));
void __attribute__((swiftcall)) TGEOriginalGlobal(void *ids, void *each, void *context, void *tx __attribute__((swift_context))) {
    const uint8_t *bytes = ids;
    NSCAssert(*(intptr_t *)(bytes+16) == 2 && *(int32_t *)(bytes+32) == 100 && *(int32_t *)(bytes+36) == 104,
        @"Exact scoped global-ID filter preserves private and unresolved IDs");
}
void TGETestRunGlobal(void *tx, void *ids) { TGEGlobalGate(ids, NULL, NULL, tx); }

@interface TestNotificationBundle : NSBundle @end
@implementation TestNotificationBundle
- (NSDictionary *)infoDictionary { return @{ @"NSExtension": @{@"NSExtensionPointIdentifier": @"com.apple.usernotifications.service"} }; }
@end
extern void __attribute__((swiftcall)) TGECoreGate(void *, void *, void *, BOOL, void *, void *);
extern void __attribute__((swiftcall)) TGEPostboxGate(void *, void *, void *, void * __attribute__((swift_context)));
static void *expectedTransaction;
static NSUInteger calls;
void __attribute__((swiftcall)) TGEOriginalPostbox(void *ids, void *each, void *context, void *tx __attribute__((swift_context))) {
    NSCAssert(tx == expectedTransaction && each == (void *)0x1234 && context == (void *)0x5678, @"Preserve swiftself and callback context");
    const uint8_t *bytes = ids;
    NSCAssert(*(intptr_t *)(bytes+16) == 2 && *(int32_t *)(bytes+52) == 100 && *(int32_t *)(bytes+76) == 103,
        @"Only the two unprotected messages reach the original Postbox method");
    calls++;
}
void __attribute__((swiftcall)) TGEOriginalCore(void *tx, void *media, void *ids, BOOL remove, void *each, void *context) {
    NSCAssert(tx == expectedTransaction && media == (void *)0x99 && remove, @"Preserve APNs deletion parameters");
    TGEPostboxGate(ids, each, context, tx);
}
void TGETestRunAdapters(void *transaction, void *ids) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        static id bundle; bundle = [TestNotificationBundle new];
        method_setImplementation(class_getClassMethod(NSBundle.class, @selector(mainBundle)), imp_implementationWithBlock(^id(id cls) { return bundle; }));
    });
    expectedTransaction = transaction;
    TGECoreGate(transaction, (void *)0x99, ids, YES, (void *)0x1234, (void *)0x5678);
    NSCAssert(calls == 1, @"APNs and downstream Postbox adapters call the original exactly once");
}
