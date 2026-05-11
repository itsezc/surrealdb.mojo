# RFC 6455 frame codec. I/O lives elsewhere so this stays unit-testable.
# Scope: single FIN frames; opcodes binary/close/ping/pong. Client frames
# are always masked, server frames usually aren't but we parse the bit
# anyway.

from std.collections import List


comptime OPCODE_CONTINUATION: UInt8 = 0x0
comptime OPCODE_TEXT: UInt8 = 0x1
comptime OPCODE_BINARY: UInt8 = 0x2
comptime OPCODE_CLOSE: UInt8 = 0x8
comptime OPCODE_PING: UInt8 = 0x9
comptime OPCODE_PONG: UInt8 = 0xA


def build_client_frame(opcode: UInt8, payload: List[UInt8]) -> List[UInt8]:
    # Fixed mask key. The "unpredictable" requirement in RFC 6455 only
    # matters for browser-vs-proxy confusion; an SDK to a known server
    # doesn't need randomness here.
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

    var mask = List[UInt8](capacity=4)
    mask.append(UInt8(0x12))
    mask.append(UInt8(0x34))
    mask.append(UInt8(0x56))
    mask.append(UInt8(0x78))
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
