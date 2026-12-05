#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(void *, void *, void *, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(void *ids, void *each, void *context, void *tx __attribute__((swift_context))) {
    void (*callback)(void *, void *, void *, void *, void *) = dlsym((void *)-2, "TGExtraNotificationPostboxDelete");
    if (callback) callback(tx, ids, each, context, (void *)Original);
    else Original(ids, each, context, tx);
}
