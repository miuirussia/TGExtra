#include <stdint.h>
#if __has_feature(ptrauth_calls)
#include <ptrauth.h>
#endif

typedef void __attribute__((swiftcall)) (*TGEFilteredLayout)(void * __attribute__((swift_indirect_result)),
    void *, void *, uint32_t, uint32_t, uint64_t, void * __attribute__((swift_context)));
extern void TGExtraInvokeFilteredMessageLayout(void *, void *, void *, void *, uint32_t, uint32_t, uint64_t);
extern void swift_release(void *);

// Match the reviewed closure's x0-x4 inputs, x8 indirect result and x20 context.
static void __attribute__((swiftcall)) filteredLayout(void *result __attribute__((swift_indirect_result)),
    void *item, void *params, uint32_t top, uint32_t bottom, uint64_t header,
    void *context __attribute__((swift_context))) {
    TGExtraInvokeFilteredMessageLayout(context, result, item, params, top, bottom, header);
}

void *TGExtraFilteredLayoutEntry(void) { return (void *)filteredLayout; }
void TGExtraReleaseFilteredLayout(void *context) { if (context) swift_release(context); }
void TGExtraCallFilteredLayout(void *code, void *context, void *result, void *item, void *params,
                               uint32_t top, uint32_t bottom, uint64_t header) {
#if __has_feature(ptrauth_calls)
    code = ptrauth_sign_unauthenticated(ptrauth_strip(code, ptrauth_key_function_pointer), ptrauth_key_function_pointer, 0);
#endif
    ((TGEFilteredLayout)code)(result, item, params, top, bottom, header, context);
}

void TGExtraRequestFilteredMessageUpdate(void *code, void *context, uint32_t peerNamespace,
                                         int64_t peer, int32_t messageNamespace, int32_t id) {
    typedef struct { uint32_t peerNamespace; int64_t peer; int32_t namespace, id; } MessageId;
    typedef void __attribute__((swiftcall)) (*Update)(MessageId, _Bool, void *, void * __attribute__((swift_context)));
#if __has_feature(ptrauth_calls)
    code = ptrauth_sign_unauthenticated(ptrauth_strip(code, ptrauth_key_function_pointer), ptrauth_key_function_pointer, 0);
#endif
    ((Update)code)((MessageId){peerNamespace, peer, messageNamespace, id}, 0, 0, context);
}
