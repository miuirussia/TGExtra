#import "FilteredMessages.h"
#import "HostDisplayNode.h"
#import "TGExtraLocalization.h"
#import "../Constants.h"
#import <objc/runtime.h>

@interface TGExtraFilteredMessageControl : UIButton
@property(nonatomic, weak) ASDisplayNode *node;
@property(nonatomic, copy) NSString *messageKey;
@property(nonatomic) BOOL expanded;
@property(nonatomic) BOOL originalClips;
@property(nonatomic) CGFloat originalAlpha;
@property(nonatomic) BOOL originalAccessibility;
@property(nonatomic, strong) NSArray *originalAccessibilityElements;
@property(nonatomic, strong) NSMapTable *hiddenViews;
@property(nonatomic, strong) NSMapTable *hiddenLayers;
@end

@implementation TGExtraFilteredMessageControl
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        self.titleLabel.adjustsFontForContentSizeCategory = YES;
        self.titleLabel.numberOfLines = 2;
        self.backgroundColor = UIColor.secondarySystemBackgroundColor;
        self.layer.cornerRadius = 10;
        self.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 8);
        self.hiddenViews = [NSMapTable weakToStrongObjectsMapTable];
        self.hiddenLayers = [NSMapTable weakToStrongObjectsMapTable];
        [self addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}
- (void)toggle { [TGExtraFilteredMessages toggleNode:self.node]; }
@end

@interface ASDisplayNode (TGExtraFilteredAlpha)
- (void)setAlpha:(CGFloat)alpha;
@end

static char filteredControlKey;

UIView *TGExtraFilteredMessageHitTest(ASDisplayNode *node, CGPoint point, UIEvent *event) {
    TGExtraFilteredMessageControl *control = objc_getAssociatedObject(node, &filteredControlKey);
    if (!control || control.hidden || ![NSUserDefaults.standardUserDefaults boolForKey:kCollapseFilteredMessages]) return nil;
    UIView *view = node.view;
    if (!CGRectContainsPoint(view.bounds, point)) return nil;
    // Native bubble hit testing consults content nodes before ordinary subviews.
    // Prefer our UIButton so Telegram's message tap recognizer yields to it.
    if (!control.expanded && point.y >= 0 && point.y < 44) return control;
    return [control hitTest:[view convertPoint:point toView:control] withEvent:event];
}

static void restoreContent(TGExtraFilteredMessageControl *control, UIView *view) {
    for (UIView *child in control.hiddenViews) child.hidden = [[control.hiddenViews objectForKey:child] boolValue];
    for (CALayer *layer in control.hiddenLayers) layer.hidden = [[control.hiddenLayers objectForKey:layer] boolValue];
    [control.hiddenViews removeAllObjects];
    [control.hiddenLayers removeAllObjects];
    view.clipsToBounds = control.originalClips;
    view.isAccessibilityElement = control.originalAccessibility;
    view.accessibilityElements = control.originalAccessibilityElements;
}

void TGExtraUpdateFilteredMessage(ASDisplayNode *node) {
    if (!NSThread.isMainThread) return;
    UIView *view = node.view;
    TGExtraFilteredMessageControl *control = objc_getAssociatedObject(node, &filteredControlKey);
    NSDictionary *state = [TGExtraFilteredMessages stateFromNode:node];
    BOOL enabled = [NSUserDefaults.standardUserDefaults boolForKey:kCollapseFilteredMessages];
    if (!enabled || !state) {
        if (control) {
            restoreContent(control, view);
            if (node.alpha == 1.0 && [TGExtraFilteredMessages matchesNode:node messageKey:control.messageKey]) {
                [node setAlpha:control.originalAlpha];
            }
            [control removeFromSuperview];
            objc_setAssociatedObject(node, &filteredControlKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    BOOL expanded = [state[@"expanded"] boolValue];
    if (control && ![control.messageKey isEqual:state[@"key"]]) {
        restoreContent(control, view);
        [control removeFromSuperview];
        control = nil;
    }
    if (!control) {
        control = [[TGExtraFilteredMessageControl alloc] initWithFrame:CGRectZero];
        control.node = node;
        control.messageKey = state[@"key"];
        control.originalClips = view.clipsToBounds;
        control.originalAlpha = node.alpha;
        control.originalAccessibility = view.isAccessibilityElement;
        control.originalAccessibilityElements = view.accessibilityElements;
        objc_setAssociatedObject(node, &filteredControlKey, control, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [view addSubview:control];
    }
    if (expanded && !control.expanded) restoreContent(control, view);
    control.expanded = expanded;
    if (!expanded) {
        // Snapshot layers before hiding their owning views changes layer.hidden.
        for (CALayer *layer in view.layer.sublayers) {
            if (layer == control.layer) continue;
            if (![control.hiddenLayers objectForKey:layer]) [control.hiddenLayers setObject:@(layer.hidden) forKey:layer];
            layer.hidden = YES;
        }
        for (UIView *child in view.subviews) {
            if (child == control) continue;
            if (![control.hiddenViews objectForKey:child]) [control.hiddenViews setObject:@(child.hidden) forKey:child];
            child.hidden = YES;
        }
        view.clipsToBounds = YES;
        view.isAccessibilityElement = NO;
        view.accessibilityElements = @[control];
    }
    [node setAlpha:1.0];
    NSString *title = [TGExtraLocalization localizedStringForKey:expanded ? @"FILTERED_POST_COLLAPSE" : @"FILTERED_POST_SHOW"];
    [control setTitle:title forState:UIControlStateNormal];
    [control setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    control.accessibilityLabel = title;
    CGFloat y = expanded ? [state[@"height"] doubleValue] : 0;
    control.frame = CGRectMake(12, y, MAX(0, view.bounds.size.width - 24), 44);
    [view bringSubviewToFront:control];
}
