# Helpers for the WebSocket handshake (RFC 6455 section 4): SHA-1 and
# base64 for Sec-WebSocket-Accept. SHA-1 is used only because the RFC
# requires it here.

from std.collections import List


fn _rotl(x: UInt32, n: UInt32) -> UInt32:
    return (x << n) | (x >> (32 - n))


fn sha1(data: Span[UInt8]) -> List[UInt8]:
    """The 20-byte SHA-1 digest of `data`."""
    var h0: UInt32 = 0x67452301
    var h1: UInt32 = 0xEFCDAB89
    var h2: UInt32 = 0x98BADCFE
    var h3: UInt32 = 0x10325476
    var h4: UInt32 = 0xC3D2E1F0

    var msg = List[UInt8](capacity=len(data) + 72)
    for b in data:
        msg.append(b)
    var bit_len = UInt64(len(data)) * 8
    msg.append(0x80)
    while len(msg) % 64 != 56:
        msg.append(0)
    for shift in range(56, -1, -8):
        msg.append(UInt8((bit_len >> UInt64(shift)) & 0xFF))

    var w = List[UInt32](length=80, fill=0)
    for chunk in range(0, len(msg), 64):
        for i in range(16):
            var j = chunk + 4 * i
            w[i] = (
                (UInt32(msg[j]) << 24)
                | (UInt32(msg[j + 1]) << 16)
                | (UInt32(msg[j + 2]) << 8)
                | UInt32(msg[j + 3])
            )
        for i in range(16, 80):
            w[i] = _rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1)

        var a = h0
        var b = h1
        var c = h2
        var d = h3
        var e = h4
        for i in range(80):
            var f: UInt32
            var k: UInt32
            if i < 20:
                f = (b & c) | ((~b) & d)
                k = 0x5A827999
            elif i < 40:
                f = b ^ c ^ d
                k = 0x6ED9EBA1
            elif i < 60:
                f = (b & c) | (b & d) | (c & d)
                k = 0x8F1BBCDC
            else:
                f = b ^ c ^ d
                k = 0xCA62C1D6
            var temp = _rotl(a, 5) + f + e + k + w[i]
            e = d
            d = c
            c = _rotl(b, 30)
            b = a
            a = temp
        h0 += a
        h1 += b
        h2 += c
        h3 += d
        h4 += e

    var out = List[UInt8](capacity=20)
    for h in [h0, h1, h2, h3, h4]:
        out.append(UInt8((h >> 24) & 0xFF))
        out.append(UInt8((h >> 16) & 0xFF))
        out.append(UInt8((h >> 8) & 0xFF))
        out.append(UInt8(h & 0xFF))
    return out^


fn base64_encode(data: Span[UInt8]) -> String:
    comptime ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    var table = ALPHABET.as_bytes()
    var out = List[UInt8](capacity=(len(data) + 2) // 3 * 4)
    var i = 0
    while i + 2 < len(data):
        var n = (Int(data[i]) << 16) | (Int(data[i + 1]) << 8) | Int(data[i + 2])
        out.append(table[(n >> 18) & 63])
        out.append(table[(n >> 12) & 63])
        out.append(table[(n >> 6) & 63])
        out.append(table[n & 63])
        i += 3
    var rem = len(data) - i
    if rem == 1:
        var n = Int(data[i]) << 16
        out.append(table[(n >> 18) & 63])
        out.append(table[(n >> 12) & 63])
        out.append(UInt8(0x3D))
        out.append(UInt8(0x3D))
    elif rem == 2:
        var n = (Int(data[i]) << 16) | (Int(data[i + 1]) << 8)
        out.append(table[(n >> 18) & 63])
        out.append(table[(n >> 12) & 63])
        out.append(table[(n >> 6) & 63])
        out.append(UInt8(0x3D))
    return String(unsafe_from_utf8=Span(out))


comptime WEBSOCKET_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


fn websocket_accept(key: String) -> String:
    """The Sec-WebSocket-Accept value a server must return for `key`."""
    var input = key + WEBSOCKET_GUID
    return base64_encode(Span(sha1(input.as_bytes())))
