#include <zlib.h>

static inline unsigned unpack(const void *source, unsigned size, void *out, unsigned capacity) {
    z_stream stream = {0};
    stream.next_in = (Bytef *)source;
    stream.avail_in = size;
    stream.next_out = out;
    stream.avail_out = capacity;
    if (inflateInit2(&stream, 16 + MAX_WBITS) != Z_OK) return 0;
    int result = inflate(&stream, Z_FINISH);
    inflateEnd(&stream);
    return result == Z_STREAM_END && stream.avail_in == 0 ? (unsigned)stream.total_out : 0;
}
