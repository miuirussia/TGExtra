#import <UIKit/UIKit.h>

@class ASDisplayNode;

@interface TGExtraSettingsButton : UIButton
@property(nonatomic, weak) id profileSourceNode;
- (void)matchRow:(ASDisplayNode *)row joined:(BOOL)joined;
- (void)matchSettingsV2Row:(UIView *)row;
- (void)joinSettingsV2Card:(UIView *)card;
- (void)restoreJoinedRow;
@end
