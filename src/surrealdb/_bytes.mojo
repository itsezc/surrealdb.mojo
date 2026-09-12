# Byte-level primitives for the wire parsers.
#
# The RPC, HTTP, WebSocket and SSE parsers all scan payloads that are *not*
# guaranteed to be valid UTF-8: CBOR frames are binary, and even a JSON body
# can be sliced mid-codepoint while walking it byte by byte. Mojo 1.0 makes
# that a hard error -- `byte_str(s, a, b)` builds a `StringSpan` and asserts that
# both ends land on a codepoint boundary.
#
# So payload scanning goes through these helpers instead: they copy raw bytes
# and only materialise a `String` at the end, via the unchecked constructor.

from std.collections import List, Optional


def byte_str(s: String, start: Int, stop: Int) -> String:
    """The bytes of `s` in `[start, stop)` as a String, without the
    codepoint-boundary check that `s[byte=start:stop]` imposes."""
    var lo = max(0, start)
    var hi = min(s.byte_length(), stop)
    if hi <= lo:
        return ""
    var src = s.as_bytes()
    var out = List[UInt8](capacity=hi - lo)
    for i in range(lo, hi):
        out.append(src[i])
    return String(unsafe_from_utf8=Span(out))


def bytes_str(b: List[UInt8], start: Int, stop: Int) -> String:
    """Same, over a raw byte buffer."""
    var lo = max(0, start)
    var hi = min(len(b), stop)
    if hi <= lo:
        return ""
    var out = List[UInt8](capacity=hi - lo)
    for i in range(lo, hi):
        out.append(b[i])
    return String(unsafe_from_utf8=Span(out))


def byte_at(s: String, i: Int) -> Int:
    """Byte at `i`, or -1 when out of range."""
    if i < 0 or i >= s.byte_length():
        return -1
    return Int(s.as_bytes()[i])


def matches_at(s: String, i: Int, literal: StaticString) -> Bool:
    """Whether the bytes of `s` at `i` equal `literal`. Replaces the
    `byte_str(s, i, i + n) == "..."` comparisons the parsers used to do."""
    var n = literal.byte_length()
    if i < 0 or i + n > s.byte_length():
        return False
    var hay = s.as_bytes()
    var needle = literal.as_bytes()
    for k in range(n):
        if hay[i + k] != needle[k]:
            return False
    return True


def find_bytes(b: List[UInt8], literal: StaticString, start: Int = 0) -> Int:
    """Index of the first occurrence of `literal` in `b` at or after `start`,
    or -1. Byte-exact, so it is safe on binary payloads."""
    var n = literal.byte_length()
    if n == 0:
        return max(0, start)
    var needle = literal.as_bytes()
    var limit = len(b) - n
    for i in range(max(0, start), limit + 1):
        var hit = True
        for k in range(n):
            if b[i + k] != needle[k]:
                hit = False
                break
        if hit:
            return i
    return -1
