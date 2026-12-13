#!/usr/bin/env python3
"""Exercise the real backing-view lifecycle, scheduler and notification updater on macOS."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
source = (ROOT / 'Sources/tgapi/UI/MessageBadges.x').read_text()
updater = source[source.index('static NSHashTable *activeMessageNodes = nil;'):]
updater = updater[:updater.index('void TGExtraStartMessageBadges(')]
for group, method in [('TGExtraMessageViewLayout', 'layoutSubviews'), ('TGExtraMessageViewWindow', 'didMoveToWindow')]:
    updater = updater.replace(f'%group {group}\n%hook _ASDisplayView', f'@implementation _ASDisplayView ({group})', 1)
    updater = updater.replace('%orig;', f'[super {method}];', 1)
    updater = updater.replace('%end\n%end', '@end', 1)
assert '%' not in updater, 'Only Objective-C runtime hooks may drive message updates'
source = (ROOT / 'Sources/tgapi/UI/EditHistoryBadge.m').read_text()
bindings = source[source.index('static char kTGExtraEditMsgIdKey;'):source.index('@interface TGExtraEditHistoryButtonTarget')]
geometry = source[source.index('static void tgextraCollectEditBadgeObstacles('):source.index('void TGExtraUpdateEditBadge(')]

support = r'''
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#include <cmath>

// Gallery saving has its own tests; this harness exercises message badges.
void TGExtraUpdatePaidMediaSaveButton(id node) {}
void TGExtraUpdateFilteredMessage(id node) {}

// UIKit's CGRect conveniences on NSValue are absent from macOS Foundation.
@interface NSValue (CGRectSupport)
+ (instancetype)valueWithCGRect:(CGRect)rect;
- (CGRect)CGRectValue;
@end
@implementation NSValue (CGRectSupport)
+ (instancetype)valueWithCGRect:(CGRect)rect { return [self valueWithBytes:&rect objCType:@encode(CGRect)]; }
- (CGRect)CGRectValue { CGRect rect; [self getValue:&rect size:sizeof(rect)]; return rect; }
@end

@class ASDisplayNode;
@interface UIView : NSObject
@property NSInteger tag;
@property BOOL hidden;
@property NSArray *subviews;
@property (weak) UIView *superview;
@property CGRect frame;
@property CGRect bounds;
@property CGFloat alpha;
@property (weak) ASDisplayNode *node;
@property NSUInteger originalLayouts;
@property NSUInteger originalWindowMoves;
- (void)layoutSubviews;
- (void)didMoveToWindow;
- (void)addSubview:(UIView *)view;
- (CGRect)convertRect:(CGRect)rect fromView:(UIView *)view;
- (ASDisplayNode *)asyncdisplaykit_node;
@end
@implementation UIView
- (instancetype)init {
    if ((self = [super init])) { self.alpha = 1.0; self.subviews = @[]; }
    return self;
}
- (void)addSubview:(UIView *)view { view.superview = self; self.subviews = [self.subviews arrayByAddingObject:view]; }
- (CGRect)convertRect:(CGRect)rect fromView:(UIView *)view {
    while (view != self) {
        rect = CGRectOffset(rect, view.frame.origin.x - view.bounds.origin.x, view.frame.origin.y - view.bounds.origin.y);
        view = view.superview;
        NSCAssert(view, @"Only descendants are converted by this harness");
    }
    return rect;
}
- (void)layoutSubviews { self.originalLayouts++; }
- (void)didMoveToWindow { self.originalWindowMoves++; }
- (ASDisplayNode *)asyncdisplaykit_node { return self.node; }
@end
@interface UIControl : UIView
@end
@implementation UIControl
@end
@interface UIButton : UIControl
@end
@implementation UIButton
@end
@interface _ASDisplayView : UIView
@end
@implementation _ASDisplayView
@end
@interface ASDisplayNode : NSObject
@property _ASDisplayView *view;
@property NSNumber *messageID;
@property NSNumber *peer;
@property NSString *account;
@property NSNumber *messageNamespace;
@property NSUInteger refreshCount;
@property NSUInteger statusRefreshCount;
@property NSUInteger snapshotCount;
@property NSNumber *drawnID;
@end
@implementation ASDisplayNode
- (instancetype)init {
    if ((self = [super init])) {
        self.view = [_ASDisplayView new];
        self.view.node = self;
        self.messageID = @10;
        self.peer = @42;
        self.account = @"account-1";
        self.messageNamespace = @0;
    }
    return self;
}
// Deliberately has neither -layout nor -didEnterHierarchy.
@end
@interface ChatMessageBubbleItemNode : ASDisplayNode
@end
@implementation ChatMessageBubbleItemNode
@end
@interface ChatMessageShareButton : ASDisplayNode
@end
@implementation ChatMessageShareButton
@end
@interface TLParser : NSObject
+ (NSDictionary *)messageStateFromNode:(ASDisplayNode *)node observe:(BOOL)observe;
@end
@implementation TLParser
+ (NSDictionary *)messageStateFromNode:(ASDisplayNode *)node observe:(BOOL)observe {
    if (observe) node.snapshotCount++;
    if (!node.messageID || !node.peer || !node.account || !node.messageNamespace) return nil;
    return @{@"id": node.messageID, @"peer": node.peer, @"account": node.account, @"namespace": node.messageNamespace};
}
@end
static void TGExtraUpdateMessageStatusBadge(ASDisplayNode *node, NSNumber *msgId, NSNumber *peer, NSString *account, NSNumber *ns) {
    NSCAssert(NSThread.isMainThread, @"Status updates must run on main");
    node.statusRefreshCount++;
}
static void TGExtraUpdateEditBadge(ASDisplayNode *node, NSNumber *msgId, NSNumber *peer, NSString *account, NSNumber *ns) {
    NSCAssert(NSThread.isMainThread, @"Badge updates must run on main");
    NSCAssert(!msgId || ([peer isEqual:node.peer] && [account isEqual:node.account] && [ns isEqual:node.messageNamespace]), @"Use one current item's complete identity");
    node.refreshCount++;
    node.drawnID = msgId;
}
'''

tests = r'''
static void drainMainQueue(void) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
}
int main(void) {
    @autoreleasepool {
        [TGExtraAntiRevokeUpdater shared];
        ChatMessageBubbleItemNode *node = [ChatMessageBubbleItemNode new];
        node.messageID = nil;
        [node.view didMoveToWindow];
        [node.view layoutSubviews];
        [node.view layoutSubviews];
        node.messageID = @10;
        drainMainQueue();
        NSCAssert(node.refreshCount == 1 && node.snapshotCount == 1 && [node.drawnID isEqual:@10],
                  @"Coalesce backing-view events and observe the latest item without ASDisplayNode.layout");
        NSCAssert(node.view.originalLayouts == 2 && node.view.originalWindowMoves == 1, @"Original view methods must run");
        NSCAssert([activeMessageNodes containsObject:node], @"An attached view must register for later edits");
        ASDisplayNode *unrelated = [ASDisplayNode new];
        [unrelated.view layoutSubviews];
        [unrelated.view didMoveToWindow];
        drainMainQueue();
        NSCAssert(unrelated.snapshotCount == 0 && ![activeMessageNodes containsObject:unrelated], @"Ignore non-message nodes");

        ChatMessageBubbleItemNode *otherAccount = [ChatMessageBubbleItemNode new];
        otherAccount.account = @"account-2";
        [otherAccount.view didMoveToWindow];
        ChatMessageBubbleItemNode *otherChat = [ChatMessageBubbleItemNode new];
        otherChat.peer = @43;
        [otherChat.view didMoveToWindow];
        drainMainQueue();
        [[NSNotificationCenter defaultCenter] postNotificationName:@"TGExtraMessageEditedRealtime"
            object:nil userInfo:@{@"ids": @[@10], @"account": @"account-1", @"peer": @42}];
        drainMainQueue();
        NSCAssert(node.refreshCount == 2 && node.statusRefreshCount == 2, @"Notifications refresh directly without node layout");
        NSCAssert(otherAccount.refreshCount == 1 && otherChat.refreshCount == 1, @"Isolate accounts and chats");

        [[NSNotificationCenter defaultCenter] postNotificationName:@"TGExtraMessageDeletedRealtime"
            object:nil userInfo:@{@"ids": @[@10], @"account": @"account-1", @"peer": @42, @"namespace": @0}];
        drainMainQueue();
        NSCAssert(node.statusRefreshCount == 3 && otherAccount.statusRefreshCount == 1 && otherChat.statusRefreshCount == 1,
                  @"The durable native-capture ids contract refreshes an already visible badge only in its account/chat");
        node.refreshCount--; node.statusRefreshCount--; // Preserve the lifecycle assertions below.

        [node.view layoutSubviews];
        [node.view layoutSubviews];
        node.messageID = @11;
        node.peer = @44;
        drainMainQueue();
        NSCAssert(node.refreshCount == 3 && [node.drawnID isEqual:@11], @"Read identity after queued reuse");
        node.messageID = @12;
        [[NSNotificationCenter defaultCenter] postNotificationName:@"TGExtraMessageEditedRealtime"
            object:nil userInfo:@{@"ids": @[@12], @"account": @"account-1", @"peer": @44}];
        node.messageID = @13;
        drainMainQueue();
        NSCAssert([node.drawnID isEqual:@13], @"Notification refresh must not draw a previous item");
        node.messageID = nil;
        [node.view layoutSubviews];
        drainMainQueue();
        NSCAssert(node.drawnID == nil, @"An unbound reused node must clear its drawn identity");

        ChatMessageBubbleItemNode *scheduled = [ChatMessageBubbleItemNode new];
        scheduled.messageNamespace = @3;
        [scheduled.view didMoveToWindow];
        drainMainQueue();
        [[NSNotificationCenter defaultCenter] postNotificationName:@"TGExtraMessageEditedRealtime"
            object:nil userInfo:@{@"ids": @[@10], @"account": @"account-1", @"peer": @42, @"namespace": @0}];
        drainMainQueue();
        NSCAssert(scheduled.refreshCount == 1, @"Namespace isolation");
        ChatMessageBubbleItemNode *channel = [ChatMessageBubbleItemNode new];
        channel.peer = @(-1000000000077LL);
        [channel.view didMoveToWindow];
        drainMainQueue();
        [[NSNotificationCenter defaultCenter] postNotificationName:@"TGExtraMessageDeletedRealtime"
            object:nil userInfo:@{@"maxId": @10, @"account": @"account-1", @"peer": @(-1000000000077LL), @"namespace": @0}];
        drainMainQueue();
        NSCAssert(channel.statusRefreshCount == 2, @"Range deletion refreshes the visible status directly");

        UIButton *badge = [UIButton new];
        objc_setAssociatedObject(badge, &kTGExtraEditMsgIdKey, @10, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(badge, &kTGExtraEditPeerKey, @42, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(badge, &kTGExtraEditAccountKey, @"account-1", OBJC_ASSOCIATION_COPY_NONATOMIC);
        objc_setAssociatedObject(badge, &kTGExtraEditNamespaceKey, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        node.view.subviews = @[badge];
        badge.tag = 8899;
        [[NSNotificationCenter defaultCenter] postNotificationName:@"TGExtraMessageDataCleared" object:nil];
        NSCAssert(badge.hidden && !objc_getAssociatedObject(badge, &kTGExtraEditMsgIdKey) &&
                  !objc_getAssociatedObject(badge, &kTGExtraEditPeerKey) &&
                  !objc_getAssociatedObject(badge, &kTGExtraEditAccountKey) &&
                  !objc_getAssociatedObject(badge, &kTGExtraEditNamespaceKey), @"Clear every button binding");

        CGRect boundsCases[] = { CGRectMake(0, 0, 200, 60), CGRectMake(10, 20, 30, 24) };
        for (CGRect bounds : boundsCases) {
            for (int hasStatus = 0; hasStatus < 2; hasStatus++) {
                CGRect frame = tgextraEditBadgeFrame(bounds, CGRectMake(230, -50, 20, 10), hasStatus, @[]);
                NSCAssert(CGRectContainsRect(bounds, frame), @"Full touch target stays within both axes of the message view");
            }
        }

        // A plain ASDisplayKit view for sharing, a nested native translate
        // control, and inline buttons reproduce the screenshot's occupied gutter.
        UIView *root = [UIView new];
        root.bounds = CGRectMake(0, 0, 450, 420);
        ChatMessageShareButton *share = [ChatMessageShareButton new];
        share.view.frame = CGRectMake(374, 254, 38, 38);
        share.view.bounds = CGRectMake(0, 0, 38, 38);
        [root addSubview:share.view];
        UIView *container = [UIView new];
        container.frame = CGRectMake(370, 200, 50, 50);
        [root addSubview:container];
        UIButton *translate = [UIButton new];
        translate.frame = CGRectMake(4, 10, 38, 38);
        translate.bounds = CGRectMake(0, 0, 38, 38);
        [container addSubview:translate];
        UIButton *inlineButtons = [UIButton new];
        inlineButtons.frame = CGRectMake(0, 296, 365, 124);
        inlineButtons.bounds = CGRectMake(0, 0, 365, 124);
        [root addSubview:inlineButtons];
        [root addSubview:badge];
        badge.hidden = NO;
        badge.bounds = CGRectMake(0, 0, 44, 44);
        NSMutableArray<NSValue *> *obstacles = [NSMutableArray array];
        tgextraCollectEditBadgeObstacles(root, root, badge, obstacles);
        NSCAssert(obstacles.count == 3, @"Recognize ASDisplayKit and nested UIKit controls; exclude the pencil itself");
        CGRect status = CGRectMake(220, 275, 140, 12);
        [obstacles addObject:[NSValue valueWithCGRect:status]];
        CGRect placed = tgextraEditBadgeFrame(root.bounds, status, YES, obstacles);
        NSCAssert(CGRectContainsRect(root.bounds, placed) && placed.size.width == 44 && placed.size.height == 44,
                  @"Keep a full, reachable touch target");
        NSCAssert(placed.origin.x == 368 && CGRectGetMaxY(placed) <= 202,
                  @"Move above the occupied stack in the same gutter");
        for (NSValue *value in obstacles) {
            NSCAssert(!CGRectIntersectsRect(placed, CGRectInset(value.CGRectValue, -8, -8)),
                      @"The entire touch target clears native controls and timestamp by 8pt");
        }
        badge.frame = placed;
        NSMutableArray<NSValue *> *refreshed = [NSMutableArray array];
        tgextraCollectEditBadgeObstacles(root, root, badge, refreshed);
        [refreshed addObject:[NSValue valueWithCGRect:status]];
        NSCAssert(CGRectEqualToRect(placed, tgextraEditBadgeFrame(root.bounds, status, YES, refreshed)),
                  @"Repeated layouts must not move the badge away from itself");
        container.hidden = YES;
        share.view.alpha = 0;
        inlineButtons.hidden = YES;
        [refreshed removeAllObjects];
        tgextraCollectEditBadgeObstacles(root, root, badge, refreshed);
        NSCAssert(refreshed.count == 0, @"Hidden controls and their descendants do not occupy space");
        CGRect restored = tgextraEditBadgeFrame(root.bounds, status, YES, refreshed);
        NSCAssert(restored.origin.x == 368 && restored.origin.y == 259, @"Recompute placement when controls disappear");

        CGRect compact = CGRectMake(0, 0, 200, 60);
        NSArray *blocked = @[[NSValue valueWithCGRect:CGRectMake(156, 0, 44, 60)]];
        CGRect shifted = tgextraEditBadgeFrame(compact, CGRectZero, NO, blocked);
        NSCAssert(CGRectContainsRect(compact, shifted) && CGRectGetMaxX(shifted) <= 148,
                  @"Use horizontal space when no vertical gap fits a compact message");
        NSCAssert(CGRectIsNull(tgextraEditBadgeFrame(compact, CGRectZero, NO, @[[NSValue valueWithCGRect:compact]])),
                  @"Never return an overlapping target when the whole message is occupied");
        puts("PASS backing-view lifecycle, notifications, reuse, bindings, touch bounds and native-control collision avoidance");
    }
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix='tgextra-badge-') as tmp:
    path = Path(tmp)
    harness = path / 'badge.mm'
    harness.write_text(support + bindings + geometry + updater + tests)
    binary = path / 'badge-tests'
    subprocess.run(['clang++', '-std=c++11', '-fobjc-arc', '-Werror', '-framework', 'Foundation',
                    '-framework', 'CoreFoundation', '-framework', 'CoreGraphics', str(harness), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
