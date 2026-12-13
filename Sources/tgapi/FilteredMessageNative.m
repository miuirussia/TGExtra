#import "UI/FilteredMessages.h"
#import "Compatibility.h"
#import "NativeFeatureHooks.h"
#import "FilteredMessageProfiles.h"

typedef struct { void *code, *context; } TGELayoutClosure;
typedef TGELayoutClosure __attribute__((swiftcall)) (*TGELayoutFactory)(void * __attribute__((swift_context)));
extern void TGExtraWrapFilteredMessageLayout(void *, void *, void *, TGELayoutClosure *);
static TGELayoutFactory originals[4];
static BOOL layoutSupported;

static TGELayoutClosure wrapFactory(unsigned index, void *node) {
    TGELayoutClosure result = TGE_FEATURE_FUNCTION((void *)originals[index], TGELayoutFactory)(node);
    TGExtraWrapFilteredMessageLayout(result.code, result.context, node, &result);
    return result;
}
#define FACTORY(N) static TGELayoutClosure __attribute__((swiftcall)) factory##N(void *node __attribute__((swift_context))) { return wrapFactory(N, node); }
FACTORY(0)
FACTORY(1)
FACTORY(2)
FACTORY(3)

BOOL TGExtraFilteredMessageLayoutSupported(void) { return layoutSupported; }

static void installFilteredLayouts(const struct mach_header *header, intptr_t slide) {
    const uint8_t *uuid = TGExtraFeatureUUID(header);
    if (!uuid || memcmp(uuid, TGEFilteredLayoutUUID, 16)) return;
    void (*hook)(void *, void *, void **) = dlsym(RTLD_DEFAULT, "MSHookFunction");
    void *replacements[] = {(void *)factory0, (void *)factory1, (void *)factory2, (void *)factory3};
    NSDictionary *profile = [NSDictionary dictionaryWithContentsOfFile:
        [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"TGExtraFilteredMessages.plist"]];
    NSData *profileUUID = profile[@"UUID"];
    BOOL patched = [profile[@"ABI"] unsignedIntegerValue] == 1 &&
        [profileUUID isKindOfClass:NSData.class] && profileUUID.length == 16 &&
        memcmp(profileUUID.bytes, uuid, 16) == 0;
    if (patched) {
        layoutSupported = YES;
    } else if (hook) {
        for (unsigned i = 0; i < 4; i++) {
            void *target = (void *)(slide + TGEFilteredLayouts[i].address);
            if (memcmp(target, TGEFilteredLayouts[i].prefix, 16)) return;
        }
        for (unsigned i = 0; i < 4; i++) {
            if (!originals[i]) hook((void *)(slide + TGEFilteredLayouts[i].address), replacements[i], (void **)&originals[i]);
        }
        layoutSupported = originals[0] && originals[1] && originals[2] && originals[3];
    }
    TGExtraRecordHookStatus(@"Swiftgram filtered posts", layoutSupported ? @"installed" : @"unavailable: layout adapter");
}

__attribute__((constructor)) static void installFilteredMessages(void) {
    _dyld_register_func_for_add_image(installFilteredLayouts);
}
