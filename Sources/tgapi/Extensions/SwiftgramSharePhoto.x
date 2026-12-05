#import "SwiftgramSharePhoto.h"
#import <objc/runtime.h>

@interface TGItemProviderSignals : NSObject
+ (id)sgSignalForImageItemProvider:(NSItemProvider *)provider imageMaxDimension:(CGFloat)dimension imageQuality:(CGFloat)quality;
@end

%group TGExtraSwiftgramSharePhoto
%hook TGItemProviderSignals
+ (id)sgSignalForImageItemProvider:(NSItemProvider *)provider imageMaxDimension:(CGFloat)dimension imageQuality:(CGFloat)quality {
    return TGExtraSharePhotoSignal(provider, dimension, quality, ^id {
        return %orig(provider, dimension, quality);
    });
}
%end
%hook NSExtensionContext
- (void)completeRequestReturningItems:(NSArray *)items completionHandler:(void (^)(BOOL))completion {
    TGExtraCancelSharePhotoOperations();
    %orig;
}
- (void)cancelRequestWithError:(NSError *)error {
    TGExtraCancelSharePhotoOperations();
    %orig;
}
%end
%end

%ctor {
    NSString *point = NSBundle.mainBundle.infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"];
    if ([point isEqual:@"com.apple.share-services"]) {
        Method method = class_getClassMethod(NSClassFromString(@"TGItemProviderSignals"),
            @selector(sgSignalForImageItemProvider:imageMaxDimension:imageQuality:));
        char result[8] = {0}, provider[8] = {0}, dimension[8] = {0}, quality[8] = {0};
        if (method) {
            method_getReturnType(method, result, sizeof(result));
            method_getArgumentType(method, 2, provider, sizeof(provider));
            method_getArgumentType(method, 3, dimension, sizeof(dimension));
            method_getArgumentType(method, 4, quality, sizeof(quality));
            if (method_getNumberOfArguments(method) == 5 && result[0] == '@' && provider[0] == '@' && dimension[0] == 'd' && quality[0] == 'd') {
                %init(TGExtraSwiftgramSharePhoto);
            }
        }
    }
}
