#import "../Sources/tgapi/ContentSettings.h"
#import "../Sources/tgapi/Headers.h"

@implementation MTRequest
- (instancetype)init { if ((self = [super init])) _internalId = NSUUID.UUID; return self; }
- (void)setPayload:(NSData *)payload metadata:(id)metadata shortMetadata:(id)shortMetadata responseParser:(id (^)(NSData *))parser {
    _payload = payload; _metadata = metadata; _shortMetadata = shortMetadata; _responseParser = [parser copy];
}
@end
@implementation MTRequestMessageService
- (void)addRequest:(MTRequest *)request {}
- (void)removeRequestByInternalId:(id)internalId {}
- (void)removeRequestByInternalId:(id)internalId askForReconnectionOnDrop:(bool)ask {}
@end
@implementation MTRpcError
- (id)initWithErrorCode:(int)code errorDescription:(id)description {
    if ((self = [super init])) { _errorCode = code; _errorDescription = description; }
    return self;
}
@end

@interface ContentTestService : MTRequestMessageService
@property NSDictionary *mtProto;
@property NSMutableArray<NSNumber *> *methods;
@property BOOL enabled;
@property BOOL canChange;
@property BOOL rejectSet;
@property BOOL ignoreSet;
@property MTRpcError *rpcError;
@property NSData *malformed;
@end
@implementation ContentTestService
- (instancetype)init {
    if ((self = [super init])) { _methods = [NSMutableArray new]; _canChange = YES; }
    return self;
}
- (void)addRequest:(MTRequest *)request {
    uint32_t method = 0, flags = 0;
    [request.payload getBytes:&method length:4];
    [self.methods addObject:@(method)];
    NSData *response = self.malformed;
    if (!response) {
        if (method == 0x8b9b4dae) {
            uint32_t words[] = {0x57e28221, (self.enabled ? 1u : 0u) | (self.canChange ? 2u : 0u)};
            response = [NSData dataWithBytes:words length:8];
        } else {
            NSCAssert(method == 0xb574b16b && request.payload.length == 8, @"Official set method and payload");
            [request.payload getBytes:&flags range:NSMakeRange(4, 4)];
            if (!self.rejectSet && !self.ignoreSet) self.enabled = (flags & 1) != 0;
            uint32_t result = self.rejectSet ? 0xbc799737 : 0x997275b5;
            response = [NSData dataWithBytes:&result length:4];
        }
    }
    request.completed(self.rpcError ? nil : request.responseParser(response), nil, self.rpcError);
}
@end

static ContentTestService *service(NSString *account) {
    ContentTestService *value = [ContentTestService new];
    value.mtProto = @{@"usageCalculationInfo": @{@"filePath": [NSString stringWithFormat:@"/data/%@/network", account]}};
    return value;
}
static void awaitCall(void (^start)(TGExtraContentSettingsCompletion), void (^check)(NSDictionary *, NSError *)) {
    __block BOOL done = NO;
    start(^(NSDictionary *state, NSError *error) {
        NSCAssert(NSThread.isMainThread, @"Public completion must run on main queue");
        NSCAssert(!done, @"Completion exactly once");
        check(state, error);
        done = YES;
    });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.001]];
    NSCAssert(done, @"Completion must arrive");
}

int main(void) {
    @autoreleasepool {
        ContentTestService *first = service(@"account-11");
        ContentTestService *second = service(@"account-22");
        TGExtraRegisterContentSettingsService(first);
        TGExtraRegisterContentSettingsService(second); // most recent is a different account
        NSCAssert(([[TGExtraContentSettings availableAccounts] isEqual:@[@"account-11", @"account-22"]]), @"Account registry");
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings refreshForAccount:@"account-11" completion:done];
        }, ^(NSDictionary *state, NSError *error) {
            NSCAssert(!error && [state[@"account"] isEqual:@"account-11"] && ![state[@"enabled"] boolValue] && [state[@"canChange"] boolValue], @"Real server state");
        });
        NSCAssert(first.methods.count == 1 && second.methods.count == 0, @"Never route to the last service of another account");
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings refreshForAccount:@"account-404" completion:done];
        }, ^(NSDictionary *state, NSError *error) { NSCAssert(!state && error, @"No fake success for unavailable account"); });
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings setEnabled:YES account:@"account-11" completion:done];
        }, ^(NSDictionary *state, NSError *error) { NSCAssert(!error && [state[@"enabled"] boolValue], @"Set confirmed by server fetch"); });
        NSCAssert(first.enabled && !second.enabled && second.methods.count == 0, @"Write stays on selected account");
        first.canChange = NO;
        NSUInteger before = first.methods.count;
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings setEnabled:NO account:@"account-11" completion:done];
        }, ^(NSDictionary *state, NSError *error) { NSCAssert(error && ![state[@"canChange"] boolValue], @"Server restriction remains visible"); });
        NSCAssert(first.methods.count == before + 1, @"Cannot set when server forbids changes");
        first.canChange = YES; first.rejectSet = YES;
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings setEnabled:NO account:@"account-11" completion:done];
        }, ^(NSDictionary *state, NSError *error) { NSCAssert(error && [state[@"enabled"] boolValue], @"boolFalse must not succeed"); });
        first.rejectSet = NO; first.ignoreSet = YES;
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings setEnabled:NO account:@"account-11" completion:done];
        }, ^(NSDictionary *state, NSError *error) { NSCAssert(error && [state[@"enabled"] boolValue], @"Post-write mismatch must not succeed"); });
        first.rpcError = [[MTRpcError alloc] initWithErrorCode:400 errorDescription:@"SENSITIVE_CHANGE_FORBIDDEN"];
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings refreshForAccount:@"account-11" completion:done];
        }, ^(NSDictionary *state, NSError *error) { NSCAssert(!state && error.code == 400 && [error.localizedDescription isEqual:@"SENSITIVE_CHANGE_FORBIDDEN"], @"Preserve server error"); });
        first.rpcError = nil; first.malformed = [NSData data];
        awaitCall(^(TGExtraContentSettingsCompletion done) {
            [TGExtraContentSettings refreshForAccount:@"account-11" completion:done];
        }, ^(NSDictionary *state, NSError *error) { NSCAssert(!state && error, @"Malformed response must fail"); });
        first.mtProto = @{@"usageCalculationInfo": @{@"filePath": @"/data/account-33/network"}};
        NSCAssert(![[TGExtraContentSettings availableAccounts] containsObject:@"account-11"], @"Changed account association must invalidate the old registration");
        TGExtraRegisterContentSettingsService(first);
        NSCAssert([[TGExtraContentSettings availableAccounts] containsObject:@"account-33"], @"New account can register explicitly");
        puts("PASS content service routing, account revalidation, server restrictions/errors/boolFalse/confirmation and main queue completion");
    }
    return 0;
}
