#import <UIKit/UIKit.h>

// YES consumes the action, including cancellation or an unavailable presenter.
BOOL TGExtraPresentCallConfirmation(UIView *source, BOOL video, dispatch_block_t start);

@interface TGExtraCallTargets : NSObject
+ (BOOL)hasCurrentCall:(id)manager;
@end
