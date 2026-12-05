#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(void *, void *, void *, _Bool, void *, void *);
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(void *tx, void *media, void *ids, _Bool remove, void *each, void *context) {
    void (*callback)(void *, void *, void *, _Bool, void *, void *, void *) = dlsym((void *)-2, "TGExtraNotificationDeleteMessages");
    if (callback) callback(tx, media, ids, remove, each, context, (void *)Original);
    else Original(tx, media, ids, remove, each, context);
}
