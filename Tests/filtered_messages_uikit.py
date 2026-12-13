#!/usr/bin/env python3
"""Exercise the production compact post control and view/layer restoration."""
from pathlib import Path
import platform
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
if platform.system() != 'Darwin':
    print('SKIP filtered post controls: requires macOS and Mac Catalyst')
    raise SystemExit(0)
sdk = Path(subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip())
frameworks = sdk/'System/iOSSupport/System/Library/Frameworks'
if not (frameworks/'UIKit.framework/Headers/UIKit.h').exists():
    print('SKIP filtered post controls: Mac Catalyst unavailable')
    raise SystemExit(0)
harness = r'''
#import <UIKit/UIKit.h>
#import "UI/FilteredMessages.h"
#import "UI/HostDisplayNode.h"
#import "UI/TGExtraLocalization.h"
#import "Constants.h"
@interface UIButton (FilteredMessageAction)
- (void)toggle;
@end

@interface ASDisplayNode ()
@property UIView *backingView;
@property CGFloat opacity;
@property NSDictionary *state;
@end
@implementation ASDisplayNode
- (UIView *)view { if (!_backingView) _backingView = [UIView new]; return _backingView; }
- (CALayer *)layer { return self.view.layer; }
- (CGFloat)alpha { return self.opacity; }
- (void)setAlpha:(CGFloat)alpha { self.opacity = alpha; self.view.alpha = alpha; }
- (ASDisplayNode *)supernode { return nil; }
- (void)setNeedsLayout { [self.view setNeedsLayout]; }
- (void)layoutIfNeeded { [self.view layoutIfNeeded]; }
@end
static NSUInteger toggles;
@implementation TGExtraFilteredMessages
+ (BOOL)isSupported { return YES; }
+ (BOOL)matchesNode:(ASDisplayNode *)node messageKey:(NSString *)key { return [node.state[@"key"] isEqual:key]; }
+ (NSDictionary *)stateFromNode:(ASDisplayNode *)node { return node.state; }
+ (BOOL)toggleNode:(ASDisplayNode *)node { toggles++; return YES; }
@end
@implementation TGExtraLocalization
+ (instancetype)shared { return [self new]; }
+ (NSString *)localizedStringForKey:(NSString *)key { return key; }
@end
static UIButton *control(UIView *view) {
    for (UIView *child in view.subviews) if ([child isKindOfClass:UIButton.class]) return (id)child;
    return nil;
}
int main(void) { @autoreleasepool {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:YES forKey:kCollapseFilteredMessages];
    ASDisplayNode *node = [ASDisplayNode new];
    [node setAlpha:0.2];
    node.view.frame = CGRectMake(0, 0, 390, 44);
    node.view.isAccessibilityElement = YES;
    UIView *content = [UIView new], *hidden = [UIView new];
    hidden.hidden = YES;
    [node.view addSubview:content]; [node.view addSubview:hidden];
    CALayer *drawing = [CALayer layer]; [node.layer addSublayer:drawing];
    node.state = @{@"key": @"account:peer:namespace:1", @"expanded": @NO, @"height": @700};
    TGExtraUpdateFilteredMessage(node);
    UIButton *button = control(node.view);
    NSCAssert(button && CGRectGetHeight(button.frame) == 44 && !button.hidden && !button.layer.hidden, @"A visible 44pt compact control");
    NSCAssert(content.hidden && hidden.hidden && drawing.hidden && node.view.clipsToBounds && node.alpha == 1, @"Hide original content and use readable opacity");
    NSCAssert(!node.view.isAccessibilityElement && [node.view.accessibilityElements isEqual:@[button]], @"Only the compact control is accessible");
    NSCAssert(TGExtraFilteredMessageHitTest(node, CGPointMake(1, 20), nil) == button, @"Prefer the compact control over native bubble content");
    NSCAssert(!TGExtraFilteredMessageHitTest(node, CGPointMake(10, -1), nil), @"Preserve native date header touches");
    NSCAssert([[button actionsForTarget:button forControlEvent:UIControlEventTouchUpInside] containsObject:@"toggle"], @"Register the tap action");
    // This command-line harness has no UIApplication to dispatch UIControl actions.
    [button toggle];
    NSCAssert(toggles == 1, @"The control requests a native message update");
    UIView *late = [UIView new]; [node.view addSubview:late];
    TGExtraUpdateFilteredMessage(node);
    NSCAssert(late.hidden, @"Hide content added by subsequent native layout passes");
    node.view.frame = CGRectMake(0, 0, 390, 744);
    node.state = @{@"key": @"account:peer:namespace:1", @"expanded": @YES, @"height": @700};
    TGExtraUpdateFilteredMessage(node);
    NSCAssert(!content.hidden && !content.layer.hidden && hidden.hidden && !late.hidden && !drawing.hidden, @"Restore original view and layer visibility exactly");
    NSCAssert(CGRectGetMinY(button.frame) == 700 && node.view.isAccessibilityElement && !node.view.clipsToBounds, @"Expanded control occupies the extra footer and restores accessibility");
    NSCAssert([button.currentTitle isEqual:@"FILTERED_POST_COLLAPSE"], @"Expanded post offers collapse");
    NSCAssert(!TGExtraFilteredMessageHitTest(node, CGPointMake(30, 50), nil), @"Expanded message content keeps native touches");
    NSCAssert(TGExtraFilteredMessageHitTest(node, CGPointMake(30, 720), nil) == button, @"Expanded footer remains tappable");
    node.state = @{@"key": @"account:peer:namespace:1", @"expanded": @NO, @"height": @700};
    TGExtraUpdateFilteredMessage(node);
    [defaults setBool:NO forKey:kCollapseFilteredMessages];
    TGExtraUpdateFilteredMessage(node);
    NSCAssert(!control(node.view) && !content.hidden && hidden.hidden && !drawing.hidden && node.alpha == 0.2, @"Disabling removes the control and restores original content and dimming");
    [defaults setBool:YES forKey:kCollapseFilteredMessages];
    node.state = @{@"key": @"account:peer:namespace:1", @"expanded": @NO, @"height": @700};
    TGExtraUpdateFilteredMessage(node);
    // The host reuses this cell for an ordinary message and resets its opacity.
    node.state = nil;
    [node setAlpha:1.0];
    TGExtraUpdateFilteredMessage(node);
    NSCAssert(!control(node.view) && node.alpha == 1.0, @"An ordinary reused cell must keep its native opacity");
    [defaults removeObjectForKey:kCollapseFilteredMessages];
    puts("PASS compact control, tap, footer geometry, dynamic content, visibility restoration, accessibility and disabling");
} return 0; }
'''
with tempfile.TemporaryDirectory(prefix='tgextra-filtered-uikit-') as directory:
    work = Path(directory)
    main = work/'main.m'
    main.write_text(harness)
    binary = work/'tests'
    subprocess.run(['xcrun', 'clang', '-target', f'{platform.machine()}-apple-ios17.0-macabi',
                    '-isysroot', str(sdk), '-iframework', str(frameworks), '-F', str(frameworks),
                    '-fobjc-arc', '-Werror', '-Wno-objc-property-implementation', '-Wno-deprecated-declarations',
                    '-framework', 'Foundation', '-framework', 'UIKit', '-framework', 'QuartzCore', '-framework', 'CoreGraphics',
                    '-I', str(ROOT/'Sources/tgapi'), str(main),
                    str(ROOT/'Sources/tgapi/UI/FilteredMessageView.m'), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
