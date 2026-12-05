#import <UIKit/UIKit.h>
#import "../Constants.h"
#import "TGExtraLocalization.h"
#import "EventNavigation.h"

#define TGLoc(key) [TGExtraLocalization localizedStringForKey:(key)]

@interface TGExtraDeletionBanner : NSObject
@property(nonatomic, strong) UIButton *button;
@property(nonatomic, copy) NSDictionary *event;
@property(nonatomic) NSUInteger generation;
@end

@implementation TGExtraDeletionBanner
- (void)deleted:(NSNotification *)note {
    if (![NSUserDefaults.standardUserDefaults boolForKey:kDeletionBanner] ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive || ![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) if (candidate.isKeyWindow) window = candidate;
    }
    if (!window) return;
    [self.button removeFromSuperview];
    self.event = note.userInfo;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    self.button = button;
    button.backgroundColor = UIColor.secondarySystemBackgroundColor;
    button.layer.cornerRadius = 16;
    button.layer.shadowOpacity = 0.15;
    button.layer.shadowRadius = 8;
    button.layer.shadowOffset = CGSizeMake(0, 3);
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 2;
    button.contentEdgeInsets = UIEdgeInsetsMake(12, 16, 12, 16);
    NSString *name = [self.event[@"name"] length] ? self.event[@"name"] : TGLoc(@"DELETION_BANNER_UNKNOWN");
    [button setTitle:[NSString stringWithFormat:TGLoc(@"DELETION_BANNER_EVENT"), name] forState:UIControlStateNormal];
    button.accessibilityHint = TGLoc(@"DELETION_BANNER_HINT");
    [button addTarget:self action:@selector(openChat) forControlEvents:UIControlEventTouchUpInside];
    UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(dismiss)];
    swipe.direction = UISwipeGestureRecognizerDirectionUp;
    [button addGestureRecognizer:swipe];
    [button addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPressed:)]];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [window addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.topAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.topAnchor constant:8],
        [button.centerXAnchor constraintEqualToAnchor:window.centerXAnchor],
        [button.leadingAnchor constraintGreaterThanOrEqualToAnchor:window.safeAreaLayoutGuide.leadingAnchor constant:16],
        [button.trailingAnchor constraintLessThanOrEqualToAnchor:window.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [button.heightAnchor constraintGreaterThanOrEqualToConstant:44]
    ]];
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        button.alpha = 0;
        [UIView animateWithDuration:0.2 animations:^{ button.alpha = 1; }];
    }
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, button.currentTitle);
    NSUInteger generation = ++self.generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.generation == generation) [self dismiss];
    });
}
- (void)dismiss { ++self.generation; [self.button removeFromSuperview]; self.button = nil; self.event = nil; }
- (void)openChat { NSDictionary *event = self.event; [self dismiss]; TGExtraOpenEventChat(event); }
- (void)longPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIViewController *host = self.button.window.rootViewController;
    while (host.presentedViewController) host = host.presentedViewController;
    if (!host) return;
    [self dismiss];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"DELETION_BANNER_TITLE")
        message:TGLoc(@"DELETION_BANNER_DISABLE") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"DELETION_BANNER_TURN_OFF") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:kDeletionBanner];
        if (!TGExtraSavePreferences()) [NSUserDefaults.standardUserDefaults setBool:YES forKey:kDeletionBanner];
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}
@end

__attribute__((constructor)) static void TGExtraInstallDeletionBanner(void) {
    if ([NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"appex"]) return;
    static TGExtraDeletionBanner *banner;
    banner = [TGExtraDeletionBanner new];
    [NSNotificationCenter.defaultCenter addObserver:banner selector:@selector(deleted:) name:@"TGExtraDeletionBanner" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:banner selector:@selector(dismiss) name:UIApplicationDidEnterBackgroundNotification object:nil];
}
