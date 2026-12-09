#!/usr/bin/env python3
"""Exercise production call hooks/presenter against a deterministic UIKit model."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
UIKIT = r'''
#import <Foundation/Foundation.h>
@class UIWindow, UIViewController, UIAlertAction;
typedef NS_ENUM(NSInteger, UIGestureRecognizerState) { UIGestureRecognizerStatePossible, UIGestureRecognizerStateEnded };
typedef NS_ENUM(NSInteger, UIAlertControllerStyle) { UIAlertControllerStyleAlert };
typedef NS_ENUM(NSInteger, UIAlertActionStyle) { UIAlertActionStyleDefault, UIAlertActionStyleCancel };
@interface UIResponder : NSObject
@property(nonatomic, weak) UIResponder *nextResponder;
@end
@interface UIView : UIResponder
@property(nonatomic, weak) UIWindow *window;
@end
@interface UIWindow : UIView
@property(nonatomic,getter=isKeyWindow) BOOL keyWindow;
@property(nonatomic, strong) UIViewController *rootViewController;
@end
@interface UIViewController : UIResponder
@property(nonatomic, strong) UIView *view;
@property(nonatomic, strong) UIViewController *presentedViewController;
@property(nonatomic, weak) UIViewController *presentingViewController;
@property(nonatomic, getter=isBeingDismissed) BOOL beingDismissed;
@property(nonatomic, copy) dispatch_block_t dismissal;
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(dispatch_block_t)completion;
- (void)dismissViewControllerAnimated:(BOOL)animated completion:(dispatch_block_t)completion;
- (void)completeDismissal;
@end
@interface UITapGestureRecognizer : NSObject
@property(nonatomic, weak) UIView *view;
@property(nonatomic) UIGestureRecognizerState state;
- (instancetype)initWithTarget:(id)target action:(SEL)action;
@end
@interface UIAlertAction : NSObject
@property(nonatomic, copy) NSString *title;
@property(nonatomic) UIAlertActionStyle style;
@property(nonatomic, copy) void (^handler)(UIAlertAction *);
+ (instancetype)actionWithTitle:(NSString *)title style:(UIAlertActionStyle)style handler:(void (^)(UIAlertAction *))handler;
@end
@interface UIAlertController : UIViewController
@property(nonatomic, copy) NSString *title;
@property(nonatomic, strong) NSMutableArray<UIAlertAction *> *actions;
+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(UIAlertControllerStyle)style;
- (void)addAction:(UIAlertAction *)action;
@end

typedef NS_ENUM(NSInteger, UISceneActivationState) { UISceneActivationStateForegroundActive };
typedef NS_ENUM(NSInteger, UIApplicationState) { UIApplicationStateActive, UIApplicationStateBackground };
@interface UIScene : NSObject
@property UISceneActivationState activationState;
@end
@interface UIWindowScene : UIScene
@property NSArray<UIWindow *> *windows;
@end
@interface UIApplication : NSObject
@property NSSet<UIScene *> *connectedScenes;
@property UIApplicationState applicationState;
+ (instancetype)sharedApplication;
@end
'''

HARNESS = r'''
#import <Foundation/Foundation.h>
#import "CallConfirmationSupport.h"
#import "UI/TGExtraLocalization.h"
@implementation UIResponder @end
@implementation UIView @end
@implementation UIWindow @end
@implementation UIScene @end
@implementation UIWindowScene @end
@implementation UIApplication
+ (instancetype)sharedApplication { static id value; if (!value) value = [self new]; return value; }
@end
@implementation UIViewController
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(dispatch_block_t)completion {
    self.presentedViewController = controller;
    controller.presentingViewController = self;
    controller.view.window = self.view.window;
    if (completion) completion();
}
- (void)dismissViewControllerAnimated:(BOOL)animated completion:(dispatch_block_t)completion { self.dismissal = completion; }
- (void)completeDismissal {
    self.presentingViewController.presentedViewController = nil;
    dispatch_block_t body = self.dismissal;
    self.dismissal = nil;
    if (body) body();
}
@end
@implementation UITapGestureRecognizer
- (instancetype)initWithTarget:(id)target action:(SEL)action { return [super init]; }
@end
@implementation UIAlertAction
+ (instancetype)actionWithTitle:(NSString *)title style:(UIAlertActionStyle)style handler:(void (^)(UIAlertAction *))handler {
    UIAlertAction *action = [self new]; action.title = title; action.style = style; action.handler = handler; return action;
}
@end
@implementation UIAlertController
+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(UIAlertControllerStyle)style {
    UIAlertController *alert = [self new]; alert.title = title; alert.actions = [NSMutableArray new]; alert.view = [UIView new]; return alert;
}
- (void)addAction:(UIAlertAction *)action { [self.actions addObject:action]; }
@end
@implementation TGExtraLocalization
+ (instancetype)shared { return [self new]; }
+ (NSString *)localizedStringForKey:(NSString *)key { return [@"localized:" stringByAppendingString:key]; }
@end
@implementation TGExtraCallTargets
+ (BOOL)hasCurrentCall:(id)manager { return [[manager valueForKey:@"active"] boolValue]; }
@end
'''

TESTS = r'''
extern BOOL TGExtraConfirmOutgoingCall(void *, void *, uint32_t, int64_t, BOOL, BOOL, void *, void *);
typedef struct { uint64_t ns, peer, tag; } Result;
static NSUInteger calls;
static Result __attribute__((swiftcall)) host(void *context, void *witness, uint32_t ns, int64_t peer, BOOL video, BOOL end, void *manager __attribute__((swift_context))) {
    NSCAssert(context && witness == (void *)1 && ns == 0 && peer == 42 && manager, @"Preserve all native arguments including swiftself");
    calls++; return (Result){0,0,0x10000};
}
@interface Manager : NSObject
@property BOOL active;
@end
@implementation Manager @end
static UIAlertController *alert(UIViewController *presenter) { return (UIAlertController *)presenter.presentedViewController; }
static void resolve(UIViewController *presenter, BOOL start) {
    UIAlertController *value = alert(presenter); NSCAssert(value, @"Expected a confirmation");
    UIAlertAction *action = value.actions[start ? 1 : 0]; action.handler(action);
    if (start) [value completeDismissal]; else presenter.presentedViewController = nil;
}
int main(void) { @autoreleasepool {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id previous = [defaults objectForKey:@"TGExtraConfirmCalls"];
    UIWindow *window = [UIWindow new]; window.keyWindow = YES;
    UIViewController *presenter = [UIViewController new]; presenter.view = [UIView new]; presenter.view.window = window;
    window.rootViewController = presenter;
    UIWindowScene *scene = [UIWindowScene new]; scene.windows = @[window];
    UIApplication.sharedApplication.connectedScenes = [NSSet setWithObject:scene];
    NSObject *context = [NSObject new]; Manager *manager = [Manager new];
    BOOL (^gate)(BOOL,BOOL) = ^BOOL(BOOL video, BOOL end) {
        return TGExtraConfirmOutgoingCall((__bridge void *)context,(void *)1,0,42,video,end,(__bridge void *)manager,(void *)host);
    };
    [defaults removeObjectForKey:@"TGExtraConfirmCalls"];
    NSCAssert(!gate(NO,NO) && calls == 0 && !alert(presenter), @"Default off forwards the native request");
    [defaults setBool:YES forKey:@"TGExtraConfirmCalls"];
    NSCAssert(gate(NO,NO) && calls == 0, @"Common gate defers the call");
    NSCAssert([alert(presenter).title isEqual:@"localized:CALL_CONFIRM_TITLE"], @"Audio localization");
    UIAlertController *first = alert(presenter);
    NSCAssert(gate(NO,NO) && first == alert(presenter), @"Duplicate requests cannot create duplicate alerts");
    resolve(presenter,NO); NSCAssert(calls == 0, @"Cancel never starts a call");
    NSCAssert(gate(YES,NO), @"Video goes through same gate");
    NSCAssert([alert(presenter).title isEqual:@"localized:CALL_CONFIRM_VIDEO_TITLE"], @"Video localization");
    resolve(presenter,YES); NSCAssert(calls == 1, @"Confirm invokes the original exactly once");
    manager.active = YES;
    NSCAssert(!gate(NO,NO) && !alert(presenter), @"Preserve Telegram's native already-in-progress handling");
    NSCAssert(gate(NO,YES), @"Replacing an existing call also requires confirmation"); resolve(presenter,NO);
    manager.active = NO;
    NSCAssert(gate(NO,NO), @"A new call can be requested after cancel");
    manager.active = YES; resolve(presenter,YES); NSCAssert(calls == 1, @"Another call appearing while alert is up cancels stale request");
    manager.active = NO;
    NSCAssert(gate(NO,NO), @"Next confirmation");
    UIApplication.sharedApplication.applicationState = UIApplicationStateBackground;
    resolve(presenter,YES); NSCAssert(calls == 1, @"Background transition cancels pending confirmation");
    UIApplication.sharedApplication.applicationState = UIApplicationStateActive;
    UIViewController *modal = [UIViewController new]; modal.view = [UIView new]; modal.view.window = window;
    presenter.presentedViewController = modal; presenter.view.window = nil;
    NSCAssert(gate(NO,NO) && alert(modal), @"Calls from a full-screen modal use its visible presenter");
    resolve(modal,YES); NSCAssert(calls == 2, @"The detached root controller must not swallow a modal call");
    if (previous) [defaults setObject:previous forKey:@"TGExtraConfirmCalls"]; else [defaults removeObjectForKey:@"TGExtraConfirmCalls"];
    puts("PASS common outgoing-call gate: default off, audio/video, cancel, one-shot confirm, duplicates, native in-progress flow, stale call and background cancellation");
} return 0; }
'''
with tempfile.TemporaryDirectory(prefix='tgextra-call-confirmation-') as tmp:
    work=Path(tmp);(work/'UIKit').mkdir();(work/'UIKit/UIKit.h').write_text(UIKIT)
    main=work/'main.m';main.write_text(HARNESS+TESTS)
    binary=work/'tests'
    subprocess.run(['clang','-fobjc-arc','-fblocks','-Werror','-framework','Foundation','-I',str(work),'-I',str(ROOT/'Sources/tgapi'),str(main),str(ROOT/'Sources/tgapi/CallConfirmationSupport.m'),str(ROOT/'Sources/tgapi/CallConfirmationNative.m'),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],check=True)

    main=work/'main.swift'
    main.write_text(r'''import Foundation
private enum GroupCall { case group(NSObject), conferenceSource(NSObject) }
// PresentationCallManagerImpl stores these values; the public-facing accessors
// are computed and must never be the fields used for reflection.
private class Manager {
    var currentCallValue: NSObject?
    var currentCall: NSObject? { currentCallValue }
    var currentGroupCallValue: GroupCall?
    var currentGroupCall: GroupCall? { currentGroupCallValue }
}
private let manager = Manager()
assert(HostValueReader.storedField("currentCall", in: manager) == nil)
assert(!CallTargets.hasCurrentCall(manager))
manager.currentCallValue = NSObject(); assert(CallTargets.hasCurrentCall(manager))
manager.currentCallValue = nil; manager.currentGroupCallValue = .group(NSObject()); assert(CallTargets.hasCurrentCall(manager))
manager.currentGroupCallValue = .conferenceSource(NSObject()); assert(CallTargets.hasCurrentCall(manager))
manager.currentGroupCallValue = nil; assert(!CallTargets.hasCurrentCall(manager))
print("PASS real Swift call-manager reflection: idle, individual, group and conference calls")
''')
    subprocess.run(['swiftc',str(ROOT/'Sources/tgapi/HostValueReader.swift'),str(ROOT/'Sources/tgapi/CallTargets.swift'),str(main),'-o',str(work/'reflection')],check=True)
    subprocess.run([str(work/'reflection')],check=True)

# Pin the reflection fields to the supplied reference binaries when available, rather
# than assuming that a similarly named computed Swift property is stored.
import struct
import sys
import zipfile
sys.path.insert(0, str(ROOT / 'Tools/RustBridge'))
from macho import MachO
for filename in ('Telegram_v13.5.ipa', 'Swiftgram_v13.5.1.ipa'):
    ipa = ROOT / 'packages' / filename
    if not ipa.exists():
        print('SKIP optional field metadata:', ipa.name)
        continue
    with zipfile.ZipFile(ipa) as archive:
        member = next(n for n in archive.namelist() if n.endswith('/TelegramUIFramework.framework/TelegramUIFramework'))
        image = MachO(archive.read(member))
    address, offset, size = image.sections['__swift5_fieldmd']
    data = image.data
    def field_name(position):
        delta, = struct.unpack_from('<i', data, position)
        target = image.offset(address + position - offset + delta)
        return data[target:data.index(b'\0', target)].decode('utf-8')
    position, managers = offset, []
    while position + 16 <= offset + size:
        _, width, count = struct.unpack_from('<HHI', data, position + 8)
        assert width >= 12 and position + 16 + width * count <= offset + size
        fields = {field_name(position + 16 + i * width + 8) for i in range(count)}
        if {'getDeviceAccessData', 'currentGroupCallValue'} <= fields:
            managers.append(fields)
        position += 16 + width * count
    assert len(managers) == 1 and 'currentCallValue' in managers[0] and 'currentCall' not in managers[0]
    print('PASS', ipa.name, 'stored call-manager metadata matches the upstream-shaped regression fixture')
