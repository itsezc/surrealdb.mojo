# RFC 6455 frame codec. I/O lives elsewhere so this stays unit-testable.
# Scope: single FIN frames; opcodes binary/close/ping/pong. Client frames
# are always masked, server frames usually aren't but we parse the bit
# anyway.

from std.collections import List

from ._crypto import websocket_accept


comptime OPCODE_CONTINUATION: UInt8 = 0x0
comptime OPCODE_TEXT: UInt8 = 0x1
comptime OPCODE_BINARY: UInt8 = 0x2
comptime OPCODE_CLOSE: UInt8 = 0x8
comptime OPCODE_PING: UInt8 = 0x9
comptime OPCODE_PONG: UInt8 = 0xA


def build_client_frame(opcode: UInt8, payload: List[UInt8], mask: List[UInt8]) -> List[UInt8]:
    """A masked client frame. RFC 6455 section 5.3 requires `mask` to be 4
    fresh, unpredictable bytes for every frame."""
    if len(mask) != 4:
        raise Error("websocket mask must be 4 bytes")
    var frame = List[UInt8](capacity=len(payload) + 14)
    frame.append(UInt8(0x80) | (opcode & UInt8(0x0F)))

    var n = len(payload)
    if n < 126:
        frame.append(UInt8(0x80) | UInt8(n))
    elif n <= 0xFFFF:
        frame.append(UInt8(0x80 | 126))
        frame.append(UInt8((n >> 8) & 0xFF))
        frame.append(UInt8(n & 0xFF))
    else:
        frame.append(UInt8(0x80 | 127))
        for shift in range(56, -1, -8):
            frame.append(UInt8((n >> shift) & 0xFF))

    for i in range(4):
        frame.append(mask[i])

    for i in range(n):
        frame.append(payload[i] ^ mask[i % 4])

    return frame^


struct ParsedFrame(Copyable, Movable):
    var opcode: UInt8
    var payload: List[UInt8]
    var bytes_consumed: Int

    def __init__(out self, opcode: UInt8, var payload: List[UInt8], bytes_consumed: Int):
        self.opcode = opcode
        self.payload = payload^
        self.bytes_consumed = bytes_consumed


def try_parse_frame(buf: List[UInt8]) -> Optional[ParsedFrame]:
    """Returns None if `buf` doesn't yet hold a full frame; caller drains
    `bytes_consumed` on success."""
    if len(buf) < 2:
        return None

    var b0 = buf[0]
    var b1 = buf[1]
    var opcode = b0 & UInt8(0x0F)
    var masked = (b1 & UInt8(0x80)) != UInt8(0)
    var payload_len = Int(b1 & UInt8(0x7F))
    var offset = 2

    if payload_len == 126:
        if len(buf) < offset + 2:
            return None
        payload_len = (Int(buf[offset]) << 8) | Int(buf[offset + 1])
        offset += 2
    elif payload_len == 127:
        if len(buf) < offset + 8:
            return None
        payload_len = 0
        for i in range(8):
            payload_len = (payload_len << 8) | Int(buf[offset + i])
        offset += 8

    var mask = List[UInt8](capacity=4)
    if masked:
        if len(buf) < offset + 4:
            return None
        for i in range(4):
            mask.append(buf[offset + i])
        offset += 4

    if len(buf) < offset + payload_len:
        return None

    var payload = List[UInt8](capacity=payload_len)
    for i in range(payload_len):
        var byte = buf[offset + i]
        if masked:
            byte = byte ^ mask[i % 4]
        payload.append(byte)

    return Optional(ParsedFrame(opcode, payload^, offset + payload_len))


def check_handshake_response(head: String, key: String, offered: String) -> String:
    """Validates the server's reply to an upgrade request sent with
    `Sec-WebSocket-Key: key` and `Sec-WebSocket-Protocol: offered` (RFC 6455
    section 4.1). `head` is the status line and headers. Raises unless the
    status is 101, the upgrade headers are present, Sec-WebSocket-Accept
    matches the key, and any subprotocol is one of those offered. Returns
    the chosen subprotocol, or "" if the server named none."""
    var lines = head.split("\r\n")
    if len(lines) == 0:
        raise Error("websocket handshake: empty response")
    var status = String(lines[0])
    var parts = status.split(" ")
    if len(parts) < 2 or not String(parts[0]).startswith("HTTP/") or String(parts[1]) != "101":
        raise Error("websocket handshake failed: " + status)

    var accept = String("")
    var upgrade = String("")
    var connection = String("")
    var chosen = String("")
    for i in range(1, len(lines)):
        var line = String(lines[i])
        var colon = line.find(":")
        if colon <= 0:
            continue
        var name = String(line[0:colon]).lower()
        var value = String(String(line[colon + 1 : len(line)]).strip())
        if name == "sec-websocket-accept":
            accept = value
        # Repeated list fields combine into one list (RFC 9110 section 5.2).
        elif name == "upgrade":
            upgrade += "," + value.lower()
        elif name == "connection":
            connection += "," + value.lower()
        elif name == "sec-websocket-protocol":
            chosen = value

    # Connection is a comma-separated token list; "upgrade" must be one of
    # the tokens, not just a substring.
    var has_upgrade = False
    for token in connection.split(","):
        if String(token).strip() == "upgrade":
            has_upgrade = True
    # Upgrade is a comma-separated protocol list that must include websocket.
    var has_websocket = False
    for protocol_token in upgrade.split(","):
        if String(protocol_token).strip() == "websocket":
            has_websocket = True
    if not has_websocket or not has_upgrade:
        raise Error("websocket handshake: missing Upgrade/Connection headers")
    if accept != websocket_accept(key):
        raise Error("websocket handshake: Sec-WebSocket-Accept does not match the key")
    if len(chosen) == 0:
        return chosen
    for protocol in offered.split(","):
        if String(protocol).strip() == chosen:
            return chosen
    raise Error(
        "websocket handshake: server chose subprotocol '" + chosen
        + "', requested '" + offered + "'"
    )
