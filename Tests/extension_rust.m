#import <Foundation/Foundation.h>
#define TGExtraRustBridge TGExtraNotificationRustBridge
#import "../Sources/tgapi/RustBridge.h"
#import "../Sources/tgapi/Extensions/SharedContainer.h"
#import "../Sources/tgapi/Extensions/NotificationPacket.h"

NSData *TGExtraHostTLSchema(void) { return nil; }
static TGERustEventCallback callback;
static void *callbackContext;
static NSData *eventData;
static NSUInteger dataCalls, eventCalls, sends, frees, cancels;
static size_t reportedLength;
static BOOL expectModified;
static const uint8_t *bufferData(const void *buffer) { dataCalls++; return eventData.bytes; }
static size_t bufferLength(const void *buffer) { return reportedLength ?: eventData.length; }
static void freeBuffer(void *buffer) { frees++; }
static void *create(uint32_t threads, void *context, void *event, void *log) { callbackContext = context; callback = event; return (void *)0x1234; }
static uint64_t sessionCreate(void *engine, const void *setup) { return 7; }
static void sessionDestroy(void *engine, uint64_t session) {}
static void send(void *engine, uint64_t session, const TGERustRequest *request) { sends++; }
static void cancel(void *engine, uint64_t session, uint64_t request) { cancels++; }
static void *usage(void *receiver, void *selector, void *info) { return NULL; }
static void receive(void *context, uint64_t session, const TGERustEvent *event) {
    eventCalls++;
    if (!expectModified) return;
    const uint8_t *bytes = [TGExtraRustBridge bufferData:event->payload original:bufferData];
    size_t length = [TGExtraRustBridge bufferLength:event->payload original:bufferLength];
    NSCAssert(length == eventData.length && ((const uint32_t *)bytes)[3] == 123, @"Rust preserves IDs for exact Postbox scope filtering");
    [TGExtraRustBridge bufferFree:event->payload original:freeBuffer];
}
int main(int argc, char **argv) { @autoreleasepool {
    TGExtraSetSharedContainerForTesting([NSURL fileURLWithPath:@(argv[1])]);
    TGExtraSetNotificationSchemaForTesting([NSData dataWithContentsOfFile:@(argv[2])]);
    TGExtraPublishExtensionSettings(@{@"TGExtraAntiRevoke": @YES}, nil);
    [TGExtraRustBridge setBufferData:bufferData length:bufferLength];
    void *engine = [TGExtraRustBridge engineCreate:1 context:(void *)0x5678 event:receive log:NULL original:create];
    NSDictionary *scope = @{@"filePath": @"/group/telegram-data/account-42/usage"};
    [TGExtraRustBridge usageManager:NULL selector:NULL info:(__bridge void *)scope original:usage];
    uint64_t session = [TGExtraRustBridge sessionCreate:engine setup:NULL original:sessionCreate];
    uint32_t values[] = {DELETE_SIGNATURE, 0x1cb5c415, 1, 123, 10, 1};
    eventData = [NSData dataWithBytes:values length:sizeof(values)];
    TGERustEvent event = {.kind = 14, .payload = (void *)0x1000};
    expectModified = YES; callback(callbackContext, session, &event);
    NSCAssert(frees == 1 && eventCalls == 1, @"forward update and free original Rust buffer exactly once");
    __block NSUInteger packets = 0;
    TGExtraDrainExtensionPackets(^BOOL(NSDictionary *entry) { packets++; NSCAssert([entry[@"account"] isEqual:@"account-42"], @"Rust account comes from own session usage"); return YES; });
    NSCAssert(packets == 0, @"Deletion history is captured with exact Postbox identities, not guessed from TL");
    uint32_t method = 1234;
    TGERustRequest request = {.id = 88, .body = {(const uint8_t *)&method, sizeof(method)}};
    [TGExtraRustBridge send:engine session:session request:&request original:send];
    NSCAssert(sends == 1, @"extension forwards exactly one host send");
    event.kind = 1; event.requestId = 88; callback(callbackContext, session, &event);
    NSCAssert(sends == 1 && frees == 2, @"RPC processing never originates ghost or recovery sends");
    expectModified = NO;
    NSUInteger previous = dataCalls;
    reportedLength = 100 * 1024 * 1024;
    event.kind = 14; callback(callbackContext, session, &event);
    NSCAssert(dataCalls == previous && eventCalls == 3, @"oversized Rust payload forwards without asking for bytes or copying data");
    reportedLength = 0;
    [TGExtraRustBridge cancel:engine session:session request:88 original:cancel];
    NSCAssert(cancels == 1 && sends == 1, @"host cancellation passes through");
    [TGExtraRustBridge sessionDestroy:engine session:session original:sessionDestroy];
    previous = dataCalls; callback(callbackContext, session, &event);
    NSCAssert(dataCalls == previous && eventCalls == 4, @"destroyed/unbound sessions pass events through without cross-account fallback");
    puts("PASS extension Rust ABI-5 account scoping, RPC/update interception, buffer lifecycle, 100 MiB bypass, cancellation and absence of synthetic sends");
} return 0; }
