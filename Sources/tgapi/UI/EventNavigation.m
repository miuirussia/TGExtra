#import "EventNavigation.h"
#import <UserNotifications/UserNotifications.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// AppDelegate.swift routes notification responses using accountId and the cloud
// peer fields. Using that route keeps navigation in this client and account.
@interface TGExtraEventNotification : UNNotification
@property(nonatomic, strong) UNNotificationRequest *eventRequest;
@end
@implementation TGExtraEventNotification
- (UNNotificationRequest *)request { return self.eventRequest; }
- (NSDate *)date { return NSDate.date; }
@end

@interface TGExtraEventResponse : UNNotificationResponse
@property(nonatomic, strong) UNNotification *eventNotification;
@end
@implementation TGExtraEventResponse
- (UNNotification *)notification { return self.eventNotification; }
- (NSString *)actionIdentifier { return UNNotificationDefaultActionIdentifier; }
@end

BOOL TGExtraOpenEventChat(NSDictionary *event) {
    NSCAssert(NSThread.isMainThread, @"Chat navigation belongs to the main thread");
    NSString *account = event[@"account"];
    if (![account isKindOfClass:NSString.class] || ![account hasPrefix:@"account-"]) return NO;
    NSString *raw = [account substringFromIndex:8];
    if (!raw.length || [raw rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) return NO;
    unsigned long long accountId;
    NSScanner *scanner = [NSScanner scannerWithString:raw];
    if (![scanner scanUnsignedLongLong:&accountId] || !scanner.isAtEnd) return NO;
    long long peer = [event[@"peer"] longLongValue];
    if (!peer || peer == LLONG_MIN) return NO;
    NSString *field = peer > 0 ? @"from_id" : peer <= -2000000000000LL ? @"encryption_id" :
        peer <= -1000000000000LL ? @"channel_id" : @"chat_id";
    long long idValue = peer > 0 ? peer : peer <= -2000000000000LL ? -peer - 2000000000000LL :
        peer <= -1000000000000LL ? -peer - 1000000000000LL : -peer;
    id<UNUserNotificationCenterDelegate> delegate = UNUserNotificationCenter.currentNotificationCenter.delegate;
    if (![delegate respondsToSelector:@selector(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:)]) return NO;
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.categoryIdentifier = @"c";
    NSMutableDictionary *payload = [@{@"accountId": [NSString stringWithFormat:@"%lld", (long long)accountId],
        field: [NSString stringWithFormat:@"%lld", idValue]} mutableCopy];
    BOOL retained = ![event[@"retained"] isKindOfClass:NSNumber.class] || [event[@"retained"] boolValue];
    if (retained && [event[@"id"] longLongValue] > 0) {
        payload[@"messageId.namespace"] = event[@"namespace"] ?: @0;
        payload[@"messageId.id"] = event[@"id"];
    }
    content.userInfo = payload;
    // UserNotifications exposes no public initializer for delivered responses.
    // These local carriers override every property read by Telegram's handler.
    TGExtraEventNotification *notification = class_createInstance(TGExtraEventNotification.class, 0);
    notification.eventRequest = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:content trigger:nil];
    TGExtraEventResponse *response = class_createInstance(TGExtraEventResponse.class, 0);
    response.eventNotification = notification;
    [delegate userNotificationCenter:UNUserNotificationCenter.currentNotificationCenter didReceiveNotificationResponse:response withCompletionHandler:^{}];
    return YES;
}
