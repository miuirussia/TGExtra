#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
@class ASDisplayNode, UIView, UIEvent;

@interface TGExtraFilteredMessages : NSObject
+ (BOOL)isSupported;
+ (BOOL)matchesNode:(id)node messageKey:(NSString *)messageKey;
+ (NSDictionary *)stateFromNode:(id)node;
+ (BOOL)toggleNode:(id)node;
@end

BOOL TGExtraFilteredMessageLayoutSupported(void);
void TGExtraUpdateFilteredMessage(ASDisplayNode *node);
UIView *TGExtraFilteredMessageHitTest(ASDisplayNode *node, CGPoint point, UIEvent *event);
