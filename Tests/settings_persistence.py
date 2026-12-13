#!/usr/bin/env python3
"""Verify preferences across real process exits even when defaults never persist."""
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
HARNESS = r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "Constants.h"

// Model a host that returns stale defaults on every new launch, regardless of sync.
@interface NonpersistentDefaults : NSUserDefaults
@property NSMutableDictionary *values;
@end
@implementation NonpersistentDefaults
- (instancetype)init {
    if ((self = [super init])) {
        _values = [@{kDisableOnlineStatus: @YES, kIgnorePrivateChatCopyProtection: @NO,
                     kGhostModeEnabled: @YES, kDisableTypingStatus: @YES,
                     @"TGExtraFeatureMigrationDone": @YES, @"HostSetting": @"keep",
                     @"TGExtraEditHistory": @{@"keep": @YES}} mutableCopy];
    }
    return self;
}
- (id)objectForKey:(NSString *)key { return self.values[key]; }
- (BOOL)boolForKey:(NSString *)key { return [[self objectForKey:key] boolValue]; }
- (void)setObject:(id)value forKey:(NSString *)key { self.values[key] = value; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (BOOL)synchronize { return YES; } // Success does not guarantee the next launch's state.
@end

void TGExtraMigrateDefaults(NSUserDefaults *defaults);
int main(int argc, const char **argv) {
    @autoreleasepool {
        NSCAssert(argc == 3, @"mode and expected online state required");
        NonpersistentDefaults *defaults = [NonpersistentDefaults new];
        Method method = class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults));
        method_setImplementation(method, imp_implementationWithBlock(^id(id cls) { return defaults; }));
        NSString *mode = @(argv[1]);
        BOOL hidden = atoi(argv[2]) != 0;
        if ([mode isEqual:@"write"] || [mode isEqual:@"fail"]) {
            [defaults setBool:hidden forKey:kDisableOnlineStatus];
            [defaults setBool:!hidden forKey:kIgnorePrivateChatCopyProtection];
            [defaults setBool:hidden forKey:kDisableDoubleTapReactions];
            [defaults setBool:hidden forKey:kForceProfileServerLookup];
            [defaults setBool:hidden forKey:kHideRecordingButton];
            [defaults setBool:hidden forKey:kNewsAddedByDefault];
            [defaults setBool:hidden forKey:kCollapseFilteredMessages];
            [defaults setBool:hidden forKey:kVideoToVoice];
            [defaults setBool:hidden forKey:kVideoToRound];
            [defaults setBool:NO forKey:kGhostModeEnabled];
            [defaults setObject:@"ru" forKey:@"TGExtraLanguage"];
            [defaults setObject:@12.34 forKey:FAKE_LATITUDE_KEY];
            [defaults setObject:@[@{@"id": @42, @"name": @"Test"}] forKey:kGhostExceptions];
            BOOL saved = TGExtraSavePreferences();
            NSCAssert(saved == [mode isEqual:@"write"], @"Report the actual file-write result");
            [defaults synchronize];
        } else if ([mode isEqual:@"read"]) {
            TGExtraRestorePreferences();
            TGExtraMigrateDefaults(defaults);
            NSCAssert([defaults boolForKey:kDisableOnlineStatus] == hidden, @"Restore an explicit online-status value");
            NSCAssert([defaults boolForKey:kIgnorePrivateChatCopyProtection] == !hidden, @"Restore the private-chat copy option");
            NSCAssert([defaults boolForKey:kDisableDoubleTapReactions] == hidden, @"Restore the double-tap reaction option");
            NSCAssert([defaults boolForKey:kForceProfileServerLookup] == hidden, @"Restore the profile server lookup diagnostic option");
            NSCAssert([defaults boolForKey:kHideRecordingButton] == hidden, @"Restore recording button removal");
            NSCAssert([defaults boolForKey:kNewsAddedByDefault] == hidden, @"Restore the News default tab");
            NSCAssert([defaults boolForKey:kCollapseFilteredMessages] == hidden, @"Restore filtered post collapsing");
            NSCAssert([defaults boolForKey:kVideoToVoice] == hidden, @"Restore the video-to-voice checkbox");
            NSCAssert([defaults boolForKey:kVideoToRound] == hidden, @"Restore the video-to-round checkbox");
            NSCAssert(![defaults boolForKey:kGhostModeEnabled], @"False must override stale true defaults despite enabled subfeatures");
            NSCAssert([[defaults objectForKey:@"TGExtraLanguage"] isEqual:@"ru"], @"Preserve the selected language");
            NSCAssert([[defaults objectForKey:FAKE_LATITUDE_KEY] isEqual:@12.34], @"Preserve coordinates");
            NSCAssert([[defaults objectForKey:kGhostExceptions] count] == 1, @"Preserve exceptions");
            [defaults setBool:!hidden forKey:kDisableOnlineStatus];
            TGExtraRestorePreferences();
            NSCAssert([defaults boolForKey:kDisableOnlineStatus] == !hidden, @"Restoration only runs once, never overwriting live changes");
        } else {
            TGExtraRestorePreferences();
            NSCAssert([defaults boolForKey:kDisableOnlineStatus], @"Missing or corrupt files preserve legacy settings");
            NSCAssert(![defaults boolForKey:kIgnorePrivateChatCopyProtection], @"A fresh install keeps the private-chat copy option off");
            NSCAssert(![defaults boolForKey:kDisableDoubleTapReactions], @"A fresh install keeps double-tap reactions enabled");
            NSCAssert(![defaults boolForKey:kHideRecordingButton], @"Recording button removal defaults off");
            NSCAssert(![defaults boolForKey:kVideoToVoice], @"Video to voice defaults off");
            NSCAssert(![defaults boolForKey:kVideoToRound], @"Video to round defaults off");
        }
        NSCAssert([[defaults objectForKey:@"HostSetting"] isEqual:@"keep"], @"Never restore the host app's settings");
        NSCAssert([[defaults objectForKey:@"TGExtraEditHistory"] isEqual:@{@"keep": @YES}], @"Never restore message data with settings");
    }
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix='tgextra-persistence-') as tmp:
    work = Path(tmp)
    harness = work / 'main.m'
    harness.write_text(HARNESS)
    binary = work / 'persistence-tests'
    subprocess.run(['clang', '-fobjc-arc', '-Werror', '-DTGEXTRA_TESTING',
                    '-framework', 'Foundation', '-I' + str(ROOT / 'Sources/tgapi'),
                    str(harness), str(ROOT / 'Sources/tgapi/Preferences.m'),
                    str(ROOT / 'Sources/tgapi/DefaultsMigration.m'), '-o', str(binary)], check=True)
    settings = work / 'container/Library/Application Support/TGExtra/Preferences.plist'
    env = dict(os.environ, TGEXTRA_TEST_PREFERENCES_PATH=str(settings))

    def run(mode, hidden=False, environment=env):
        subprocess.run([str(binary), mode, str(int(hidden))], env=environment, check=True)

    run('legacy')
    for hidden in (False, True, False):
        run('write', hidden)
        saved = plistlib.loads(settings.read_bytes())
        assert saved['disableOnlineStatus'] == hidden
        assert saved['TGExtraIgnorePrivateChatCopyProtection'] == (not hidden)
        assert saved['TGExtraDisableDoubleTapReactions'] == hidden
        assert saved['TGExtraHideRecordingButton'] == hidden
        assert saved['TGExtraNewsAddedByDefault'] == hidden
        assert saved['TGExtraVideoToVoice'] == hidden
        assert saved['TGExtraVideoToRound'] == hidden
        assert 'HostSetting' not in saved and 'TGExtraEditHistory' not in saved
        # Even an unexpected field in the file cannot overwrite unrelated defaults.
        saved.update(HostSetting='replace', TGExtraEditHistory={})
        settings.write_bytes(plistlib.dumps(saved))
        run('read', hidden)

    previous = settings.read_bytes()
    blocker = work / 'not-a-directory'
    blocker.write_text('keep')
    run('fail', environment=dict(env, TGEXTRA_TEST_PREFERENCES_PATH=str(blocker / 'Preferences.plist')))
    assert settings.read_bytes() == previous, 'A failed save must not damage the last snapshot'
    assert blocker.read_text() == 'keep'
    settings.write_text('not a property list')
    run('legacy')

print('PASS real-process settings persistence: online off/on/off, private-copy on/off/on, legacy fallback, false values, isolation and failed writes')

# Exercise Preferences and the actual cross-process publisher together. The
# ordinary persistence harness above intentionally has no shared-container link.
EXTENSION_HARNESS = r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>
#import "Constants.h"
#import "Extensions/SharedContainer.h"

static void pump(NSTimeInterval seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}
static NSDictionary *settings(NSUInteger value) {
    return @{kAntiRevoke: @((value & 1) != 0), kAntiEdit: @((value & 2) != 0),
        kAntiAutoDelete: @((value & 4) != 0), kAntiSelfDestruct: @((value & 8) != 0),
        kAntiRevokePrivate: @((value & 16) != 0), kAntiRevokeGroups: @((value & 32) != 0),
        kAntiRevokeChannels: @((value & 64) != 0),
        kDeletionBanner: @((value & 128) != 0), kDeletionBannerPrivate: @((value & 256) != 0),
        kDeletionBannerGroups: @((value & 512) != 0), kDeletionBannerChannels: @((value & 1024) != 0),
        kAntiRevokeExcludedPeers: @[@(value + 1), @(-1000000000000LL - (long long)value - 1)]};
}
static void save(NSUserDefaults *defaults, NSDictionary *values) {
    @synchronized(defaults) {
        for (NSString *key in values) [defaults setObject:values[key] forKey:key];
        NSCAssert(TGExtraSavePreferences(), @"Local preference save succeeds independently of a busy extension queue");
    }
}
static void edit(NSUserDefaults *defaults, NSDictionary *values) {
    @synchronized(defaults) {
        for (NSString *key in values) [defaults setObject:values[key] forKey:key];
    }
}
static void awaitSettings(NSDictionary *expected) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (![TGExtraExtensionSnapshot()[@"settings"] isEqual:expected] && deadline.timeIntervalSinceNow > 0) pump(0.01);
    NSCAssert([TGExtraExtensionSnapshot()[@"settings"] isEqual:expected], @"Newest complete settings must reach the real shared publisher");
}
static int holdQueue(NSURL *root) {
    NSString *path = [root.path stringByAppendingPathComponent:@"Library/Application Support/TGExtraExtension/queue.lock"];
    int fd = open(path.fileSystemRepresentation, O_RDWR);
    NSCAssert(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0, @"Hold the real shared-container lock");
    return fd;
}
int main(int argc, char **argv) { @autoreleasepool {
    NSURL *root = [NSURL fileURLWithPath:@(argv[1])];
    TGExtraSetSharedContainerForTesting(root);
    NSString *suite = [@"TGExtra.ExtensionSettingsTest." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    method_setImplementation(class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults)),
        imp_implementationWithBlock(^id(id cls) { return defaults; }));
    save(defaults, settings(0)); awaitSettings(settings(0));
    save(defaults, settings(2047)); awaitSettings(settings(2047));
    save(defaults, settings(0)); awaitSettings(settings(0));
    int fd = holdQueue(root);
    save(defaults, settings(1));
    __block BOOL mainQueueRan = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ mainQueueRan = YES; });
    pump(0.35);
    NSCAssert(mainQueueRan && [TGExtraExtensionSnapshot()[@"settings"] isEqual:settings(0)],
        @"A busy cross-process lock leaves the old snapshot intact and does not block the UI queue");
    flock(fd, LOCK_UN); close(fd);
    awaitSettings(settings(1)); // No second save or foreground activation.

    fd = holdQueue(root);
    save(defaults, settings(2)); pump(0.1); // An older failed attempt has a retry scheduled.
    dispatch_apply(32, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
        save(defaults, settings(index + 3));
    });
    save(defaults, settings(127)); pump(0.1);
    flock(fd, LOCK_UN); close(fd);
    awaitSettings(settings(127)); // Concurrent updates must converge without another save.
    save(defaults, settings(64)); awaitSettings(settings(64));
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.2];
    while (deadline.timeIntervalSinceNow > 0) {
        pump(0.01);
        NSCAssert([TGExtraExtensionSnapshot()[@"settings"] isEqual:settings(64)],
            @"A stale retry cannot overwrite a newer successful publication");
    }
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:NSProcessInfo.processInfo.environment[@"TGEXTRA_TEST_PREFERENCES_PATH"]];
    for (NSString *key in settings(64)) NSCAssert([saved[key] isEqual:settings(64)[key]], @"Persistence and publisher agree on the latest state");

    fd = holdQueue(root);
    @synchronized(defaults) {
        save(defaults, settings(193)); // A commits the banner master too.
        edit(defaults, settings(322)); // B changes the banner filter but is never saved.
    }
    pump(0.1);
    flock(fd, LOCK_UN); close(fd);
    awaitSettings(settings(193));
    NSCAssert([[defaults objectForKey:kAntiRevokeExcludedPeers] isEqual:settings(322)[kAntiRevokeExcludedPeers]],
        @"Unsaved B is still live while the extension must converge to committed A");
    save(defaults, settings(67)); awaitSettings(settings(67));
    pump(0.8);
    NSCAssert([TGExtraExtensionSnapshot()[@"settings"] isEqual:settings(67)], @"Successful C supersedes the older A retry");

    fd = holdQueue(root);
    save(defaults, settings(68)); pump(0.1);
    edit(defaults, settings(69));
    NSString *path = NSProcessInfo.processInfo.environment[@"TGEXTRA_TEST_PREFERENCES_PATH"];
    NSString *backup = [path stringByAppendingString:@".saved"];
    NSFileManager *files = NSFileManager.defaultManager;
    NSCAssert([files moveItemAtPath:path toPath:backup error:nil] &&
        [files createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:nil], @"Force a real preference-write failure");
    NSCAssert(!TGExtraSavePreferences(), @"Failed B save must not request publication");
    NSCAssert([files removeItemAtPath:path error:nil] && [files moveItemAtPath:backup toPath:path error:nil], @"Restore the untouched committed file");
    flock(fd, LOCK_UN); close(fd);
    awaitSettings(settings(68)); // B remains in defaults until the UI rolls it back.
    saved = [NSDictionary dictionaryWithContentsOfFile:path];
    for (NSString *key in settings(68)) NSCAssert([saved[key] isEqual:settings(68)[key]], @"Rejected B cannot change local or extension committed state");
    edit(defaults, settings(68));
    save(defaults, settings(70)); awaitSettings(settings(70));
    pump(0.8);
    NSCAssert([TGExtraExtensionSnapshot()[@"settings"] isEqual:settings(70)], @"Newest successful state wins after failed-save rollback");

    TGExtraSetSharedContainerForTesting(nil);
    save(defaults, settings(71)); pump(0.3);
    NSCAssert(!TGExtraExtensionSnapshot(), @"No entitled group leaves local saves usable without publication");
    TGExtraSetSharedContainerForTesting(root); pump(0.3);
    NSCAssert([TGExtraExtensionSnapshot()[@"settings"] isEqual:settings(70)], @"A no-group request must not leave a retry behind");
    [defaults removePersistentDomainForName:suite];
    puts("PASS real Preferences/shared publisher: busy-lock retry, UI progress, concurrent updates, committed snapshots across unsaved/failed edits, newest-state delivery, stale-retry cancellation and no-group behavior");
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='tgextra-extension-settings-') as tmp:
    work = Path(tmp)
    main = work / 'main.m'
    main.write_text(EXTENSION_HARNESS)
    binary = work / 'tests'
    subprocess.run(['clang', '-fobjc-arc', '-fblocks', '-Werror', '-DTGEXTRA_TESTING', '-DTGEXTRA_EXTENSION_TESTING',
                    '-framework', 'Foundation', '-I' + str(ROOT / 'Sources/tgapi'), str(main),
                    str(ROOT / 'Sources/tgapi/Preferences.m'), str(ROOT / 'Sources/tgapi/Extensions/SharedContainer.m'),
                    '-o', str(binary)], check=True)
    subprocess.run([str(binary), str(work / 'group')],
                   env=dict(os.environ, TGEXTRA_TEST_PREFERENCES_PATH=str(work / 'Preferences.plist')),
                   check=True, timeout=15)
