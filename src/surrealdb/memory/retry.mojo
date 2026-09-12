# Retry policy and idempotency-key derivation.
#
# Idempotent reads (`GET`) and the explicitly-marked writes (`/facts`,
# `/facts/batch`) retry on transient failures. Those writes carry an
# `Idempotency-Key` derived from method + path + body + a time bucket, so a
# retry that lands in the same bucket collapses onto the first attempt
# server-side (24h dedupe per the server contract).
#
# The key is `sha256(METHOD \0 path \0 body \0 bucket)` rendered as lowercase
# hex, matching the TypeScript reference SDK byte-for-byte.

from std.collections import List
from std.time import perf_counter_ns, sleep
from .._bytes import byte_str, bytes_str, byte_at, matches_at, find_bytes


struct RetryPolicy(Copyable, Movable):
    var max_attempts: Int
    var base_ms: Int
    var max_ms: Int
    var bucket_seconds: Int

    def __init__(
        out self,
        max_attempts: Int = 3,
        base_ms: Int = 250,
        max_ms: Int = 4000,
        bucket_seconds: Int = 30,
    ):
        self.max_attempts = max_attempts
        self.base_ms = base_ms
        self.max_ms = max_ms
        self.bucket_seconds = bucket_seconds


def is_retryable_status(status: Int) -> Bool:
    return (
        status == 408
        or status == 429
        or status == 500
        or status == 502
        or status == 503
        or status == 504
    )


def _now_seconds() -> Int:
    return Int(perf_counter_ns() // 1_000_000_000)


def backoff_ms(attempt: Int, policy: RetryPolicy) -> Int:
    """Capped exponential backoff: `min(max_ms, base_ms * 2^(attempt-1))`."""
    var shift = attempt - 1
    if shift < 0:
        shift = 0
    var span = policy.base_ms
    for _ in range(shift):
        span *= 2
        if span >= policy.max_ms:
            return policy.max_ms
    if span > policy.max_ms:
        return policy.max_ms
    return span


def sleep_ms(ms: Int):
    if ms > 0:
        sleep(Float64(ms) / 1000.0)


def idempotency_key(
    method: String, path: String, body: String, bucket_seconds: Int = 30
) -> String:
    var bucket = _now_seconds() // bucket_seconds
    var buf = List[UInt8]()
    for b in method.upper().as_bytes():
        buf.append(b)
    buf.append(0)
    for b in path.as_bytes():
        buf.append(b)
    buf.append(0)
    for b in body.as_bytes():
        buf.append(b)
    buf.append(0)
    for b in String(bucket).as_bytes():
        buf.append(b)
    return sha256_hex(buf)


# --------------------------------------------------------------------------- #
# SHA-256 (FIPS 180-4), pure Mojo                                              #
# --------------------------------------------------------------------------- #


def _rotr(x: UInt32, n: UInt32) -> UInt32:
    return (x >> n) | (x << (UInt32(32) - n))


def _sha256_k() -> List[UInt32]:
    var k = List[UInt32](capacity=64)
    var raw: List[Int] = [
        0x428A2F98,
        0x71374491,
        0xB5C0FBCF,
        0xE9B5DBA5,
        0x3956C25B,
        0x59F111F1,
        0x923F82A4,
        0xAB1C5ED5,
        0xD807AA98,
        0x12835B01,
        0x243185BE,
        0x550C7DC3,
        0x72BE5D74,
        0x80DEB1FE,
        0x9BDC06A7,
        0xC19BF174,
        0xE49B69C1,
        0xEFBE4786,
        0x0FC19DC6,
        0x240CA1CC,
        0x2DE92C6F,
        0x4A7484AA,
        0x5CB0A9DC,
        0x76F988DA,
        0x983E5152,
        0xA831C66D,
        0xB00327C8,
        0xBF597FC7,
        0xC6E00BF3,
        0xD5A79147,
        0x06CA6351,
        0x14292967,
        0x27B70A85,
        0x2E1B2138,
        0x4D2C6DFC,
        0x53380D13,
        0x650A7354,
        0x766A0ABB,
        0x81C2C92E,
        0x92722C85,
        0xA2BFE8A1,
        0xA81A664B,
        0xC24B8B70,
        0xC76C51A3,
        0xD192E819,
        0xD6990624,
        0xF40E3585,
        0x106AA070,
        0x19A4C116,
        0x1E376C08,
        0x2748774C,
        0x34B0BCB5,
        0x391C0CB3,
        0x4ED8AA4A,
        0x5B9CCA4F,
        0x682E6FF3,
        0x748F82EE,
        0x78A5636F,
        0x84C87814,
        0x8CC70208,
        0x90BEFFFA,
        0xA4506CEB,
        0xBEF9A3F7,
        0xC67178F2,
    ]
    for i in range(len(raw)):
        k.append(UInt32(raw[i]))
    return k^


def sha256_hex(message: List[UInt8]) -> String:
    var kc = _sha256_k()
    var h0 = UInt32(0x6A09E667)
    var h1 = UInt32(0xBB67AE85)
    var h2 = UInt32(0x3C6EF372)
    var h3 = UInt32(0xA54FF53A)
    var h4 = UInt32(0x510E527F)
    var h5 = UInt32(0x9B05688C)
    var h6 = UInt32(0x1F83D9AB)
    var h7 = UInt32(0x5BE0CD19)

    # Pad: append 0x80, then zeros, then the 64-bit big-endian bit length.
    var msg = message.copy()
    var bit_len = UInt64(len(message)) * 8
    msg.append(0x80)
    while len(msg) % 64 != 56:
        msg.append(0)
    for i in range(8):
        var shift = UInt64(56 - i * 8)
        msg.append(UInt8((bit_len >> shift) & 0xFF))

    var w = List[UInt32](capacity=64)
    for _ in range(64):
        w.append(0)
    var block = 0
    while block < len(msg):
        for t in range(16):
            var j = block + t * 4
            w[t] = (
                (UInt32(msg[j]) << 24)
                | (UInt32(msg[j + 1]) << 16)
                | (UInt32(msg[j + 2]) << 8)
                | UInt32(msg[j + 3])
            )
        for t in range(16, 64):
            var s0 = (
                _rotr(w[t - 15], 7) ^ _rotr(w[t - 15], 18) ^ (w[t - 15] >> 3)
            )
            var s1 = (
                _rotr(w[t - 2], 17) ^ _rotr(w[t - 2], 19) ^ (w[t - 2] >> 10)
            )
            w[t] = w[t - 16] + s0 + w[t - 7] + s1

        var a = h0
        var b = h1
        var c = h2
        var d = h3
        var e = h4
        var f = h5
        var g = h6
        var h = h7

        for t in range(64):
            var big_s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25)
            var ch = (e & f) ^ (~e & g)
            var temp1 = h + big_s1 + ch + kc[t] + w[t]
            var big_s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22)
            var maj = (a & b) ^ (a & c) ^ (b & c)
            var temp2 = big_s0 + maj
            h = g
            g = f
            f = e
            e = d + temp1
            d = c
            c = b
            b = a
            a = temp1 + temp2

        h0 += a
        h1 += b
        h2 += c
        h3 += d
        h4 += e
        h5 += f
        h6 += g
        h7 += h
        block += 64

    return (
        _hex8(h0)
        + _hex8(h1)
        + _hex8(h2)
        + _hex8(h3)
        + _hex8(h4)
        + _hex8(h5)
        + _hex8(h6)
        + _hex8(h7)
    )


def _hex8(x: UInt32) -> String:
    comptime digits = "0123456789abcdef"
    var out = String("")
    for i in range(8):
        var shift = UInt32((7 - i) * 4)
        var nibble = Int((x >> shift) & 0xF)
        out += byte_str(digits, nibble, nibble + 1)
    return out^
