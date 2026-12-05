#import "ContentSettings.h"
#import "Headers.h"

static NSString *const contentErrorDomain = @"TGExtraContentSettings";
static NSMapTable<NSString *, MTRequestMessageService *> *contentServices(void) {
    static NSMapTable *services;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ services = [NSMapTable strongToWeakObjectsMapTable]; });
    return services;
}

void TGExtraRegisterContentSettingsService(MTRequestMessageService *service) {
    NSString *account = TGExtraHistoryAccountForRequestService(service);
    if (!account.length) return;
    NSMapTable *services = contentServices();
    @synchronized(services) {
        // Remove stale associations if a service changes its account path.
        for (NSString *key in services.keyEnumerator.allObjects) {
            if ([services objectForKey:key] == service && ![key isEqualToString:account])
                [services removeObjectForKey:key];
        }
        [services setObject:service forKey:account];
    }
}

static MTRequestMessageService *contentService(NSString *account) {
    if (!account.length) return nil;
    NSMapTable *services = contentServices();
    @synchronized(services) {
        MTRequestMessageService *service = [services objectForKey:account];
        if (![TGExtraHistoryAccountForRequestService(service) isEqualToString:account]) {
            [services removeObjectForKey:account];
            return nil;
        }
        return service;
    }
}

static NSError *contentError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:contentErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}
static void contentComplete(TGExtraContentSettingsCompletion completion, NSDictionary *state, NSError *error) {
    dispatch_async(dispatch_get_main_queue(), ^{ completion(state, error); });
}

// The official MTProto functions have no account parameter: account selection is
// entirely the request service. Never substitute the most recently seen service.
static void contentRequest(NSString *account, BOOL setting, BOOL enabled,
                           void (^completion)(NSData *, NSError *)) {
    MTRequestMessageService *service = contentService(account);
    MTRequest *request = [[NSClassFromString(@"MTRequest") alloc] init];
    if (!service || !request) {
        completion(nil, contentError(1, @"No active request service for this account."));
        return;
    }
    uint32_t words[] = {setting ? 0xb574b16b : 0x8b9b4dae, enabled ? 1u : 0u};
    NSData *payload = [NSData dataWithBytes:words length:setting ? 8 : 4];
    [request setPayload:payload metadata:nil shortMetadata:@"TGExtra.contentSettings"
        responseParser:^id(NSData *bytes) { return bytes; }];
    request.needsTimeoutTimer = YES;
    NSObject *gate = [NSObject new];
    __block BOOL finished = NO;
    void (^finish)(NSData *, NSError *) = ^(NSData *bytes, NSError *error) {
        @synchronized(gate) {
            if (finished) return;
            finished = YES;
        }
        completion(bytes, error);
    };
    request.completed = ^(id result, MTRequestResponseInfo *info, MTRpcError *error) {
        if (error) {
            finish(nil, contentError(error.errorCode, error.errorDescription ?: @"Content settings request failed."));
        } else if ([result isKindOfClass:NSData.class]) {
            finish(result, nil);
        } else {
            finish(nil, contentError(2, @"Unexpected content settings response."));
        }
    };
    // Associate even without the caller's hook, then recheck the account before sending.
    TGExtraSetHistoryRequestService(request, service);
    if (![TGExtraHistoryAccountForRequest(request) isEqualToString:account]) {
        finish(nil, contentError(1, @"The request service no longer belongs to this account."));
        return;
    }
    [service addRequest:request];
    __weak MTRequest *weakRequest = request;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @synchronized(gate) { if (finished) return; }
        finish(nil, contentError(3, @"Content settings request timed out."));
        MTRequest *pending = weakRequest;
        if (pending) [service removeRequestByInternalId:pending.internalId];
    });
}

@implementation TGExtraContentSettings
+ (NSArray<NSString *> *)availableAccounts {
    NSMapTable *services = contentServices();
    NSMutableArray *accounts = [NSMutableArray new];
    @synchronized(services) {
        for (NSString *account in services.keyEnumerator.allObjects) {
            if (contentService(account)) [accounts addObject:account];
        }
    }
    return [accounts sortedArrayUsingSelector:@selector(compare:)];
}

+ (void)refreshForAccount:(NSString *)account completion:(TGExtraContentSettingsCompletion)completion {
    if (!completion) return;
    account = [account copy];
    contentRequest(account, NO, NO, ^(NSData *bytes, NSError *error) {
        if (error) { contentComplete(completion, nil, error); return; }
        uint32_t words[2] = {0, 0};
        if (bytes.length == sizeof(words)) [bytes getBytes:words length:sizeof(words)];
        if (bytes.length != sizeof(words) || words[0] != 0x57e28221) {
            contentComplete(completion, nil, contentError(2, @"Invalid account.contentSettings response."));
            return;
        }
        contentComplete(completion, @{@"account": account, @"enabled": @((words[1] & 1) != 0),
                                      @"canChange": @((words[1] & 2) != 0)}, nil);
    });
}

+ (void)setEnabled:(BOOL)enabled account:(NSString *)account completion:(TGExtraContentSettingsCompletion)completion {
    if (!completion) return;
    account = [account copy];
    [self refreshForAccount:account completion:^(NSDictionary *state, NSError *error) {
        if (error) { completion(state, error); return; }
        if (![state[@"canChange"] boolValue]) {
            completion(state, contentError(4, @"Telegram does not allow this account to change sensitive content settings."));
            return;
        }
        contentRequest(account, YES, enabled, ^(NSData *bytes, NSError *requestError) {
            uint32_t result = 0;
            if (bytes.length == 4) [bytes getBytes:&result length:4];
            if (requestError || bytes.length != 4 || result != 0x997275b5) {
                contentComplete(completion, state, requestError ?: contentError(5, @"Telegram did not accept the content settings change."));
                return;
            }
            [self refreshForAccount:account completion:^(NSDictionary *confirmed, NSError *refreshError) {
                if (!refreshError && [confirmed[@"enabled"] boolValue] != enabled)
                    refreshError = contentError(6, @"Telegram did not confirm the requested content setting.");
                completion(confirmed, refreshError);
            }];
        });
    }];
}
@end
