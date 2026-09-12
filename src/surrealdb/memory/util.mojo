# URL helpers shared by the client and the namespaces.
#
# `quote_component` percent-encodes a path segment or query value the same way
# Python's `urllib.parse.quote(value, safe="")` does: every byte that is not in
# the RFC 3986 unreserved set is escaped. `QueryString` assembles a query
# string from optional parameters, dropping the ones left unset, so a namespace
# method reads as a list of `add` calls rather than manual string juggling.

from std.collections import List, Optional
from .._bytes import byte_str, bytes_str, byte_at, matches_at, find_bytes


def _is_unreserved(b: UInt8) -> Bool:
    # A-Z a-z 0-9 - _ . ~
    return (
        (b >= 0x41 and b <= 0x5A)
        or (b >= 0x61 and b <= 0x7A)
        or (b >= 0x30 and b <= 0x39)
        or b == 0x2D
        or b == 0x5F
        or b == 0x2E
        or b == 0x7E
    )


def _hex_digit(n: Int) -> String:
    comptime digits = "0123456789ABCDEF"
    return (byte_str(digits, n, n + 1))


def quote_component(s: String) -> String:
    """Percent-encode every byte outside the RFC 3986 unreserved set."""
    var out = String("")
    for b in s.as_bytes():
        if _is_unreserved(b):
            out += chr(Int(b))
        else:
            out += "%" + _hex_digit(Int(b) >> 4) + _hex_digit(Int(b) & 0xF)
    return out^


struct QueryString(Copyable, Movable):
    var _buf: String
    var _count: Int

    def __init__(out self):
        self._buf = String("")
        self._count = 0

    def _sep(mut self):
        if self._count == 0:
            self._buf += "?"
        else:
            self._buf += "&"
        self._count += 1

    def add_str(mut self, name: String, value: Optional[String]):
        if value:
            self._sep()
            self._buf += name + "=" + quote_component(value.value())

    def add_int(mut self, name: String, value: Optional[Int]):
        if value:
            self._sep()
            self._buf += name + "=" + quote_component(String(value.value()))

    def finish(self) -> String:
        return self._buf


def body_or_none(body: String) -> Optional[String]:
    """Mirror the reference SDK's `payload or None`: an empty object means "no
    body" for the optional-payload endpoints (consolidate, elaborate, keys,
    fsck, scope-forget, session-create)."""
    if body == "{}":
        return None
    return Optional(body)
