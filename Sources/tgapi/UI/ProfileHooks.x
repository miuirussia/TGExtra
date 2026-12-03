#import "HostDisplayNode.h"
#import "ProfileBridge.h"
#import "TGExtraLocalization.h"
#import "../Logger/Logger.h"
#import <objc/runtime.h>
#include <math.h>

@interface NSObject (TGExtraProfilePeer)
- (id)peer;
@end

static char profileTitleTransformKey;

static void restoreProfileTitleAlignment(ASDisplayNode *title) {
    NSValue *original = objc_getAssociatedObject(title.view, &profileTitleTransformKey);
    if (!original) return;
    [UIView performWithoutAnimation:^{
        title.view.layer.sublayerTransform = original.CATransform3DValue;
    }];
    objc_setAssociatedObject(title.view, &profileTitleTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGFloat visibleProfileViewAlpha(UIView *view, UIView *headerView) {
    CGFloat alpha = 1.0;
    for (UIView *current = view; current; current = current.superview) {
        if (current.hidden) return 0.0;
        if (current == headerView) return alpha;
        alpha *= current.alpha;
    }
    return 0.0;
}

static ASDisplayNode *visibleProfileTitleNode(ASDisplayNode *node, UIView *headerView) {
    if (!node || visibleProfileViewAlpha(node.view, headerView) < 0.01) return nil;
    ASDisplayNode *result = nil;
    NSString *name = NSStringFromClass([node class]);
    if ([name containsString:@"TextNode"] && ![name containsString:@"MultiScale"] &&
        !CGRectIsEmpty(node.view.bounds)) {
        result = node;
    }
    for (ASDisplayNode *child in node.subnodes) {
        ASDisplayNode *candidate = visibleProfileTitleNode(child, headerView);
        if (candidate && (!result || visibleProfileViewAlpha(candidate.view, headerView) >
                                    visibleProfileViewAlpha(result.view, headerView))) {
            result = candidate;
        }
    }
    return result;
}

static BOOL profileBadgeIntersectsControl(UIView *view, UIView *headerView, CGRect frame) {
    if (view.hidden || view.alpha < 0.01) return NO;
    ASDisplayNode *node = [view respondsToSelector:@selector(asyncdisplaykit_node)] ? [view asyncdisplaykit_node] : nil;
    if ([view isKindOfClass:[UIControl class]] || [NSStringFromClass([node class]) containsString:@"Button"]) {
        CGRect controlFrame = [view convertRect:view.bounds toView:headerView];
        if (CGRectIntersectsRect(frame, CGRectInset(controlFrame, -6, -6))) return YES;
    }
    for (UIView *child in view.subviews) {
        if (profileBadgeIntersectsControl(child, headerView, frame)) return YES;
    }
    return NO;
}

static void placeProfileBadge(UIView *badge, UIView *titleView, UIView *headerView, CGRect textFrame) {
    CGRect availableBounds = UIEdgeInsetsInsetRect(headerView.bounds, headerView.safeAreaInsets);
    availableBounds = CGRectInset(availableBounds, 8, 1);
    CGSize size = [titleView convertRect:badge.bounds toView:headerView].size;
    CGFloat y = CGRectGetMidY(textFrame) - size.height / 2.0;
    CGRect candidates[] = {
        CGRectMake(CGRectGetMaxX(textFrame) + 6, y, size.width, size.height),
        CGRectMake(CGRectGetMinX(textFrame) - 6 - size.width, y, size.width, size.height)
    };
    badge.hidden = YES;
    for (NSUInteger i = 0; i < 2; i++) {
        CGRect frame = candidates[i];
        if (!CGRectContainsRect(availableBounds, frame) || profileBadgeIntersectsControl(headerView, headerView, frame)) continue;
        CGRect localFrame = [headerView convertRect:frame toView:titleView];
        if ((titleView.clipsToBounds || titleView.layer.mask) && !CGRectContainsRect(titleView.bounds, localFrame)) continue;
        badge.frame = localFrame;
        badge.hidden = NO;
        [titleView bringSubviewToFront:badge];
        return;
    }
}

static UIImageView *newMutualContactIcon(void) {
    UIImageView *icon = [UIImageView new];
    icon.hidden = YES;
    icon.tag = 9989;
    icon.tintColor = UIColor.systemBlueColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.isAccessibilityElement = YES;
    icon.accessibilityLabel = [TGExtraLocalization localizedStringForKey:@"PROFILE_MUTUAL_CONTACT"];
    return icon;
}

static void updateProfileBadge(ASDisplayNode *headerNode, long long peerId) {
    @try {
        UIView *headerView = headerNode.view;
        if (!headerView) return;

        NSString *prefix = nil;
        UIColor *badgeColor = [UIColor colorWithRed:0.0 green:0.5 blue:1.0 alpha:1.0]; // TGExtra Blue

        if (peerId == 5576711589 || peerId == 7846965839) {
            prefix = @"👑 TGExtra Owner";
            badgeColor = [UIColor colorWithRed:1.0 green:0.75 blue:0.0 alpha:1.0]; // Gold
        } else {
            NSNumber *currId = [TGExtraProfileBridge getOwnUserIdFromNode:headerNode];
            if (currId && [currId longLongValue] == peerId) {
                prefix = @"✨ TGExtra User";
            }
        }

        if (!prefix) {
            UIView *oldBadge = [headerView viewWithTag:9988];
            if (oldBadge) [oldBadge removeFromSuperview];
            return;
        }

        UILabel *badge = (UILabel *)[headerView viewWithTag:9988];
        badge.hidden = YES;
        ASDisplayNode *title = [TGExtraProfileBridge getTitleNodeFromNode:headerNode];
        ASDisplayNode *textNode = visibleProfileTitleNode(title, headerView);
        if (!textNode) return;

        if (!badge) {
            badge = [[UILabel alloc] init];
            badge.tag = 9988;
            badge.font = [UIFont boldSystemFontOfSize:10];
            badge.textColor = [UIColor whiteColor];
            badge.layer.cornerRadius = 4;
            badge.layer.masksToBounds = YES;
        }
        // Inherit the title's movement, scale and fades during native header animations.
        if (badge.superview != textNode.view) [textNode.view addSubview:badge];

        badge.backgroundColor = badgeColor;
        badge.text = [NSString stringWithFormat:@" %@ ", prefix];
        [badge sizeToFit];

        CGRect textFrame = [textNode.view convertRect:textNode.view.bounds toView:headerView];
        // Telegram puts premium, verification and emoji status views outside the text bounds.
        for (UIView *icon in textNode.view.subviews) {
            if (icon != badge && icon.tag != 9989 && !icon.hidden && icon.alpha >= 0.01 && !CGRectIsEmpty(icon.bounds)) {
                textFrame = CGRectUnion(textFrame, [icon convertRect:icon.bounds toView:headerView]);
            }
        }
        placeProfileBadge(badge, textNode.view, headerView, textFrame);
    } @catch (NSException *e) {}
}

static BOOL profileV2GeometryAnimation(CAAnimation *animation) {
    if ([animation isKindOfClass:CAAnimationGroup.class]) {
        for (CAAnimation *child in ((CAAnimationGroup *)animation).animations) {
            if (profileV2GeometryAnimation(child)) return YES;
        }
    } else if ([animation isKindOfClass:CAPropertyAnimation.class]) {
        NSString *property = [((CAPropertyAnimation *)animation).keyPath componentsSeparatedByString:@"."].firstObject;
        return [@[@"position", @"bounds", @"transform", @"sublayerTransform", @"anchorPoint"] containsObject:property];
    }
    return NO;
}

static BOOL profileV2GeometryIsMoving(UIView *view, UIView *screen) {
    for (UIView *current = view; current; current = current.superview) {
        for (NSString *key in current.layer.animationKeys) {
            if (profileV2GeometryAnimation([current.layer animationForKey:key])) return YES;
        }
        if (current == screen) break;
    }
    return NO;
}

static char profileV2BadgeRefreshKey;

static void updateProfileV2Badge(UIView *headerView, NSUInteger refreshesRemaining) {
    id core = nil;
    UIView *screen = nil;
    for (UIView *parent = headerView.superview; parent; parent = parent.superview) {
        id candidate = [TGExtraProfileBridge getStoredField:@"core" fromNode:parent];
        if (candidate && [TGExtraProfileBridge getStoredField:@"headerView" fromNode:candidate] == headerView) {
            core = candidate;
            screen = parent;
            break;
        }
    }
    // The native navigation bar is a sibling of the profile component in its controller's view.
    for (UIResponder *responder = screen; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) {
            UIView *controllerView = ((UIViewController *)responder).view;
            if ([screen isDescendantOfView:controllerView]) screen = controllerView;
            break;
        }
    }
    // Saved Messages may display a correspondent instead of the core's account peer.
    long long peerId = core ? [[TGExtraProfileBridge getDisplayedPeerIdFromNode:headerView] longLongValue] : 0;
    BOOL owner = peerId == 5576711589 || peerId == 7846965839;
    NSNumber *ownId = core ? [TGExtraProfileBridge getOwnUserIdFromNode:core] : nil;
    NSString *prefix = owner ? @"👑 TGExtra Owner" : (ownId && peerId == ownId.longLongValue ? @"✨ TGExtra User" : nil);
    BOOL mutual = core && [TGExtraProfileBridge isMutualContactFromNode:headerView];
    BOOL needsRefresh = NO;
    for (NSString *field in @[@"nameContent", @"titleLineLabel"]) {
        UIView *title = [TGExtraProfileBridge getStoredField:field fromNode:headerView];
        if (![title isKindOfClass:UIView.class]) continue;
        UILabel *badge = (UILabel *)[title viewWithTag:9988];
        UIImageView *icon = (UIImageView *)[title viewWithTag:9989];
        badge.hidden = YES;
        icon.hidden = YES;
        if (!prefix) {
            [badge removeFromSuperview];
            badge = nil;
        }
        if (!mutual) {
            [icon removeFromSuperview];
            icon = nil;
        }
        if (!prefix && !mutual) continue;
        if (prefix && !badge) {
            badge = [UILabel new];
            badge.hidden = YES;
            badge.tag = 9988;
            badge.font = [UIFont boldSystemFontOfSize:10];
            badge.textColor = UIColor.whiteColor;
            badge.layer.cornerRadius = 4;
            badge.layer.masksToBounds = YES;
            [title addSubview:badge];
        }
        badge.backgroundColor = owner ? [UIColor colorWithRed:1.0 green:0.75 blue:0.0 alpha:1.0] :
            [UIColor colorWithRed:0.0 green:0.5 blue:1.0 alpha:1.0];
        badge.text = [NSString stringWithFormat:@" %@ ", prefix];
        [badge sizeToFit];
        if (mutual) {
            if (!icon) {
                icon = newMutualContactIcon();
                [title addSubview:icon];
            }
            BOOL expanded = [field isEqualToString:@"nameContent"];
            NSArray *labels = expanded ? [TGExtraProfileBridge getStoredField:@"nameLabels" fromNode:headerView] : nil;
            UIView *label = expanded ? labels.lastObject : title;
            UIFont *font = label ? [TGExtraProfileBridge getStoredField:@"font" fromNode:label] : nil;
            if (![font isKindOfClass:UIFont.class]) font = [UIFont systemFontOfSize:expanded ? 28 : 17 weight:UIFontWeightSemibold];
            icon.image = [UIImage systemImageNamed:@"person.2.fill" withConfiguration:
                [UIImageSymbolConfiguration configurationWithFont:font scale:UIImageSymbolScaleSmall]];
            [icon sizeToFit];
        }
        if (CGRectIsEmpty(title.bounds)) continue;
        BOOL geometryIsMoving = profileV2GeometryIsMoving(title, screen);
        CGRect occupied = [title convertRect:title.bounds toView:screen];
        if ([field isEqualToString:@"nameContent"]) {
            // V2 keeps Premium, verification and emoji status beside the name container.
            for (NSString *mark in @[@"badge", @"statusMark", @"verificationMark"]) {
                id component = [TGExtraProfileBridge getStoredField:mark fromNode:headerView];
                UIView *view = component ? [TGExtraProfileBridge getStoredField:@"view" fromNode:component] : nil;
                // Baked transitions park model alpha at zero before the visible mark finishes fading.
                if ([view isKindOfClass:UIView.class] && !view.hidden && [view isDescendantOfView:headerView] && !CGRectIsEmpty(view.bounds)) {
                    geometryIsMoving |= profileV2GeometryIsMoving(view, screen);
                    occupied = CGRectUnion(occupied, [view convertRect:view.bounds toView:screen]);
                }
            }
        }
        // A bake parks model geometry at its destination. It cannot certify a safe slot along the visible path.
        if (geometryIsMoving) {
            needsRefresh = YES;
            continue;
        }
        // Each title carries its badge through V2's native scroll, photo and crossfade animations.
        if (icon) {
            placeProfileBadge(icon, title, screen, occupied);
            if (!icon.hidden) occupied = CGRectUnion(occupied, [icon convertRect:icon.bounds toView:screen]);
        }
        if (badge) placeProfileBadge(badge, title, screen, occupied);
    }
    // At most one weak retry at a time, for up to three seconds after a layout. No permanent animation observer.
    if (needsRefresh && refreshesRemaining && !objc_getAssociatedObject(headerView, &profileV2BadgeRefreshKey)) {
        objc_setAssociatedObject(headerView, &profileV2BadgeRefreshKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakHeader = headerView;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *header = weakHeader;
            if (!header) return;
            objc_setAssociatedObject(header, &profileV2BadgeRefreshKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            updateProfileV2Badge(header, refreshesRemaining - 1);
        });
    }
}

static void updateMutualContactIcon(ASDisplayNode *headerNode) {
    UIView *headerView = headerNode.view;
    UIImageView *icon = (UIImageView *)[headerView viewWithTag:9989];
    icon.hidden = YES;
    if (![TGExtraProfileBridge isMutualContactFromNode:headerNode]) {
        [icon removeFromSuperview];
        return;
    }
    ASDisplayNode *titleRoot = [TGExtraProfileBridge getTitleNodeFromNode:headerNode];
    ASDisplayNode *title = visibleProfileTitleNode(titleRoot, headerView);
    if (!title) return;
    if (!icon) {
        icon = newMutualContactIcon();
    }
    NSAttributedString *text = [TGExtraProfileBridge getStoredField:@"attributedText" fromNode:title];
    UIFont *font = text.length ? [text attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : nil;
    if (!font) font = [UIFont systemFontOfSize:title.view.bounds.size.height * 0.85 weight:UIFontWeightMedium];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithFont:font scale:UIImageSymbolScaleSmall];
    icon.image = [UIImage systemImageNamed:@"person.2.fill" withConfiguration:configuration];
    CGRect occupied = [title.view convertRect:title.view.bounds toView:headerView];
    for (UIView *child in title.view.subviews) {
        if (child != icon && !child.hidden && child.alpha >= 0.01 && !CGRectIsEmpty(child.bounds)) {
            occupied = CGRectUnion(occupied, [child convertRect:child.bounds toView:headerView]);
        }
    }
    CGRect available = CGRectInset(UIEdgeInsetsInsetRect(headerView.bounds, headerView.safeAreaInsets), 8, 1);
    CGFloat scale = UIScreen.mainScreen.scale;
    CGFloat baseline = CGRectGetMinY(title.view.bounds) + floor(font.ascender * scale) / scale;
    CGFloat localY = baseline - (icon.image.size.height - icon.image.baselineOffsetFromBottom);
    CGRect imageFrame = [title.view convertRect:(CGRect){CGPointMake(0, localY), icon.image.size} toView:headerView];
    CGSize size = imageFrame.size;
    CGFloat y = imageFrame.origin.y;
    CGRect candidates[] = {
        CGRectMake(CGRectGetMaxX(occupied) + 6, y, size.width, size.height),
        CGRectMake(CGRectGetMinX(occupied) - 6 - size.width, y, size.width, size.height)
    };
    for (NSUInteger i = 0; i < 2; i++) {
        // Match Telegram's centering of a name together with its native status icons.
        CGFloat offset = fabs(CGRectGetMidX(occupied) - CGRectGetMidX(available)) <= 1.0
            ? (i == 0 ? -(size.width + 6) / 2 : (size.width + 6) / 2) : 0;
        CGRect group = CGRectOffset(CGRectUnion(occupied, candidates[i]), offset, 0);
        CGRect displayedIcon = CGRectOffset(candidates[i], offset, 0);
        if (!CGRectContainsRect(available, group) || profileBadgeIntersectsControl(headerView, headerView, displayedIcon)) continue;
        CGRect frame = [headerView convertRect:candidates[i] toView:title.view];
        [UIView performWithoutAnimation:^{
            icon.frame = frame;
            if (icon.superview != title.view) [title.view addSubview:icon];
            if (offset != 0) {
                CALayer *layer = titleRoot.view.layer;
                CATransform3D original = layer.sublayerTransform;
                objc_setAssociatedObject(titleRoot.view, &profileTitleTransformKey,
                    [NSValue valueWithCATransform3D:original], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                CGFloat localOffset = [titleRoot.view convertPoint:CGPointMake(offset, 0) fromView:headerView].x -
                    [titleRoot.view convertPoint:CGPointZero fromView:headerView].x;
                layer.sublayerTransform = CATransform3DTranslate(original, localOffset, 0, 0);
            }
            icon.hidden = NO;
        }];
        break;
    }
}

static void tgextraDiagProfileNode(NSString *cls, long long peerId, ASDisplayNode *node) {
#if TGEXTRA_DIAG
    static NSMutableSet *seen = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ seen = [NSMutableSet new]; });

    NSString *key = [NSString stringWithFormat:@"%@|%lld", cls, peerId];
    BOOL isNew = NO;
    @synchronized(seen) {
        if (![seen containsObject:key]) {
            [seen addObject:key];
            isNew = YES;
        }
    }
    if (!isNew) return;

    tgextraDiag("profile-node cls=%{public}@ peerId=%lld", cls, peerId);

    static BOOL dumped = NO;
    if (!dumped && peerId == 0 && [cls containsString:@"Header"]) {
        dumped = YES;
        @try {
            tgextraDiag("header-dump %{public}@", [TGExtraProfileBridge debugPeerCandidates:node]);
        } @catch (NSException *e) {
            tgextraDiag("header-dump failed: %{public}@", e);
        }
    }
#endif
}

%group TGExtraProfileViewLayout
%hook _ASDisplayView
- (void)layoutSubviews {
    %orig;

    ASDisplayNode *node = [(UIView *)self asyncdisplaykit_node];
    NSString *cls = NSStringFromClass([node class]);

    BOOL isProfileHeader = [cls containsString:@"PeerInfoHeaderNode"];

    if (isProfileHeader) {
        restoreProfileTitleAlignment([TGExtraProfileBridge getTitleNodeFromNode:node]);
        long long peerId = 0;
        peerId = [[TGExtraProfileBridge getPeerIdFromNode:node] longLongValue];

        BOOL headerHasNoPeer = NO;
        if ([node respondsToSelector:@selector(peer)]) {
            headerHasNoPeer = ([node peer] == nil);
        }
        if (peerId == 0 && headerHasNoPeer) {
            peerId = [[TGExtraProfileBridge getOwnUserIdFromNode:node] longLongValue];
        }
        updateProfileBadge(node, peerId);
        updateMutualContactIcon(node);

        tgextraDiagProfileNode(cls, peerId, node);

        TGExtraUpdateGhostExceptionButton(node, peerId);
    }

}
%end
%end

%group TGExtraProfileV2ViewLayout
%hook TGExtraProfileV2HeaderView
- (void)layoutSubviews {
    %orig;
    updateProfileV2Badge(self, 30);
}
%end
%end

%ctor {
    dispatch_async(dispatch_get_main_queue(), ^{
        Class view = NSClassFromString(@"_ASDisplayView");
        if ([view instancesRespondToSelector:@selector(asyncdisplaykit_node)] &&
            [view instancesRespondToSelector:@selector(layoutSubviews)]) {
            %init(TGExtraProfileViewLayout, _ASDisplayView = view);
        }
    });
    Class header = NSClassFromString(@"ProfileScreen.ProfileHeaderView") ?: NSClassFromString(@"TelegramUI.ProfileHeaderView");
    if (header) {
        %init(TGExtraProfileV2ViewLayout, TGExtraProfileV2HeaderView = header);
    }
}
