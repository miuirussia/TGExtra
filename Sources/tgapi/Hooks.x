#import "Headers.h"
#import "ForwardCopy.h"
#import "ContentSettings.h"
#import "Extensions/SharedContainer.h"
#import <UIKit/UIKit.h>

@interface TLParser (NotificationHistoryImport)
+ (BOOL)importNotificationEntry:(NSDictionary *)entry;
@end

static void TGExtraImportNotificationHistory(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("TGExtra.NotificationImport", DISPATCH_QUEUE_SERIAL); });
    // Scheduling state belongs to the main queue; SQLite work must not block it.
    static BOOL inFlight = NO, retryScheduled = NO;
    static NSUInteger generation = 0;
    static NSTimeInterval retryDelay = 1;
    if (inFlight || !TGExtraSharedContainerURL()) return;
    inFlight = YES;
    dispatch_async(queue, ^{
        BOOL imported = TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) {
            return [TLParser importNotificationEntry:entry];
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            inFlight = NO;
            if (imported) { generation++; retryScheduled = NO; retryDelay = 1; return; }
            if (retryScheduled) return;
            retryScheduled = YES;
            NSUInteger attempt = ++generation;
            NSTimeInterval delay = retryDelay;
            retryDelay = MIN(60, retryDelay * 2);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (generation != attempt) return;
                retryScheduled = NO;
                if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) TGExtraImportNotificationHistory();
            });
        });
    });
}

%group TGExtraApplicationEngine

%hook MTRequest
%property(nonatomic, strong) NSData *fakeData;
%property(nonatomic, strong) NSNumber *functionID;

- (void)setPayload:(NSData *)payload metadata:(id)metadata shortMetadata:(id)shortMetadata responseParser:(id (^)(NSData *))responseParser {
    if (TGExtraIsInternalCopyRequest(self) || TGExtraIsPreparingReadContentsRequest(self) || TGExtraIsGhostReadRequest(self)) {
        %orig;
        return;
    }
    self.fakeData = nil;
    TGExtraSetHistoryRequestService(self, nil);
    if (payload.length < 4 || !responseParser) {
        %orig;
        return;
    }
    int32_t functionID = 0;
    [payload getBytes:&functionID length:4];
    self.functionID = @(functionID);
    payload = TGExtraRewriteRequestPayload(payload);
    self.fakeData = TGExtraFakeResponseForPayload(payload);
    __weak MTRequest *weakRequest = self;
    id (^wrappedParser)(NSData *) = ^id(NSData *data) {
        id native = [TLParser nativeTLAvailable] ? TGExtraNativePacket(data,
            TGExtraHistoryAccountForRequest(weakRequest), functionID, weakRequest.payload) : nil;
        if (native) {
            id previous = TGExtraNativeBegin(native);
            @try { return responseParser(data); }
            @finally { TGExtraNativeEnd(previous); }
        }
        NSData *patched = [TLParser handleResponse:data functionID:@(functionID)
                                          account:TGExtraHistoryAccountForRequest(weakRequest)
                                   requestPayload:weakRequest.payload];
        return responseParser(patched ?: data);
    };
    %orig(payload, metadata, shortMetadata, wrappedParser);
}
%end

%hook MTRequestMessageService
- (void)addRequest:(MTRequest *)request {
    if (TGExtraIsInternalCopyRequest(request) || TGExtraIsGhostReadRequest(request)) {
        %orig;
        return;
    }
    TGExtraSetHistoryRequestService(request, self);
    if ([TLParser isAccountServicePayload:request.payload]) TGExtraRegisterContentSettingsService(self);
    TGExtraPrepareReadContentsRequest(request, TGExtraHistoryAccountForRequest(request));
    TGExtraPrepareGhostRequest(request, self);
    if (TGExtraPrepareForwardRequest(request, self, ^{
        TGExtraWrapForwardRequest(request, self);
        %orig;
    })) return;
    TGExtraWrapForwardRequest(request, self);
    if (request.fakeData && request.completed && request.responseParser) {
        MTRequestResponseInfo *info = [[%c(MTRequestResponseInfo) alloc]
            initWithNetworkType:1 timestamp:NSDate.date.timeIntervalSince1970 duration:0.045];
        id result = request.responseParser(request.fakeData);
        request.completed(result, info, nil);
        return;
    }
    %orig;
}

- (void)removeRequestByInternalId:(id)internalId {
    TGExtraCancelForwardRequest(internalId, self);
    %orig;
}

- (void)removeRequestByInternalId:(id)internalId askForReconnectionOnDrop:(bool)askForReconnectionOnDrop {
    TGExtraCancelForwardRequest(internalId, self);
    %orig;
}
%end

%hook MTProto
- (id)parseMessage:(NSData *)data {
    id native = [TLParser nativeTLAvailable] ? TGExtraNativePacket(data, TGExtraHistoryAccountForMTProto(self), 0, nil) : nil;
    if (native) {
        id previous = TGExtraNativeBegin(native);
        @try {
            return %orig(data);
        }
        @finally { TGExtraNativeEnd(previous); }
    }
    NSData *patched = [TLParser stripAntiSelfDestruct:data account:TGExtraHistoryAccountForMTProto(self)];
    return %orig(patched ?: data);
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"appex"]) {
        %init(TGExtraApplicationEngine);
        dispatch_async(dispatch_get_main_queue(), ^{ TGExtraImportNotificationHistory(); });
        [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification" object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(NSNotification *note) { TGExtraPublishCurrentExtensionSettings(); TGExtraImportNotificationHistory(); }];
    }
}
