#if TGEXTRA_EXTENSION_TARGET
#import "../../tgapiC/include/Tweak.h"
#include <zlib.h>

// Host schema discovery uses this decompressor; unlike the app, stop at 16 MiB.
NSData *decompressGzip(const void *input, size_t length) {
    if (!input || length < 2 || length > UINT_MAX) return nil;
    z_stream stream = {0}; stream.next_in = (Bytef *)input; stream.avail_in = (uInt)length;
    if (inflateInit2(&stream, 47) != Z_OK) return nil;
    NSMutableData *output = [NSMutableData new];
    uint8_t bytes[16384]; int status;
    do {
        stream.next_out = bytes; stream.avail_out = sizeof(bytes);
        status = inflate(&stream, Z_NO_FLUSH);
        if (status != Z_OK && status != Z_STREAM_END) break;
        NSUInteger produced = sizeof(bytes) - stream.avail_out;
        if (output.length + produced > 16 * 1024 * 1024) { status = Z_MEM_ERROR; break; }
        [output appendBytes:bytes length:produced];
    } while (status != Z_STREAM_END);
    inflateEnd(&stream);
    return status == Z_STREAM_END ? output : nil;
}
#endif
