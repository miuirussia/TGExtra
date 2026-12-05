#pragma once
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <string.h>
#include "NativeFeatureProfiles.h"
#if __has_feature(ptrauth_calls)
#include <ptrauth.h>
#define TGE_FEATURE_FUNCTION(raw, type) ((type)ptrauth_sign_unauthenticated(ptrauth_strip((void *)(raw), ptrauth_key_function_pointer), ptrauth_key_function_pointer, 0))
#define TGE_FEATURE_ADDRESS(raw) ptrauth_strip((void *)(raw), ptrauth_key_function_pointer)
#else
#define TGE_FEATURE_FUNCTION(raw, type) ((type)(raw))
#define TGE_FEATURE_ADDRESS(raw) ((void *)(raw))
#endif

static inline const uint8_t *TGExtraFeatureUUID(const struct mach_header *raw) {
    if (!raw || raw->magic != MH_MAGIC_64) return NULL;
    const struct mach_header_64 *header = (const void *)raw;
    if (header->sizeofcmds > 1024 * 1024) return NULL;
    const uint8_t *command = (const void *)(header + 1), *end = command + header->sizeofcmds;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (end - command < sizeof(struct load_command)) return NULL;
        const struct load_command *load = (const void *)command;
        if (load->cmdsize < sizeof(*load) || load->cmdsize > end - command) return NULL;
        if (load->cmd == LC_UUID && load->cmdsize == sizeof(struct uuid_command)) return ((const struct uuid_command *)load)->uuid;
        command += load->cmdsize;
    }
    return NULL;
}

static inline int TGExtraIsReviewedPostboxFunction(void *function) {
    Dl_info image;
    if (!dladdr(TGE_FEATURE_ADDRESS(function), &image)) return 0;
    const uint8_t *uuid = TGExtraFeatureUUID(image.dli_fbase);
    if (!uuid) return 0;
    for (size_t i = 0; i < sizeof(TGEFeatureProfiles) / sizeof(*TGEFeatureProfiles); i++)
        if (TGEFeatureProfiles[i].feature == 2 && !memcmp(uuid, TGEFeatureProfiles[i].uuid, 16)) return 1;
    return 0;
}

static inline int TGExtraIsNotificationDeleteOperation(void *operation) {
    operation = TGE_FEATURE_ADDRESS(operation);
    Dl_info image;
    if (!dladdr(operation, &image)) return 0;
    const uint8_t *uuid = TGExtraFeatureUUID(image.dli_fbase);
    if (!uuid) return 0;
    for (size_t i = 0; i < sizeof(TGEFeatureProfiles) / sizeof(*TGEFeatureProfiles); i++) {
        const TGEFeatureProfile *profile = &TGEFeatureProfiles[i];
        if (profile->feature == 2 && operation == (const uint8_t *)image.dli_fbase + profile->operation &&
            !memcmp(uuid, profile->uuid, 16)) return 1;
    }
    return 0;
}

// Jailbreak installation. Sideloaded packages use the matching reviewed adapters
// in Patches/notification-calls-v1. Neither path guesses an unreviewed host ABI.
static inline void TGExtraInstallFeatureHook(const struct mach_header *raw, intptr_t slide,
                                             int feature, void *replacement, void **original) {
    if (*original) return;
    const uint8_t *uuid = TGExtraFeatureUUID(raw);
    if (!uuid) return;
    for (size_t i = 0; i < sizeof(TGEFeatureProfiles) / sizeof(*TGEFeatureProfiles); i++) {
        const TGEFeatureProfile *profile = &TGEFeatureProfiles[i];
        if (profile->feature != feature || memcmp(uuid, profile->uuid, 16)) continue;
        void *target = (void *)(slide + profile->address);
        if (memcmp(target, profile->prefix, 16)) return; // Already patched or owned by another hook.
        void (*hook)(void *, void *, void **) = dlsym(RTLD_DEFAULT, "MSHookFunction");
        if (hook) hook(target, replacement, original);
        return;
    }
}
