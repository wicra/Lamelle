// Minimal MD5 with OpenSSL's interface: libslic3r only needs a checksum for 3MF files,
// which does not justify shipping all of libcrypto in a phone app.
#pragma once
#include <cstdint>
#include <cstddef>
#include <cstring>

#define MD5_DIGEST_LENGTH 16
struct MD5_CTX { uint32_t s[4]; uint64_t len; unsigned char buf[64]; };

namespace md5_detail {
inline uint32_t rol(uint32_t x, int c) { return (x << c) | (x >> (32 - c)); }
inline void block(MD5_CTX *c, const unsigned char *p)
{
    static const int R[64] = {7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
                              4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21};
    static const uint32_t K[64] = {
        0xd76aa478,0xe8c7b756,0x242070db,0xc1bdceee,0xf57c0faf,0x4787c62a,0xa8304613,0xfd469501,0x698098d8,0x8b44f7af,0xffff5bb1,0x895cd7be,0x6b901122,0xfd987193,0xa679438e,0x49b40821,
        0xf61e2562,0xc040b340,0x265e5a51,0xe9b6c7aa,0xd62f105d,0x02441453,0xd8a1e681,0xe7d3fbc8,0x21e1cde6,0xc33707d6,0xf4d50d87,0x455a14ed,0xa9e3e905,0xfcefa3f8,0x676f02d9,0x8d2a4c8a,
        0xfffa3942,0x8771f681,0x6d9d6122,0xfde5380c,0xa4beea44,0x4bdecfa9,0xf6bb4b60,0xbebfbc70,0x289b7ec6,0xeaa127fa,0xd4ef3085,0x04881d05,0xd9d4d039,0xe6db99e5,0x1fa27cf8,0xc4ac5665,
        0xf4292244,0x432aff97,0xab9423a7,0xfc93a039,0x655b59c3,0x8f0ccc92,0xffeff47d,0x85845dd1,0x6fa87e4f,0xfe2ce6e0,0xa3014314,0x4e0811a1,0xf7537e82,0xbd3af235,0x2ad7d2bb,0xeb86d391};
    uint32_t w[16];
    for (int i = 0; i < 16; ++i) w[i] = uint32_t(p[i*4]) | uint32_t(p[i*4+1]) << 8 | uint32_t(p[i*4+2]) << 16 | uint32_t(p[i*4+3]) << 24;
    uint32_t a = c->s[0], b = c->s[1], cc = c->s[2], d = c->s[3];
    for (int i = 0; i < 64; ++i) {
        uint32_t f; int g;
        if (i < 16)      { f = (b & cc) | (~b & d);  g = i; }
        else if (i < 32) { f = (d & b) | (~d & cc);  g = (5 * i + 1) & 15; }
        else if (i < 48) { f = b ^ cc ^ d;           g = (3 * i + 5) & 15; }
        else             { f = cc ^ (b | ~d);        g = (7 * i) & 15; }
        const uint32_t t = d; d = cc; cc = b;
        b = b + rol(a + f + K[i] + w[g], R[i]); a = t;
    }
    c->s[0] += a; c->s[1] += b; c->s[2] += cc; c->s[3] += d;
}
} // namespace md5_detail

inline int MD5_Init(MD5_CTX *c) { c->s[0] = 0x67452301; c->s[1] = 0xefcdab89; c->s[2] = 0x98badcfe; c->s[3] = 0x10325476; c->len = 0; return 1; }
inline int MD5_Update(MD5_CTX *c, const void *data, size_t n)
{
    auto *p = static_cast<const unsigned char *>(data);
    size_t have = size_t(c->len & 63);
    c->len += n;
    if (have) {
        const size_t take = n < 64 - have ? n : 64 - have;
        std::memcpy(c->buf + have, p, take); p += take; n -= take; have += take;
        if (have < 64) return 1;
        md5_detail::block(c, c->buf);
    }
    for (; n >= 64; p += 64, n -= 64) md5_detail::block(c, p);
    std::memcpy(c->buf, p, n);
    return 1;
}
inline int MD5_Final(unsigned char *out, MD5_CTX *c)
{
    const uint64_t bits = c->len * 8;
    const unsigned char one = 0x80, zero = 0;
    MD5_Update(c, &one, 1);
    while ((c->len & 63) != 56) MD5_Update(c, &zero, 1);
    unsigned char l[8];
    for (int i = 0; i < 8; ++i) l[i] = (unsigned char)(bits >> (8 * i));
    MD5_Update(c, l, 8);
    for (int i = 0; i < 16; ++i) out[i] = (unsigned char)(c->s[i / 4] >> (8 * (i % 4)));
    return 1;
}
