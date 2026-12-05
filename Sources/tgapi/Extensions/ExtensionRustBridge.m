#if TGEXTRA_EXTENSION_TARGET
#define TGExtraRustBridge TGExtraNotificationRustBridge
#import "../RustBridge.h"
#import "../../tgapiC/include/Tweak.h"
#import "NotificationPacket.h"
#import <dlfcn.h>
#import <mach-o/loader.h>
#if __has_feature(ptrauth_calls)
#import <ptrauth.h>
#define TGE_IMPORT(raw, type) ((type)ptrauth_sign_unauthenticated((raw), ptrauth_key_function_pointer, 0))
#define TGE_EXPORT(raw) ptrauth_strip((void *)(raw), ptrauth_key_function_pointer)
#else
#define TGE_IMPORT(raw, type) ((type)(raw))
#define TGE_EXPORT(raw) ((void *)(raw))
#endif

typedef uint64_t (*TGEExtensionSessionCreate)(void *, const void *);
typedef void (*TGEExtensionSessionDestroy)(void *, uint64_t);
typedef void (*TGEExtensionSend)(void *, uint64_t, const TGERustRequest *);
typedef void (*TGEExtensionCancel)(void *, uint64_t, uint64_t);
typedef void (*TGEExtensionFree)(void *);
typedef void *(*TGEExtensionUsage)(void *, void *, void *);
typedef void *(*TGEExtensionAuth)(void *, void *, NSInteger, NSInteger);
@interface TGEExtensionRustSession : NSObject
@property NSString *account;
@property NSMutableDictionary<NSNumber *, NSData *> *requests;
@end
@implementation TGEExtensionRustSession
- (id)init { if ((self = [super init])) _requests = [NSMutableDictionary new]; return self; }
@end
@interface TGEExtensionRustEngine : NSObject
@property void *context;
@property TGERustEventCallback callback;
@property TGERustBufferData data;
@property TGERustBufferLength length;
@property NSMutableDictionary<NSNumber *, TGEExtensionRustSession *> *sessions;
@end
@implementation TGEExtensionRustEngine
- (id)init { if ((self = [super init])) _sessions = [NSMutableDictionary new]; return self; }
@end
static NSObject *lock;
static NSMutableDictionary *engines, *contexts, *buffers;
static NSUInteger pendingBytes;
static TGERustBufferData testData;
static TGERustBufferLength testLength;
static NSString *const scopeKey = @"TGExtra.Extension.Rust.session";
static void initialize(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; engines = [NSMutableDictionary new]; contexts = [NSMutableDictionary new]; buffers = [NSMutableDictionary new]; });
}
static NSValue *key(const void *p) { return [NSValue valueWithPointer:p]; }

static void discardRequest(TGEExtensionRustSession *session, NSNumber *identifier) {
    NSData *request = session.requests[identifier];
    pendingBytes -= request.length;
    [session.requests removeObjectForKey:identifier];
}

static BOOL accessors(void *original, TGERustBufferData *data, TGERustBufferLength *length) {
    if (testData && testLength) { *data = testData; *length = testLength; return YES; }
    Dl_info image;
    if (!dladdr(original, &image) || !image.dli_fbase) return NO;
    const struct mach_header_64 *header = image.dli_fbase;
    if (header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_ARM64 || header->sizeofcmds > 1024 * 1024) return NO;
    const uint8_t *command = (const uint8_t *)(header + 1), *end = command + header->sizeofcmds;
    NSData *uuid; uint64_t text = 0;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if ((size_t)(end - command) < sizeof(struct load_command)) return NO;
        const struct load_command *load = (const void *)command;
        if (load->cmdsize < sizeof(*load) || load->cmdsize > (size_t)(end - command)) return NO;
        if (load->cmd == LC_UUID && load->cmdsize == sizeof(struct uuid_command)) uuid = [NSData dataWithBytes:((const struct uuid_command *)load)->uuid length:16];
        if (load->cmd == LC_SEGMENT_64 && load->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *segment = (const void *)load;
            if (!strncmp(segment->segname, "__TEXT", 16) && segment->fileoff == 0) text = segment->filesize;
        }
        command += load->cmdsize;
    }
    NSString *path = [NSBundle.mainBundle pathForResource:@"TGExtraRustBridge" ofType:@"plist"];
    NSDictionary *config = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
    if ([config[@"ABI"] integerValue] != 5 || !uuid || ![config[@"UUID"] isEqual:uuid]) return NO;
    uint64_t a = [config[@"BufferData"] unsignedLongLongValue], b = [config[@"BufferLength"] unsignedLongLongValue];
    if (text < 12 || a < 32 || b < 32 || a > text - 12 || b > text - 12) return NO;
    *data = TGE_IMPORT((void *)((const uint8_t *)image.dli_fbase + a), TGERustBufferData);
    *length = TGE_IMPORT((void *)((const uint8_t *)image.dli_fbase + b), TGERustBufferLength);
    return YES;
}

static void receive(void *context, uint64_t handle, const TGERustEvent *event) {
    @autoreleasepool {
        TGEExtensionRustEngine *engine; TGEExtensionRustSession *session; NSData *request;
        @synchronized(lock) {
            engine = contexts[key(context)]; session = engine.sessions[@(handle)]; request = session.requests[@(event->requestId)];
            if (event->kind == 1 || event->kind == 2 || event->kind == 36) discardRequest(session, @(event->requestId));
        }
        if (event->payload && session.account && (event->kind == 14 || (event->kind == 1 && request))) {
            // Inspect length BEFORE asking for bytes or allocating an NSData copy.
            size_t length = engine.length(event->payload);
            if (length >= 4 && length <= 256 * 1024) {
                const uint8_t *bytes = engine.data(event->payload);
                if (bytes) {
                    NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:length freeWhenDone:NO];
                    int32_t function = 0;
                    if (request.length >= 4) [request getBytes:&function length:4];
                    NSData *patched = TGExtraProcessNotificationPacket(data, session.account, function, request);
                    if (![patched isEqual:data]) {
                        @synchronized(lock) {
                            // Buffer thunks retain replacements until the host frees each event.
                            NSUInteger total = 0;
                            for (NSData *value in buffers.allValues) total += value.length;
                            if (buffers.count < 16 && total + patched.length <= 2 * 1024 * 1024) buffers[key(event->payload)] = patched;
                        }
                    }
                }
            }
        }
        // Forward every event, including unsupported / unbound / oversized ones.
        engine.callback(context, handle, event);
    }
}

@implementation TGExtraRustBridge
+ (void *)engineCreate:(uint32_t)threads context:(void *)context event:(void *)event log:(void *)log original:(void *)raw {
    initialize(); TGERustCreate original = TGE_IMPORT(raw, TGERustCreate);
    TGERustBufferData data; TGERustBufferLength length;
    if (!event || !accessors(raw, &data, &length)) return original(threads, context, event, log);
    TGEExtensionRustEngine *state = [TGEExtensionRustEngine new];
    state.context = context; state.callback = TGE_IMPORT(event, TGERustEventCallback); state.data = data; state.length = length;
    BOOL bypass;
    @synchronized(lock) {
        bypass = contexts[key(context)] != nil || contexts.count >= 4;
        if (!bypass) contexts[key(context)] = state;
    }
    if (bypass) return original(threads, context, event, log);
    void *result = original(threads, context, TGE_EXPORT(receive), log);
    @synchronized(lock) { if (result) engines[key(result)] = state; else [contexts removeObjectForKey:key(context)]; }
    return result;
}
+ (void *)usageManager:(void *)receiver selector:(void *)selector info:(void *)info original:(void *)raw {
    NSThread.currentThread.threadDictionary[scopeKey] = info ? (__bridge id)info : @{};
    return TGE_IMPORT(raw, TGEExtensionUsage)(receiver, selector, info);
}
+ (void *)authInfo:(void *)receiver selector:(void *)selector datacenter:(NSInteger)dc authSelector:(NSInteger)auth original:(void *)raw {
    return TGE_IMPORT(raw, TGEExtensionAuth)(receiver, selector, dc, auth);
}
+ (uint64_t)sessionCreate:(void *)engine setup:(const void *)setup original:(void *)raw {
    id usage = NSThread.currentThread.threadDictionary[scopeKey];
    [NSThread.currentThread.threadDictionary removeObjectForKey:scopeKey];
    NSString *account;
    @try { account = TGExtraHistoryAccountForPath([usage valueForKey:@"filePath"]); } @catch (NSException *exception) {}
    uint64_t result = TGE_IMPORT(raw, TGEExtensionSessionCreate)(engine, setup);
    initialize();
    @synchronized(lock) {
        TGEExtensionRustEngine *owner = engines[key(engine)];
        if (result && owner && owner.sessions.count < 64) {
            TGEExtensionRustSession *state = [TGEExtensionRustSession new]; state.account = account; owner.sessions[@(result)] = state;
        }
    }
    return result;
}
+ (void)sessionDestroy:(void *)engine session:(uint64_t)session original:(void *)raw {
    initialize();
    @synchronized(lock) {
        TGEExtensionRustEngine *owner = engines[key(engine)];
        for (NSData *request in owner.sessions[@(session)].requests.allValues) pendingBytes -= request.length;
        [owner.sessions removeObjectForKey:@(session)];
    }
    TGE_IMPORT(raw, TGEExtensionSessionDestroy)(engine, session);
}
+ (void)send:(void *)engine session:(uint64_t)handle request:(const TGERustRequest *)request original:(void *)raw {
    initialize();
    if (request && request->body.data && request->body.length >= 4 && request->body.length <= 4096) {
        @synchronized(lock) {
            TGEExtensionRustSession *state = ((TGEExtensionRustEngine *)engines[key(engine)]).sessions[@(handle)];
            discardRequest(state, @(request->id));
            if (state.account && state.requests.count < 128 && pendingBytes + request->body.length <= 256 * 1024) {
                state.requests[@(request->id)] = [NSData dataWithBytes:request->body.data length:request->body.length];
                pendingBytes += request->body.length;
            }
        }
    }
    // Never rewrite, synthesize, queue read acknowledgements, retry or originate sends.
    TGE_IMPORT(raw, TGEExtensionSend)(engine, handle, request);
}
+ (void)cancel:(void *)engine session:(uint64_t)session request:(uint64_t)request original:(void *)raw {
    initialize(); @synchronized(lock) { discardRequest(((TGEExtensionRustEngine *)engines[key(engine)]).sessions[@(session)], @(request)); }
    TGE_IMPORT(raw, TGEExtensionCancel)(engine, session, request);
}
+ (const uint8_t *)bufferData:(const void *)buffer original:(void *)raw {
    initialize(); NSData *data; @synchronized(lock) { data = buffers[key(buffer)]; }
    return data ? data.bytes : TGE_IMPORT(raw, TGERustBufferData)(buffer);
}
+ (size_t)bufferLength:(const void *)buffer original:(void *)raw {
    initialize(); NSData *data; @synchronized(lock) { data = buffers[key(buffer)]; }
    return data ? data.length : TGE_IMPORT(raw, TGERustBufferLength)(buffer);
}
+ (void)bufferFree:(void *)buffer original:(void *)raw {
    initialize(); @synchronized(lock) { [buffers removeObjectForKey:key(buffer)]; }
    TGE_IMPORT(raw, TGEExtensionFree)(buffer);
}
#ifdef TGEXTRA_TESTING
+ (void)setBufferData:(TGERustBufferData)data length:(TGERustBufferLength)length { testData = data; testLength = length; }
+ (void)setCopyRequestID:(void *)next send:(void *)send cancel:(void *)cancel free:(void *)free {}
#endif
@end
#endif
