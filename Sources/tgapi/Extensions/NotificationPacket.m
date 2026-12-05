#import "NotificationPacket.h"
#import "SharedContainer.h"
#import "../../tgapiC/include/Tweak.h"
#include <zlib.h>

// A streaming schema walker: no decoded message graph or SQLite connection.
static uint32_t u32(const void *p) { uint32_t v; memcpy(&v, p, 4); return CFSwapInt32LittleToHost(v); }
static uint16_t u16(const void *p) { uint16_t v; memcpy(&v, p, 2); return CFSwapInt16LittleToHost(v); }
static const NSUInteger maxPacket = 256 * 1024;
#ifdef TGEXTRA_EXTENSION_TESTING
static NSData *testSchema;
void TGExtraSetNotificationSchemaForTesting(NSData *schema) { testSchema = schema; }
#endif
static NSData *schemaData(void) {
#ifdef TGEXTRA_EXTENSION_TESTING
    if (testSchema) return testSchema;
#endif
    return TGExtraHostTLSchema();
}

typedef struct { int32_t id; int64_t peer; int flags; } MessageTimer;
typedef struct {
    const uint8_t *schema, *bytes;
    NSUInteger schemaLength, length, offset, nodes;
    uint32_t constructors, constructorCount, fields, fieldCount, pool, poolLength;
    BOOL keepDeleted, keepEdits, keepTTL, keepMedia, interesting;
    NSDictionary *settings;
    MessageTimer *currentMessage;
    BOOL capturePeer;
    NSMutableArray<NSDictionary *> *timers;
    NSMutableArray<NSDictionary *> *patches;
} Walker;

static BOOL table(NSUInteger length, uint32_t start, uint32_t count, uint32_t size) {
    return start >= 72 && start <= length && count <= (length - start) / size;
}
static const char *nameAt(Walker *w, uint32_t index) {
    if (index >= w->poolLength) return NULL;
    const char *name = (const char *)w->schema + w->pool + index;
    return memchr(name, 0, w->poolLength - index) ? name : NULL;
}
static BOOL named(const char *name, const char *value) { return name && !strcmp(name, value); }
static const uint8_t *constructor(Walker *w, uint32_t signature) {
    uint32_t lo = 0, hi = w->constructorCount;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        const uint8_t *p = w->schema + w->constructors + mid * 28;
        uint32_t value = u32(p + 4);
        if (value == signature) return p;
        if (value < signature) lo = mid + 1; else hi = mid;
    }
    return NULL;
}
static BOOL skip(Walker *w, NSUInteger length) {
    if (length > w->length - w->offset) return NO;
    w->offset += length; return YES;
}
static BOOL read32(Walker *w, uint32_t *value) {
    if (w->length - w->offset < 4) return NO;
    *value = u32(w->bytes + w->offset); w->offset += 4; return YES;
}
static BOOL object(Walker *w, const uint8_t *bare, uint16_t expected, NSUInteger depth);
static BOOL value(Walker *w, uint8_t kind, const uint8_t *field, NSUInteger depth) {
    switch (kind) {
        case 0: return skip(w, 4);
        case 1: case 3: return skip(w, 8);
        case 2: return skip(w, 32);
        case 4: case 5: {
            if (w->offset == w->length) return NO;
            uint32_t size = w->bytes[w->offset++], header = 1;
            if (size == 254) {
                if (w->length - w->offset < 3) return NO;
                size = w->bytes[w->offset] | w->bytes[w->offset + 1] << 8 | w->bytes[w->offset + 2] << 16;
                w->offset += 3; header = 4;
            } else if (size == 255) return NO;
            return skip(w, size + ((4 - (size + header) % 4) % 4));
        }
        case 6: {
            const uint8_t *bare = NULL;
            if (field[8]) {
                // Bare fields identify a type-local case index, not a global index.
                for (uint32_t i = 0; i < w->constructorCount; i++) {
                    const uint8_t *p = w->schema + w->constructors + i * 28;
                    if (u16(p + 8) == u16(field + 12) && u16(p + 10) == u16(field + 14)) { bare = p; break; }
                }
                if (!bare) return NO;
            }
            return object(w, bare, u16(field + 12), depth + 1);
        }
        default: return NO;
    }
}
static BOOL object(Walker *w, const uint8_t *bare, uint16_t expected, NSUInteger depth) {
    if (depth > 48 || ++w->nodes > 20000) return NO;
    uint32_t signature;
    const uint8_t *info = bare;
    if (!info) { if (!read32(w, &signature)) return NO; info = constructor(w, signature); }
    if (!info || (expected != UINT16_MAX && expected != u16(info + 8))) return NO;
    uint32_t first = u32(info + 12), count = u16(info + 16);
    if (first > w->fieldCount || count > w->fieldCount - first || count > 256) return NO;
    const char *name = nameAt(w, u32(info));
    if (!name) return NO;
    BOOL message = named(name, "message") || named(name, "messageService");
    MessageTimer timer = {0}, *previousMessage = w->currentMessage;
    if (message) w->currentMessage = &timer;
    // Deletions are filtered at the Postbox boundary, where the exact account,
    // peer namespace, channel kind and original message are available. Never
    // merge scopes or guess a private chat from a peer-less update.
    if (message || named(name, "updateEditMessage") || named(name, "updateEditChannelMessage")) w->interesting = YES;
    uint32_t flags[256] = {0};
    NSUInteger starts[256] = {0};
    for (uint32_t i = 0; i < count; i++) {
        const uint8_t *field = w->schema + w->fields + (first + i) * 20;
        const char *fieldName = nameAt(w, u32(field));
        int flagIndex = (int8_t)field[9];
        if (!fieldName || field[4] > 7 || field[5] > 6 || field[10] > 31 || flagIndex < -1 || flagIndex >= (int)i) return NO;
        if (flagIndex >= 0 && !(flags[flagIndex] & (1u << field[10]))) continue;
        starts[i] = w->offset;
        if (field[4] == 7) {
            uint32_t n, magic;
            if (field[7] && (!read32(w, &magic) || magic != 0x1cb5c415)) return NO;
            if (!read32(w, &n) || n > (w->length - w->offset) / 4 || n > 20000) return NO;
            for (uint32_t j = 0; j < n; j++) if (!value(w, field[5], field, depth)) return NO;
        } else {
            BOOL previousPeer = w->capturePeer;
            w->capturePeer = message && named(fieldName, "peerId");
            if (!value(w, field[4], field, depth)) return NO;
            w->capturePeer = previousPeer;
        }
        if (field[4] == 0) flags[i] = u32(w->bytes + starts[i]);
        if (message && named(fieldName, "id") && field[4] == 0) timer.id = (int32_t)flags[i];
        if (w->capturePeer && w->currentMessage && field[4] == 1) {
            uint64_t raw; memcpy(&raw, w->bytes + starts[i], 8);
            int64_t peer = (int64_t)CFSwapInt64LittleToHost(raw);
            if (peer > 0) {
                if (named(name, "peerUser")) w->currentMessage->peer = peer;
                if (named(name, "peerChat") && peer < 1000000000000LL) w->currentMessage->peer = -peer;
                if (named(name, "peerChannel") && peer <= INT64_MAX - 1000000000000LL) w->currentMessage->peer = -1000000000000LL - peer;
            }
        }
        BOOL removeTTL = (message && w->keepTTL && named(fieldName, "ttlPeriod")) ||
            (w->keepMedia && (named(name, "messageMediaPhoto") || named(name, "messageMediaDocument")) && named(fieldName, "ttlSeconds"));
        if (removeTTL && field[4] == 0 && flagIndex >= 0) {
            if (w->currentMessage) w->currentMessage->flags |= message ? 1 : 2;
            [w->patches addObject:@{@"start": @(starts[i]), @"length": @4,
                @"flags": @(starts[flagIndex]), @"bit": @(field[10])}];
        }
    }
    if (message) {
        if (timer.flags && timer.id > 0 && timer.peer) [w->timers addObject:@{@"id": @(timer.id), @"peer": @(timer.peer), @"flags": @(timer.flags)}];
        w->currentMessage = previousMessage;
    }
    return YES;
}

static NSData *inflatePacket(NSData *data) {
    if (data.length < 8) return nil;
    const uint8_t *bytes = data.bytes;
    NSUInteger offset = 4, length = bytes[offset++];
    if (length == 254) {
        if (data.length < 8) return nil;
        length = bytes[offset] | bytes[offset + 1] << 8 | bytes[offset + 2] << 16; offset += 3;
    } else if (length == 255) return nil;
    if (length > data.length - offset) return nil;
    if (offset + length + ((4 - (offset + length) % 4) % 4) != data.length) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:maxPacket];
    z_stream stream = {0}; stream.next_in = (Bytef *)bytes + offset; stream.avail_in = (uInt)length;
    stream.next_out = out.mutableBytes; stream.avail_out = (uInt)maxPacket;
    if (inflateInit2(&stream, 47) != Z_OK) return nil;
    int status = inflate(&stream, Z_FINISH);
    NSUInteger produced = stream.total_out;
    BOOL consumed = stream.total_in == length;
    inflateEnd(&stream);
    if (status != Z_STREAM_END || !consumed) return nil;
    out.length = produced; return out;
}

static NSData *process(NSData *data, NSString *account, int32_t function, NSData *request, NSUInteger depth) {
    if (depth > 8 || data.length < 4 || data.length > maxPacket || !account.length) return data;
    uint32_t signature = u32(data.bytes);
    if (signature == 0xf35c6d01) return data; // rpc_result is handled by the request response parser.
    if (signature == 0x3072cfa1) {
        NSData *inner = inflatePacket(data);
        if (!inner) return data;
        NSData *patched = process(inner, account, function, request, depth + 1);
        return [patched isEqual:inner] ? data : patched;
    }
    if (signature == 0x73f1f8dc) { // MTProto msg_container; lengths change when TTL fields disappear.
        if (data.length < 8) return data;
        uint32_t n = u32((const uint8_t *)data.bytes + 4);
        if (n > 64 || n > (data.length - 8) / 20) return data;
        // Validate the entire framing before queuing any child packet.
        NSUInteger check = 8;
        for (uint32_t i = 0; i < n; i++) {
            if (data.length - check < 16) return data;
            uint32_t size = u32((const uint8_t *)data.bytes + check + 12);
            if (size < 4 || size % 4 || size > data.length - check - 16) return data;
            check += 16 + size;
        }
        if (check != data.length) return data;
        NSUInteger offset = 8;
        NSMutableData *out = [NSMutableData dataWithBytes:data.bytes length:8];
        for (uint32_t i = 0; i < n; i++) {
            if (data.length - offset < 16) return data;
            uint32_t size = u32((const uint8_t *)data.bytes + offset + 12);
            if (size < 4 || size % 4 || size > data.length - offset - 16) return data;
            NSData *body = [data subdataWithRange:NSMakeRange(offset + 16, size)];
            NSData *patched = process(body, account, function, request, depth + 1);
            [out appendBytes:(const uint8_t *)data.bytes + offset length:12];
            uint32_t newSize = CFSwapInt32HostToLittle((uint32_t)patched.length);
            [out appendBytes:&newSize length:4]; [out appendData:patched]; offset += 16 + size;
        }
        return offset == data.length ? out : data;
    }
    NSDictionary *snapshot = TGExtraExtensionSnapshot(), *settings = snapshot[@"settings"];
    if (!snapshot) return data;
    NSData *schema = schemaData();
    if (schema.length < 72 || schema.length > 16 * 1024 * 1024) return data;
    const uint8_t *s = schema.bytes;
    if (u32(s) != 0x31534c54 || u32(s + 4) != 3 || u32(s + 16) != schema.length ||
        !table(schema.length, u32(s + 40), u32(s + 44), 1) ||
        !table(schema.length, u32(s + 56), u32(s + 24), 28) ||
        !table(schema.length, u32(s + 60), u32(s + 32), 20)) return data;
    Walker w = {.schema = s, .schemaLength = schema.length, .bytes = data.bytes, .length = data.length,
        .constructors = u32(s + 56), .constructorCount = u32(s + 24), .fields = u32(s + 60), .fieldCount = u32(s + 32),
        .pool = u32(s + 40), .poolLength = u32(s + 44), .keepDeleted = [settings[@"TGExtraAntiRevoke"] boolValue],
        .keepEdits = [settings[@"TGExtraAntiEdit"] boolValue], .keepTTL = [settings[@"TGExtraAntiAutoDelete"] boolValue],
        .keepMedia = [settings[@"TGExtraAntiSelfDestruct"] boolValue], .settings = settings, .patches = [NSMutableArray new], .timers = [NSMutableArray new]};
    if (!object(&w, NULL, UINT16_MAX, 0) || w.offset != data.length) return data;
    BOOL observe = w.interesting && (w.keepEdits || w.keepDeleted);
    if (!observe && !w.patches.count) return data;
    if (!w.patches.count) {
        TGExtraEnqueueExtensionPacket(data, account, function, request, snapshot);
        return data;
    }
    // The durable original and renewable timer receipt share the protected lane.
    if (!TGExtraEnqueueProtectedExtensionPacket(data, account, function, request, snapshot, w.timers)) return data;
    NSMutableData *out = data.mutableCopy;
    for (NSDictionary *patch in w.patches) if (patch[@"flags"]) {
        NSUInteger start = [patch[@"flags"] unsignedIntegerValue];
        uint32_t flags = CFSwapInt32HostToLittle(u32((const uint8_t *)out.bytes + start) & ~(1u << [patch[@"bit"] unsignedIntValue]));
        [out replaceBytesInRange:NSMakeRange(start, 4) withBytes:&flags];
    }
    NSArray *patches = [w.patches sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"start"] compare:a[@"start"]];
    }];
    for (NSDictionary *patch in patches) {
        NSRange range = NSMakeRange([patch[@"start"] unsignedIntegerValue], [patch[@"length"] unsignedIntegerValue]);
        if ([patch[@"zero"] boolValue]) memset((uint8_t *)out.mutableBytes + range.location, 0, range.length);
        else [out replaceBytesInRange:range withBytes:NULL length:0];
    }
    return out;
}

NSData *TGExtraProcessNotificationPacket(NSData *data, NSString *account, int32_t function, NSData *request) {
    @autoreleasepool { return process(data, account, function, request, 0); }
}
