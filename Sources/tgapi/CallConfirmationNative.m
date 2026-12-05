#import "CallConfirmationSupport.h"
#import "NativeFeatureHooks.h"
#import <objc/message.h>

typedef struct { uint64_t namespace, peer, tag; } TGECallResult;
typedef TGECallResult __attribute__((swiftcall)) (*RequestCall)(void *, void *, uint32_t, int64_t, BOOL, BOOL,
                                                              void * __attribute__((swift_context)));
static RequestCall originalRequestCall;

// The reviewed protocol witness has context in x0/x1, PeerId in x2/x3,
// isVideo/endCurrentIfAny in x4/x5 and swiftself in x20. RequestCallResult is
// returned in x0/x1/x2; .requested is exactly (0, 0, 0x10000) in both packages.
BOOL TGExtraConfirmOutgoingCall(void *context, void *witness, uint32_t peerNamespace, int64_t peer,
                               BOOL video, BOOL endCurrent, void *manager, void *rawOriginal) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"TGExtraConfirmCalls"]) return NO;
    if (!context || !witness || !manager || !rawOriginal || peerNamespace > 3 || peer <= 0) return NO;
    if (!NSThread.isMainThread) return YES;
    id nativeManager = (__bridge id)manager;
    // Let Telegram report an existing call without replacing its native flow.
    if (!endCurrent && [TGExtraCallTargets hasCurrentCall:nativeManager]) return NO;
    Class observerClass = NSClassFromString(@"CXCallObserver");
    id observer = [observerClass new];
    for (id call in [observer valueForKey:@"calls"]) {
        if (![[call valueForKey:@"hasEnded"] boolValue] && !endCurrent) return NO;
    }
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive || ![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) if (candidate.isKeyWindow) window = candidate;
    }
    if (!window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return YES;
    UIViewController *presenter = window.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    // Retain the native Swift class references for the asynchronous confirmation.
    id nativeContext = (__bridge id)context;
    RequestCall original = TGE_FEATURE_FUNCTION(rawOriginal, RequestCall);
    return TGExtraPresentCallConfirmation(presenter.view, video, ^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        if (!endCurrent && [TGExtraCallTargets hasCurrentCall:nativeManager]) return;
        (void)original((__bridge void *)nativeContext, witness, peerNamespace, peer, video, endCurrent, (__bridge void *)nativeManager);
    });
}

static TGECallResult __attribute__((swiftcall)) requestCall(void *context, void *witness, uint32_t ns, int64_t peer,
                                                          BOOL video, BOOL end, void *manager __attribute__((swift_context))) {
    if (TGExtraConfirmOutgoingCall(context, witness, ns, peer, video, end, manager, (void *)originalRequestCall))
        return (TGECallResult){0, 0, 0x10000};
    return TGE_FEATURE_FUNCTION((void *)originalRequestCall, RequestCall)(context, witness, ns, peer, video, end, manager);
}

static void install(const struct mach_header *header, intptr_t slide) {
    TGExtraInstallFeatureHook(header, slide, 0, (void *)requestCall, (void **)&originalRequestCall);
}
__attribute__((constructor)) static void installCallConfirmation(void) {
    if (![NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"appex"]) _dyld_register_func_for_add_image(install);
}
