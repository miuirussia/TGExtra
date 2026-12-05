#import <Foundation/Foundation.h>
#include <stdint.h>

extern void *TGETestCopyMessage(void *, uint32_t, int64_t, int32_t, int32_t);
extern void *TGETestCopyPeer(void *, uint32_t, int64_t);
extern void *TGETestResolveGlobal(void *, void *);
extern void TGETestDidReplay(void *, void *, BOOL);
extern void TGETestDidRange(void *, uint32_t, int64_t, uint64_t);
typedef struct { void *object, *witness; } NativePeer;

// Match the actual exported Swift ABI: MessageId's two Int32 values share x2.
void * __attribute__((swiftcall)) incomingGetMessage(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)))
    __asm__("_$s7Postbox11TransactionC10getMessageyAA0D0CSgAA0D2IdVF");
void * __attribute__((swiftcall)) incomingGetMessage(uint32_t ns, int64_t peer, uint64_t message, void *tx __attribute__((swift_context))) {
    return TGETestCopyMessage(tx, ns, peer, (int32_t)message, (int32_t)(message >> 32));
}
NativePeer __attribute__((swiftcall)) incomingGetPeer(uint32_t, int64_t, void * __attribute__((swift_context)))
    __asm__("_$s7Postbox11TransactionC7getPeeryAA0D0_pSgAA0D2IdVF");
NativePeer __attribute__((swiftcall)) incomingGetPeer(uint32_t ns, int64_t peer, void *tx __attribute__((swift_context))) {
    return (NativePeer){TGETestCopyPeer(tx, ns, peer), NULL};
}
void * __attribute__((swiftcall)) incomingResolveGlobal(void *, void * __attribute__((swift_context)))
    __asm__("_$s7Postbox11TransactionC019messageIdsForGlobalD0ySayAA9MessageIdVGSays5Int32VGF");
void * __attribute__((swiftcall)) incomingResolveGlobal(void *ids, void *tx __attribute__((swift_context))) { return TGETestResolveGlobal(tx, ids); }

extern void __attribute__((swiftcall)) TGEIncomingGlobalsGate(void *, void * __attribute__((swift_context)));
extern void __attribute__((swiftcall)) TGEIncomingMessagesGate(void *, void * __attribute__((swift_context)));
void __attribute__((swiftcall)) TGEOriginalIncomingGlobals(void *ids, void *replay __attribute__((swift_context))) { TGETestDidReplay(replay, ids, YES); }
void __attribute__((swiftcall)) TGEOriginalIncomingMessages(void *ids, void *replay __attribute__((swift_context))) { TGETestDidReplay(replay, ids, NO); }
void TGETestRunReplay(void *replay, void *ids, BOOL global) {
    if (global) TGEIncomingGlobalsGate(ids, replay); else TGEIncomingMessagesGate(ids, replay);
}
void TGETestManualDelete(void *replay, void *ids) { TGEOriginalIncomingMessages(ids, replay); }

extern void __attribute__((swiftcall)) TGEIncomingRangeGate(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)));
void __attribute__((swiftcall)) TGEOriginalIncomingRange(uint32_t ns, int64_t peer, uint64_t message, void *replay __attribute__((swift_context))) {
    TGETestDidRange(replay, ns, peer, message);
}
void TGETestRunRange(void *replay, uint32_t ns, int64_t peer, uint64_t message) { TGEIncomingRangeGate(ns, peer, message, replay); }
