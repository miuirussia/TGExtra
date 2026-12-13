#import "FilteredMessages.h"
#import "HostDisplayNode.h"
#import "../Compatibility.h"

%group TGExtraFilteredMessageTouches
%hook _ASDisplayView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    ASDisplayNode *node = [(UIView *)self asyncdisplaykit_node];
    UIView *control = TGExtraFilteredMessageHitTest(node, point, event);
    if (control) return control;
    return %orig;
}
%end
%end

%ctor {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        Class view = objc_getClass("_ASDisplayView");
        if (class_getInstanceMethod(view, @selector(asyncdisplaykit_node)) &&
            TGExtraMethodMatches(class_getInstanceMethod(view, @selector(hitTest:withEvent:)), @encode(id),
                @[[NSString stringWithUTF8String:@encode(CGPoint)], @"@"])) {
            %init(TGExtraFilteredMessageTouches, _ASDisplayView = view);
        }
    });
}
