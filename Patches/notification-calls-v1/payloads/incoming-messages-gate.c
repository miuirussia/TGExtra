#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(void *, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(void *ids, void *replay __attribute__((swift_context))) {
    void (*callback)(void *, void *, _Bool, void *) = dlsym((void *)-2, "TGExtraIncomingReplayDelete");
    if (callback) callback(replay, ids, 0, (void *)Original);
    else Original(ids, replay);
}
