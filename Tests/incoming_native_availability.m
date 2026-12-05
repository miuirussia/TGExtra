#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>
#include <assert.h>

static uint8_t *core, *postbox;
static const size_t coreSize = 0x500000;
static uint32_t imageCount(void) { return core != NULL; }
static const struct mach_header *imageHeader(uint32_t index) { return (const void *)core; }
static intptr_t imageSlide(uint32_t index) { return (intptr_t)core; }
static void registerImage(void (*callback)(const struct mach_header *, intptr_t)) {}
static int imageAddress(const void *pointer, Dl_info *info) {
    uintptr_t value = (uintptr_t)pointer;
    if (core && value >= (uintptr_t)core && value < (uintptr_t)core + coreSize) { info->dli_fbase = core; return 1; }
    if (postbox && value >= (uintptr_t)postbox && value < (uintptr_t)postbox + 512) { info->dli_fbase = postbox; return 1; }
    return 0;
}
static void *symbol(void *handle, const char *name) { return postbox && strstr(name, "$s7Postbox") ? postbox + 256 : NULL; }
#define _dyld_image_count imageCount
#define _dyld_get_image_header imageHeader
#define _dyld_get_image_vmaddr_slide imageSlide
#define _dyld_register_func_for_add_image registerImage
#define dladdr imageAddress
#define dlsym symbol
#include "../Sources/tgapi/IncomingDeletionNative.m"

@interface TGExtraNotificationPostbox : NSObject
+ (void *)filterIncomingTransaction:(id)transaction ids:(const void *)ids;
+ (BOOL)protectIncomingRange:(id)transaction namespace:(uint32_t)namespace peer:(int64_t)peer maximum:(int32_t)maximum;
@end
@implementation TGExtraNotificationPostbox
+ (void *)filterIncomingTransaction:(id)transaction ids:(const void *)ids { return NULL; }
+ (BOOL)protectIncomingRange:(id)transaction namespace:(uint32_t)namespace peer:(int64_t)peer maximum:(int32_t)maximum { return NO; }
@end

static struct uuid_command *makeImage(uint8_t *base, size_t size, const uint8_t *uuidBytes) {
    struct mach_header_64 *header = (void *)base;
    header->magic = MH_MAGIC_64; header->ncmds = 2;
    header->sizeofcmds = sizeof(struct uuid_command) + sizeof(struct segment_command_64);
    struct uuid_command *uuid = (void *)(header + 1);
    uuid->cmd = LC_UUID; uuid->cmdsize = sizeof(*uuid); memcpy(uuid->uuid, uuidBytes, 16);
    struct segment_command_64 *segment = (void *)(uuid + 1);
    segment->cmd = LC_SEGMENT_64; segment->cmdsize = sizeof(*segment); segment->vmsize = size;
    segment->initprot = VM_PROT_READ | VM_PROT_EXECUTE;
    return uuid;
}
int main(void) { @autoreleasepool {
    core = calloc(1, coreSize); postbox = calloc(1, 512);
    const TGEFeatureProfile *profiles[3] = {NULL};
    for (size_t i = 0; i < sizeof(TGEFeatureProfiles) / sizeof(*TGEFeatureProfiles); i++) {
        const TGEFeatureProfile *profile = &TGEFeatureProfiles[i];
        if (profile->feature >= 4 && profile->feature <= 6 && !profiles[profile->feature - 4]) profiles[profile->feature - 4] = profile;
    }
    struct uuid_command *uuid = makeImage(core, coreSize, profiles[0]->uuid);
    struct uuid_command *postboxUUID = makeImage(postbox, 512, TGEFeatureProfiles[2].uuid);
    for (int i = 0; i < 3; i++) memcpy(core + profiles[i]->address, profiles[i]->prefix, 16);
    assert(!TGExtraIncomingDeletionAvailable());
    for (int i = 0; i < 3; i++) {
        size_t gate = 0x4f0000 + i * 0x400;
        memcpy(core + gate, TGEIncomingGates[i].bytes, TGEIncomingGates[i].size);
        uint32_t branch = 0x14000000 | ((gate - profiles[i]->address) / 4);
        memcpy(core + profiles[i]->address, &branch, 4);
        assert(TGExtraIncomingDeletionAvailable() == (i == 2));
    }
    core[0x4f0000] ^= 1; assert(!TGExtraIncomingDeletionAvailable()); core[0x4f0000] ^= 1;
    memcpy(core + 0x400000, TGEIncomingGates[0].bytes, TGEIncomingGates[0].size);
    uint32_t backwards = 0x14000000 | (uint32_t)(((int64_t)0x400000 - (int64_t)profiles[0]->address) / 4 & 0x03ffffff);
    memcpy(core + profiles[0]->address, &backwards, 4); assert(TGExtraIncomingDeletionAvailable());
    uuid->uuid[0] ^= 1; assert(!TGExtraIncomingDeletionAvailable()); uuid->uuid[0] ^= 1;
    postboxUUID->uuid[0] ^= 1; assert(!TGExtraIncomingDeletionAvailable()); postboxUUID->uuid[0] ^= 1;
    // A branch within the image whose payload extends outside readable code is
    // rejected before touching its bytes.
    uint32_t original; memcpy(&original, core + profiles[2]->address, 4);
    uint32_t outside = 0x14000000 | ((coreSize - 4 - profiles[2]->address) / 4);
    memcpy(core + profiles[2]->address, &outside, 4); assert(!TGExtraIncomingDeletionAvailable());
    memcpy(core + profiles[2]->address, &original, 4); assert(TGExtraIncomingDeletionAvailable());
    free(core); core = NULL; free(postbox); postbox = NULL;
    assert(!TGExtraIncomingDeletionAvailable());
    puts("PASS incoming readiness: all three complete relocated gates, exact Core/Postbox UUIDs, partial install, corruption, executable bounds and unsupported images");
} return 0; }
