#if TGEXTRA_EXTENSION_TARGET
#import "../Headers.h"
#import "NotificationPacket.h"

@interface TGExtraNotificationRustBridge : NSObject
@end

%group TGExtraNotificationEngine
// Register the ABI-5 runtime name only in notification extensions. A sideload
// injector may also load this dylib into the app, which owns its own bridge.
%subclass TGExtraRustBridge : TGExtraNotificationRustBridge
%end
%hook MTRequest
- (void)setPayload:(NSData *)payload metadata:(id)metadata shortMetadata:(id)shortMetadata responseParser:(id (^)(NSData *))parser {
    if (payload.length < 4 || !parser) {
        %orig;
        return;
    }
    int32_t function = 0;
    [payload getBytes:&function length:4];
    TGExtraSetHistoryRequestService(self, nil);
    __weak MTRequest *weakRequest = self;
    id (^wrapped)(NSData *) = ^id(NSData *data) {
        MTRequest *request = weakRequest;
        return parser(TGExtraProcessNotificationPacket(data, TGExtraHistoryAccountForRequest(request), function, request.payload));
    };
    %orig(payload, metadata, shortMetadata, wrapped);
}
%end
%hook MTRequestMessageService
- (void)addRequest:(MTRequest *)request {
    TGExtraSetHistoryRequestService(request, self);
    %orig;
}
%end
%hook MTProto
- (id)parseMessage:(NSData *)data {
    return %orig(TGExtraProcessNotificationPacket(data, TGExtraHistoryAccountForMTProto(self), 0, nil));
}
%end
%end

%ctor {
    NSString *point = NSBundle.mainBundle.infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"];
    if ([point isEqual:@"com.apple.usernotifications.service"]) {
        %init(TGExtraNotificationEngine);
    }
}
#endif
