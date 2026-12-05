#!/usr/bin/env python3
"""Exercise the actual chat-rule controls, server-setting UI and account navigation."""
from pathlib import Path
import platform
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
sdk = Path(subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip())
frameworks = sdk / 'System/iOSSupport/System/Library/Frameworks'
if not (frameworks / 'UIKit.framework/Headers/UIKit.h').exists():
    raise SystemExit('SKIP native chat features: Mac Catalyst unavailable')
harness = r'''
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import "UI/ChatRulesViewController.h"
#import "UI/ContentSettingsViewController.h"
#import "UI/EventNavigation.h"
#import "UI/TGExtraLocalization.h"
#import "ContentSettings.h"
#import "PeerInfoStore.h"
#import "Constants.h"

static BOOL saveSucceeds = YES;
BOOL TGExtraSavePreferences(void) { return saveSucceeds; }
@implementation TGExtraLocalization
+ (NSString *)localizedStringForKey:(NSString *)key { return key; }
@end
@implementation TGExtraPeerInfoStore
+ (NSDictionary *)cachedPeerInfoForId:(NSNumber *)peer { return nil; }
@end
static NSArray *accounts;
static NSDictionary *server;
static NSString *writtenAccount;
@implementation TGExtraContentSettings
+ (NSArray *)availableAccounts { return accounts; }
+ (void)refreshForAccount:(NSString *)account completion:(TGExtraContentSettingsCompletion)completion {
    completion(server, nil);
}
+ (void)setEnabled:(BOOL)enabled account:(NSString *)account completion:(TGExtraContentSettingsCompletion)completion {
    writtenAccount = account;
    server = @{@"enabled": @(enabled), @"canChange": @YES};
    completion(server, nil);
}
@end
@interface TGExtraChatRulesViewController (Testing)
- (void)scopeChanged:(UISwitch *)sender;
- (void)saveExclusions:(NSArray *)values;
@end
@interface TGExtraContentSettingsViewController (Testing)
- (void)refresh;
- (void)changed:(UISwitch *)sender;
@end
@interface EventDelegate : NSObject <UNUserNotificationCenterDelegate>
@property NSDictionary *payload;
@end
@implementation EventDelegate
- (void)userNotificationCenter:(UNUserNotificationCenter *)center didReceiveNotificationResponse:(UNNotificationResponse *)response withCompletionHandler:(void (^)(void))completion {
    NSCAssert([response.actionIdentifier isEqual:UNNotificationDefaultActionIdentifier], @"Use Telegram's normal open action");
    self.payload = response.notification.request.content.userInfo;
    completion();
}
@end
@interface EventCenter : NSObject
@property id delegate;
@end
@implementation EventCenter @end
int main(void) { @autoreleasepool {
    NSString *suite = [@"TGExtraChatFeatures." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    method_setImplementation(class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults)),
        imp_implementationWithBlock(^id(id cls) { return defaults; }));
    TGExtraChatRulesViewController *rules = [TGExtraChatRulesViewController new];
    [rules loadViewIfNeeded];
    NSIndexPath *group = [NSIndexPath indexPathForRow:1 inSection:0];
    UITableViewCell *cell = [rules tableView:rules.tableView cellForRowAtIndexPath:group];
    UISwitch *toggle = (id)cell.accessoryView;
    NSCAssert(toggle.on, @"Scope defaults preserve the existing all-chat protection");
    toggle.on = NO; [rules scopeChanged:toggle];
    NSCAssert(![defaults boolForKey:kAntiRevokeGroups] && ![defaults objectForKey:kAntiRevokePrivate], @"Change only the selected chat kind");
    saveSucceeds = NO;
    toggle.on = YES; [rules scopeChanged:toggle];
    NSCAssert(!toggle.on && ![defaults boolForKey:kAntiRevokeGroups], @"Failed scope save rolls back both UI and defaults");
    saveSucceeds = YES;
    [rules saveExclusions:@[@42, @(-83), @(-1000000000077LL)]];
    NSCAssert([rules tableView:rules.tableView numberOfRowsInSection:2] == 3, @"Keep users/groups/channels independently");
    [rules tableView:rules.tableView commitEditingStyle:UITableViewCellEditingStyleDelete forRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:2]];
    NSCAssert(([[defaults arrayForKey:kAntiRevokeExcludedPeers] isEqual:@[@42, @(-1000000000077LL)]]), @"Swipe removes only the chosen exception");

    TGExtraContentSettingsViewController *content = [TGExtraContentSettingsViewController new];
    [content loadViewIfNeeded]; accounts = @[]; [content refresh];
    cell = [content tableView:content.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
    NSCAssert(!((UISwitch *)cell.accessoryView).enabled, @"No live account cannot change a server setting");
    accounts = @[@"account-1", @"account-2"]; server = @{@"enabled": @NO, @"canChange": @YES}; [content refresh];
    [content setValue:@"account-2" forKey:@"account"]; [content refresh];
    cell = [content tableView:content.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
    toggle = (id)cell.accessoryView; toggle.on = YES; [content changed:toggle];
    NSCAssert([writtenAccount isEqual:@"account-2"], @"Send only to the explicitly selected account");
    server = @{@"enabled": @YES, @"canChange": @NO}; [content refresh];
    cell = [content tableView:content.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
    NSCAssert(!((UISwitch *)cell.accessoryView).enabled && ((UISwitch *)cell.accessoryView).on, @"Display locked server state without allowing edits");

    EventDelegate *delegate = [EventDelegate new]; EventCenter *center = [EventCenter new]; center.delegate = delegate;
    method_setImplementation(class_getClassMethod(UNUserNotificationCenter.class, @selector(currentNotificationCenter)),
        imp_implementationWithBlock(^id(id cls) { return center; }));
    for (NSNumber *peer in @[@42, @(-83), @(-1000000000077LL)]) {
        NSCAssert(TGExtraOpenEventChat(@{@"account": @"account-18446744073709551615", @"peer": peer, @"id": @99, @"namespace": @0}), @"Route canonical peers through this client's notification delegate");
        NSString *field = peer.longLongValue > 0 ? @"from_id" : peer.longLongValue < -1000000000000LL ? @"channel_id" : @"chat_id";
        NSString *expected = peer.longLongValue > 0 ? @"42" : peer.longLongValue < -1000000000000LL ? @"77" : @"83";
        NSCAssert([delegate.payload[field] isEqual:expected] && [delegate.payload[@"accountId"] isEqual:@"-1"], @"Preserve account bit pattern and peer namespace");
        NSCAssert([delegate.payload[@"messageId.id"] isEqual:@99], @"Retained messages remain directly navigable");
    }
    NSCAssert(TGExtraOpenEventChat(@{@"account": @"account-2", @"peer": @42, @"id": @99, @"namespace": @0, @"retained": @NO}), @"Open a notice-only deletion's chat");
    NSCAssert([delegate.payload[@"accountId"] isEqual:@"2"] && [delegate.payload[@"from_id"] isEqual:@"42"] && !delegate.payload[@"messageId.id"], @"Notice-only navigation must not search for a message that was deleted");
    NSCAssert(TGExtraOpenEventChat(@{@"account": @"account-2", @"peer": @42, @"id": @0}) && !delegate.payload[@"messageId.id"], @"Profile journal entries open the chat without message zero");
    NSCAssert(!TGExtraOpenEventChat(@{@"account": @"unknown", @"peer": @42}), @"Never route unknown accounts into the last active account");
    [defaults removePersistentDomainForName:suite];
    puts("PASS actual UIKit scope controls/save rollback, exclusion removal, selected-account content settings and notification navigation");
} return 0; }
'''
with tempfile.TemporaryDirectory(prefix='tgextra-chat-features-') as tmp:
    main = Path(tmp)/'main.m'
    main.write_text(harness)
    binary = Path(tmp)/'tests'
    sources = ['UI/ChatRulesViewController.m', 'UI/ContentSettingsViewController.m', 'UI/EventNavigation.m']
    subprocess.run(['clang', '-target', platform.machine()+'-apple-ios17.0-macabi', '-isysroot', str(sdk),
        '-iframework', str(frameworks), '-fobjc-arc', '-Werror', '-Wno-incomplete-implementation',
        '-Wno-deprecated-declarations', '-I'+str(root/'Sources/tgapi'), str(main),
        *[str(root/'Sources/tgapi'/s) for s in sources], '-framework', 'Foundation', '-framework', 'UIKit',
        '-framework', 'UserNotifications', '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
