#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(uint32_t ns, int64_t peer, uint64_t message, void *replay __attribute__((swift_context))) {
    void (*callback)(void *, uint32_t, int64_t, uint64_t, void *) = dlsym((void *)-2, "TGExtraIncomingReplayRange");
    if (callback) callback(replay, ns, peer, message, (void *)Original);
    else Original(ns, peer, message, replay);
}
