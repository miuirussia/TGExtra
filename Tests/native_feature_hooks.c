#include <assert.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <string.h>
#include <mach-o/loader.h>
#include <stdio.h>
static void *base;
static int hooked;
static int testAddress(const void *pointer, Dl_info *info) { info->dli_fbase = base; return pointer != NULL; }
static void testHook(void *target, void *replacement, void **original) { hooked++; *original = target; }
static void *testSymbol(void *handle, const char *name) { return !strcmp(name, "MSHookFunction") ? testHook : NULL; }
#define dladdr testAddress
#define dlsym testSymbol
#include "../Sources/tgapi/NativeFeatureHooks.h"
int main(void) {
    const TGEFeatureProfile *profile = &TGEFeatureProfiles[2];
    assert(profile->feature == 2 && profile->operation && profile->address != profile->operation-12);
    base = calloc(1, profile->address + 64);
    struct mach_header_64 *header = base;
    header->magic = MH_MAGIC_64; header->ncmds = 1; header->sizeofcmds = sizeof(struct uuid_command);
    struct uuid_command *uuid = (void *)(header+1); uuid->cmd = LC_UUID; uuid->cmdsize = sizeof(*uuid);
    memcpy(uuid->uuid, profile->uuid, 16);
    void *operation = (void *)((uintptr_t)base + profile->operation);
    assert(TGExtraIsNotificationDeleteOperation(operation));
    assert(TGExtraIsReviewedPostboxFunction(operation));
    assert(!TGExtraIsNotificationDeleteOperation((char *)operation+4));
    assert(!TGExtraIsNotificationDeleteOperation(NULL));
    uuid->uuid[0] ^= 1; assert(!TGExtraIsNotificationDeleteOperation(operation)); assert(!TGExtraIsReviewedPostboxFunction(operation)); uuid->uuid[0] ^= 1;
    void *target = (void *)((uintptr_t)base+profile->address), *original = NULL;
    memcpy(target, profile->prefix, 16);
    TGExtraInstallFeatureHook((void *)header, (intptr_t)base, 2, testHook, &original);
    assert(hooked == 1 && original == target);
    TGExtraInstallFeatureHook((void *)header, (intptr_t)base, 2, testHook, &original); assert(hooked == 1);
    original = NULL; *(uint32_t *)target = 0x14000000;
    TGExtraInstallFeatureHook((void *)header, (intptr_t)base, 2, testHook, &original); assert(hooked == 1 && !original);
    memcpy(target, profile->prefix, 16); uuid->uuid[0] ^= 1;
    TGExtraInstallFeatureHook((void *)header, (intptr_t)base, 2, testHook, &original); assert(hooked == 1 && !original);
    free(base);
    puts("PASS native runtime safety: exact operation/UUID, unrelated delegate rejection, reviewed prologue, one-shot install and prepatched/future-image bypass");
}
