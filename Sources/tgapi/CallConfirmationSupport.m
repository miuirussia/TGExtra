#import "CallConfirmationSupport.h"
#import "UI/TGExtraLocalization.h"

static __weak UIAlertController *sPendingCallConfirmation;

BOOL TGExtraPresentCallConfirmation(UIView *source, BOOL video, dispatch_block_t start) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"TGExtraConfirmCalls"]) return NO;
    if (!NSThread.isMainThread || !source.window || !start) return YES;
    if (sPendingCallConfirmation) return YES;

    UIWindow *window = source.window;
    UIViewController *presenter = nil;
    for (UIResponder *responder = source; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) {
            presenter = (UIViewController *)responder;
            break;
        }
    }
    if (!presenter) presenter = window.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if (!presenter || presenter.isBeingDismissed || presenter.view.window != window) return YES;

    NSString *titleKey = video ? @"CALL_CONFIRM_VIDEO_TITLE" : @"CALL_CONFIRM_TITLE";
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[TGExtraLocalization localizedStringForKey:titleKey]
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    __block BOOL resolved = NO;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction
        actionWithTitle:[TGExtraLocalization localizedStringForKey:@"CANCEL"]
        style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
            resolved = YES;
            sPendingCallConfirmation = nil;
        }]];
    [alert addAction:[UIAlertAction
        actionWithTitle:[TGExtraLocalization localizedStringForKey:@"CALL_CONFIRM_START"]
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (resolved) return;
            resolved = YES;
            [weakAlert dismissViewControllerAnimated:YES completion:^{
                sPendingCallConfirmation = nil;
                if (source.window == window && presenter.view.window == window) start();
            }];
        }]];
    sPendingCallConfirmation = alert;
    [presenter presentViewController:alert animated:YES completion:nil];
    return YES;
}
