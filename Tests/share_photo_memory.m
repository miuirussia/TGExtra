#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>
#import "../Sources/tgapi/Extensions/SwiftgramSharePhoto.h"

@interface PhotoTestSubscriber : NSObject
@property(copy) void (^next)(id);
@property(copy) void (^error)(id);
@property(copy) void (^completed)(void);
- (void)putNext:(id)value;
- (void)putError:(id)value;
- (void)putCompletion;
@end
@implementation PhotoTestSubscriber
- (void)putNext:(id)value { if (self.next) self.next(value); }
- (void)putError:(id)value { if (self.error) self.error(value); }
- (void)putCompletion { if (self.completed) self.completed(); }
@end
@interface MTSignal : NSObject
@property(copy) id (^generator)(id);
- (id)initWithGenerator:(id (^)(id))generator;
- (id)startWithNext:(void (^)(id))next error:(void (^)(id))error completed:(void (^)(void))completed;
@end
@implementation MTSignal
- (id)initWithGenerator:(id (^)(id))generator { if ((self = [super init])) _generator = generator; return self; }
- (id)startWithNext:(void (^)(id))next error:(void (^)(id))error completed:(void (^)(void))completed {
    PhotoTestSubscriber *subscriber = [PhotoTestSubscriber new]; subscriber.next = next; subscriber.error = error; subscriber.completed = completed;
    return self.generator(subscriber);
}
@end
@interface PhotoTestDisposable : NSObject
@property(copy) void (^block)(void);
- (void)dispose;
@end
@implementation PhotoTestDisposable
- (void)dispose { if (self.block) self.block(); self.block = nil; }
@end
@interface PhotoTestProvider : NSItemProvider
@property(copy) void (^callback)(NSURL *, NSError *);
@property NSProgress *loading;
@property NSURL *synchronousURL;
@end
@implementation PhotoTestProvider
- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)identifier { return YES; }
- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)identifier completionHandler:(void (^)(NSURL *, NSError *))handler {
    self.loading = [NSProgress progressWithTotalUnitCount:1];
    if (self.synchronousURL) handler(self.synchronousURL, nil); else self.callback = handler;
    return self.loading;
}
@end
static NSUInteger temporaryCount(void) {
    NSUInteger count = 0;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:NSTemporaryDirectory() error:nil]) if ([name hasPrefix:@"tgextra-share-"]) count++;
    return count;
}
static void createFixture(NSURL *url) {
    CGColorSpaceRef color = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, 4000, 3000, 8, 4000 * 4, color, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(color);
    CGContextSetRGBFillColor(context, .2, .4, .8, 1); CGContextFillRect(context, CGRectMake(0, 0, 4000, 3000));
    CGImageRef image = CGBitmapContextCreateImage(context); CGContextRelease(context);
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.jpeg"), 1, NULL);
    CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)@{(__bridge id)kCGImagePropertyOrientation: @6});
    NSCAssert(CGImageDestinationFinalize(destination), @"generate real JPEG");
    CFRelease(destination); CGImageRelease(image);
}
int main(void) { @autoreleasepool {
    NSURL *input = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"jpg"]]];
    createFixture(input);
    NSUInteger before = temporaryCount();
    NSDictionary *result = TGExtraDownsampleSharePhoto(input, 1280, .52, ^BOOL { return NO; });
    CGSize size = [result[@"scaledImageDimensions"] CGSizeValue];
    NSCAssert(size.width == 960 && size.height == 1280, @"ImageIO applies EXIF orientation and respects pixel bound");
    NSCAssert([result[@"scaledImageData"] length] > 0 && temporaryCount() == before, @"JPEG bytes survive immediate tempfile unlink");
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)result[@"scaledImageData"], NULL);
    NSCAssert(source && CGImageSourceGetCount(source) == 1, @"mapped JPEG remains readable after unlink"); CFRelease(source);
    NSCAssert(!TGExtraDownsampleSharePhoto(input, NAN, .5, ^BOOL { return NO; }), @"reject nonfinite dimension");
    NSCAssert(!TGExtraDownsampleSharePhoto(input, 1280, .5, ^BOOL { return YES; }), @"cancel before ImageIO");
    NSCAssert(!TGExtraDownsampleSharePhoto([NSURL fileURLWithPath:@"/missing"], 1280, .5, ^BOOL { return NO; }), @"missing source falls back");
    __block NSUInteger next = 0, complete = 0, errors = 0, fallbacks = 0, disposed = 0;
    id (^fallback)(void) = ^id {
        fallbacks++;
        return [[MTSignal alloc] initWithGenerator:^id(PhotoTestSubscriber *subscriber) {
            [subscriber putNext:@"original"]; [subscriber putCompletion];
            PhotoTestDisposable *disposable = [PhotoTestDisposable new]; disposable.block = ^{ disposed++; }; return disposable;
        }];
    };
    PhotoTestProvider *provider = [PhotoTestProvider new];
    MTSignal *signal = TGExtraSharePhotoSignal(provider, 1280, .52, fallback);
    id operation = [signal startWithNext:^(id value) { next++; } error:^(id value) { errors++; } completed:^{ complete++; }];
    [operation dispose];
    provider.callback(input, nil); provider.callback = nil;
    NSCAssert(provider.loading.cancelled && next == 0 && complete == 0 && fallbacks == 0, @"cancel suppresses callback and cancels provider progress");
    provider = [PhotoTestProvider new]; signal = TGExtraSharePhotoSignal(provider, 1280, .52, fallback);
    operation = [signal startWithNext:^(id value) { next++; } error:^(id value) { errors++; } completed:^{ complete++; }];
    provider.callback(nil, [NSError errorWithDomain:@"fixture" code:1 userInfo:nil]); provider.callback = nil;
    NSCAssert(fallbacks == 1 && next == 1 && complete == 1 && disposed == 1 && errors == 0, @"fallback synchronous completion disposes returned host disposable");
    [operation dispose];
    provider = [PhotoTestProvider new]; provider.synchronousURL = input;
    signal = TGExtraSharePhotoSignal(provider, 1280, .52, fallback);
    operation = [signal startWithNext:^(id value) { next++; } error:^(id value) { errors++; } completed:^{ complete++; }];
    NSCAssert(next == 2 && complete == 2 && provider.loading.cancelled && fallbacks == 1, @"synchronous provider completion does not leave progress retained");
    [operation dispose];
    provider = [PhotoTestProvider new]; signal = TGExtraSharePhotoSignal(provider, 1280, .52, fallback);
    operation = [signal startWithNext:^(id value) { next++; } error:^(id value) { errors++; } completed:^{ complete++; }];
    TGExtraCancelSharePhotoOperations();
    provider.callback(input, nil); provider.callback = nil;
    NSCAssert(provider.loading.cancelled && next == 2 && complete == 2, @"extension completion cancels pending operations without terminating process");
    // Cancellation after a provider failure must reach an already-running host signal.
    __block PhotoTestSubscriber *hostSubscriber;
    provider = [PhotoTestProvider new];
    signal = TGExtraSharePhotoSignal(provider, 1280, .52, ^id {
        return [[MTSignal alloc] initWithGenerator:^id(PhotoTestSubscriber *subscriber) {
            hostSubscriber = subscriber;
            PhotoTestDisposable *disposable = [PhotoTestDisposable new];
            disposable.block = ^{ disposed++; };
            return disposable;
        }];
    });
    operation = [signal startWithNext:^(id value) { next++; } error:^(id value) { errors++; } completed:^{ complete++; }];
    provider.callback(nil, [NSError errorWithDomain:@"fixture" code:1 userInfo:nil]); provider.callback = nil;
    [operation dispose];
    [hostSubscriber putNext:@"late"]; [hostSubscriber putCompletion];
    NSCAssert(disposed == 2 && next == 2 && complete == 2, @"cancel disposes asynchronous fallback and suppresses late delivery");
    // A subscriber is allowed to cancel reentrantly while receiving a result.
    provider = [PhotoTestProvider new]; signal = TGExtraSharePhotoSignal(provider, 1280, .52, fallback);
    __block id reentrant;
    reentrant = [signal startWithNext:^(id value) { next++; [reentrant dispose]; } error:^(id value) { errors++; } completed:^{ complete++; }];
    provider.callback(input, nil); provider.callback = nil;
    NSCAssert(next == 3 && complete == 2, @"reentrant cancellation suppresses completion");
    reentrant = nil;
    NSCAssert(temporaryCount() == before, @"all branches clean temporary JPEGs");
    [operation dispose];
    [NSFileManager.defaultManager removeItemAtURL:input error:nil];
    puts("PASS real Catalyst ImageIO downsampling, orientation, mapped JPEG lifetime, tempfile cleanup, cancellation, fallback and synchronous callback races");
} return 0; }
