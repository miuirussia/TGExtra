#import "Compatibility.h"
#import "NewsFeedDefaults.h"

@interface TGExtraNewsDisplayNode : NSObject
@end

static Class TGExtraNewsScreenNodeClass;

%group TGExtraNewsFeedDefaultsHook
%hook TGExtraNewsDisplayNode
- (instancetype)init {
    id node = %orig;
    if (object_getClass(node) == TGExtraNewsScreenNodeClass) {
        [TGExtraNewsFeedDefaults applyToNode:node];
    }
    return node;
}
%end
%end

%ctor {
    TGExtraNewsScreenNodeClass = NSClassFromString(@"NewsScreen.NewsScreenNode");
    Class displayNode = NSClassFromString(@"ASDisplayNode");
    if (TGExtraNewsScreenNodeClass &&
        TGExtraMethodMatches(class_getInstanceMethod(displayNode, @selector(init)), @encode(id), @[])) {
        %init(TGExtraNewsFeedDefaultsHook, TGExtraNewsDisplayNode = displayNode);
    }
}
