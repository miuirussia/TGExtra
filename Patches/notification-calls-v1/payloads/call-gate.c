#include <stdint.h>
typedef struct { uint64_t ns, peer, tag; } Result;
typedef Result __attribute__((swiftcall)) (*Request)(void *, void *, uint32_t, int64_t, _Bool, _Bool, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern Result __attribute__((swiftcall)) Original(void *, void *, uint32_t, int64_t, _Bool, _Bool, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
Result __attribute__((swiftcall)) Gate(void *context, void *witness, uint32_t ns, int64_t peer, _Bool video, _Bool end, void *manager __attribute__((swift_context))) {
    _Bool (*confirm)(void *, void *, uint32_t, int64_t, _Bool, _Bool, void *, void *) = dlsym((void *)-2, "TGExtraConfirmOutgoingCall");
    if (confirm && confirm(context, witness, ns, peer, video, end, manager, (void *)Original)) return (Result){0, 0, 0x10000};
    return Original(context, witness, ns, peer, video, end, manager);
}
