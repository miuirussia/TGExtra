#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@class MTRequestMessageService;

// A successful result always comes from account.getContentSettings.
// Keys: account (NSString), enabled (NSNumber/BOOL), canChange (NSNumber/BOOL).
// Completions run on the main queue. A failed operation may include the last server state.
typedef void (^TGExtraContentSettingsCompletion)(NSDictionary<NSString *, id> *_Nullable settings,
                                                NSError *_Nullable error);
@interface TGExtraContentSettings : NSObject
+ (NSArray<NSString *> *)availableAccounts;
+ (void)refreshForAccount:(NSString *)account completion:(TGExtraContentSettingsCompletion)completion;
+ (void)setEnabled:(BOOL)enabled account:(NSString *)account completion:(TGExtraContentSettingsCompletion)completion;
@end

#ifdef __cplusplus
extern "C" {
#endif
// Call in MTRequestMessageService.addRequest:, after history service/account association.
// Only a service with a resolvable account path is registered. References are weak.
void TGExtraRegisterContentSettingsService(MTRequestMessageService *service);
#ifdef __cplusplus
}
#endif
NS_ASSUME_NONNULL_END
