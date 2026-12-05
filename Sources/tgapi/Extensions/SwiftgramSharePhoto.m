#import "SwiftgramSharePhoto.h"
#import <ImageIO/ImageIO.h>
#include <math.h>

@protocol TGEShareDisposable <NSObject>
- (void)dispose;
@end
@protocol TGEShareSubscriber <NSObject>
- (void)putNext:(id)value;
- (void)putError:(id)error;
- (void)putCompletion;
@end
@protocol TGEShareSignal <NSObject>
- (instancetype)initWithGenerator:(id<TGEShareDisposable> (^)(id<TGEShareSubscriber>))generator;
- (id<TGEShareDisposable>)startWithNext:(void (^)(id))next error:(void (^)(id))error completed:(void (^)(void))completed;
@end

@interface TGESharePhotoOperation : NSObject <TGEShareDisposable>
@property NSRecursiveLock *lock;
@property BOOL cancelled;
@property BOOL terminal;
@property NSProgress *progress;
@property id<TGEShareDisposable> fallback;
@property id<TGEShareSubscriber> subscriber;
- (BOOL)isCancelled;
- (void)emit:(id)value;
- (void)finish:(id)error failed:(BOOL)failed;
@end

static NSHashTable *operations(void) {
    static NSHashTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ table = NSHashTable.weakObjectsHashTable; });
    return table;
}
@implementation TGESharePhotoOperation
- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSRecursiveLock new];
        NSHashTable *table = operations();
        @synchronized(table) { [table addObject:self]; }
    }
    return self;
}
- (BOOL)isCancelled { [self.lock lock]; BOOL result = self.cancelled || self.terminal; [self.lock unlock]; return result; }
- (void)emit:(id)value {
    [self.lock lock];
    if (!self.cancelled && !self.terminal) [self.subscriber putNext:value];
    [self.lock unlock];
}
- (void)finish:(id)error failed:(BOOL)failed {
    [self.lock lock];
    if (!self.cancelled && !self.terminal) {
        self.terminal = YES;
        id<TGEShareSubscriber> subscriber = self.subscriber;
        self.subscriber = nil;
        if (failed) [subscriber putError:error]; else [subscriber putCompletion];
    }
    self.progress = nil;
    id<TGEShareDisposable> disposable = self.fallback;
    self.fallback = nil;
    [self.lock unlock];
    [disposable dispose];
}
- (void)dispose {
    [self.lock lock];
    self.cancelled = YES;
    NSProgress *progress = self.progress;
    id<TGEShareDisposable> fallback = self.fallback;
    self.progress = nil; self.fallback = nil; self.subscriber = nil;
    [self.lock unlock];
    [progress cancel]; [fallback dispose];
}
@end

void TGExtraCancelSharePhotoOperations(void) {
    NSHashTable *table = operations(); NSArray *active;
    @synchronized(table) { active = table.allObjects; }
    for (TGESharePhotoOperation *operation in active) [operation dispose];
}

NSDictionary *TGExtraDownsampleSharePhoto(NSURL *url, CGFloat dimension, CGFloat quality, BOOL (^cancelled)(void)) {
    if (!url.isFileURL || !isfinite(dimension) || dimension < 1 || dimension > 2048 ||
        !isfinite(quality) || quality < 0 || quality > 1 || cancelled()) return nil;
    NSDictionary *options = @{(__bridge id)kCGImageSourceShouldCache: @NO};
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)options);
    if (!source) return nil;
    // Preserve the host's fallback handling for animation and unsupported containers.
    if (CGImageSourceGetCount(source) != 1 || cancelled()) { CFRelease(source); return nil; }
    NSDictionary *thumbnailOptions = @{
        (__bridge id)kCGImageSourceShouldCache: @NO,
        (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @(floor(dimension)),
        (__bridge id)kCGImageSourceShouldCacheImmediately: @YES};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)thumbnailOptions);
    CFRelease(source);
    if (!image) return nil;
    if (cancelled()) { CGImageRelease(image); return nil; }
    CGSize size = CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image));
    NSURL *output = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"tgextra-share-%@.jpg", NSUUID.UUID.UUIDString]]];
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)output, CFSTR("public.jpeg"), 1, NULL);
    BOOL written = NO;
    if (destination) {
        CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)@{(__bridge id)kCGImageDestinationLossyCompressionQuality: @(quality)});
        written = CGImageDestinationFinalize(destination);
        CFRelease(destination);
    }
    CGImageRelease(image);
    NSData *data = written && !cancelled() ? [NSData dataWithContentsOfURL:output options:NSDataReadingMappedIfSafe error:nil] : nil;
    // An NSData mapping retains the inode; unlink immediately on every path.
    [NSFileManager.defaultManager removeItemAtURL:output error:nil];
    return data && !cancelled() ? @{@"scaledImageData": data, @"scaledImageDimensions": [NSValue valueWithCGSize:size]} : nil;
}

id TGExtraSharePhotoSignal(NSItemProvider *provider, CGFloat dimension, CGFloat quality, id (^fallback)(void)) {
    Class signal = NSClassFromString(@"MTSignal");
    if (!signal || ![signal instancesRespondToSelector:@selector(initWithGenerator:)] ||
        ![signal instancesRespondToSelector:@selector(startWithNext:error:completed:)] ||
        ![provider hasItemConformingToTypeIdentifier:@"public.image"] ||
        !isfinite(dimension) || dimension < 1 || dimension > 2048 || !isfinite(quality) || quality < 0 || quality > 1) return fallback();
    return [(id<TGEShareSignal>)[signal alloc] initWithGenerator:^id<TGEShareDisposable>(id<TGEShareSubscriber> subscriber) {
        TGESharePhotoOperation *operation = [TGESharePhotoOperation new]; operation.subscriber = subscriber;
        void (^original)(void) = ^{
            if ([operation isCancelled]) return;
            id<TGEShareSignal> host = fallback();
            // Weak callbacks break the operation -> disposable -> callbacks cycle.
            __weak TGESharePhotoOperation *weakOperation = operation;
            id<TGEShareDisposable> disposable = [host startWithNext:^(id value) { [weakOperation emit:value]; }
                error:^(id error) { [weakOperation finish:error failed:YES]; }
                completed:^{ [weakOperation finish:nil failed:NO]; }];
            [operation.lock lock];
            BOOL dispose = operation.cancelled || operation.terminal;
            if (!dispose) operation.fallback = disposable;
            [operation.lock unlock];
            if (dispose) [disposable dispose];
        };
        NSProgress *progress = [provider loadFileRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSURL *url, NSError *error) {
            if ([operation isCancelled]) return;
            NSDictionary *result;
            // The provider file is valid only for the lifetime of this callback.
            // Serialize ImageIO decoding so a multi-photo share never decodes N photos concurrently.
            static NSLock *decodeLock;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ decodeLock = [NSLock new]; });
            [decodeLock lock];
            @autoreleasepool { result = error ? nil : TGExtraDownsampleSharePhoto(url, dimension, quality, ^BOOL { return [operation isCancelled]; }); }
            [decodeLock unlock];
            if ([operation isCancelled]) return;
            if (result) { [operation emit:result]; [operation finish:nil failed:NO]; }
            else original();
        }];
        [operation.lock lock];
        BOOL cancel = operation.cancelled || operation.terminal;
        if (!cancel) operation.progress = progress;
        [operation.lock unlock];
        if (cancel) [progress cancel];
        return operation;
    }];
}
