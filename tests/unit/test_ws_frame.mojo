from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true
from std.collections import List

from surrealdb.transport._crypto import base64_encode, sha1, websocket_accept
from surrealdb.transport._ws_frame import (
    OPCODE_BINARY,
    OPCODE_TEXT,
    build_client_frame,
    check_handshake_response,
    try_parse_frame,
)
from surrealdb.transport.websocket import WebSocketTransport


fn _mask() -> List[UInt8]:
    var m = List[UInt8]()
    for b in [0x12, 0x34, 0x56, 0x78]:
        m.append(UInt8(b))
    return m^


fn _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def test_build_small_binary_frame():
    var frame = build_client_frame(OPCODE_BINARY, _bytes("hi"), _mask())
    # FIN(1) + opcode(2) = 0x82
    assert_equal(frame[0], UInt8(0x82))
    # mask(1) + len(2) = 0x82 (0x80 | 2)
    assert_equal(frame[1], UInt8(0x82))
    # mask bytes
    assert_equal(frame[2], UInt8(0x12))
    assert_equal(frame[3], UInt8(0x34))
    assert_equal(frame[4], UInt8(0x56))
    assert_equal(frame[5], UInt8(0x78))
    # payload XORed with mask
    assert_equal(frame[6], UInt8(0x68) ^ UInt8(0x12))  # 'h' ^ mask[0]
    assert_equal(frame[7], UInt8(0x69) ^ UInt8(0x34))  # 'i' ^ mask[1]


def test_build_medium_frame_uses_2byte_length():
    var payload = List[UInt8]()
    for _ in range(200):
        payload.append(UInt8(0xAA))
    var frame = build_client_frame(OPCODE_BINARY, payload^, _mask())
    assert_equal(frame[0], UInt8(0x82))
    # mask(1) + len_marker(126) = 0xFE
    assert_equal(frame[1], UInt8(0xFE))
    # 16-bit length (200) = 0x00 0xC8
    assert_equal(frame[2], UInt8(0))
    assert_equal(frame[3], UInt8(200))


def test_parse_unmasked_server_frame():
    # Server-to-client frame: FIN=1 opcode=2 mask=0 len=3 payload=ABC
    var raw = List[UInt8]()
    raw.append(UInt8(0x82))
    raw.append(UInt8(0x03))
    raw.append(UInt8(0x41))
    raw.append(UInt8(0x42))
    raw.append(UInt8(0x43))
    var parsed = try_parse_frame(raw)
    assert_true(parsed)
    var frame = parsed.value().copy()
    assert_equal(frame.opcode, OPCODE_BINARY)
    assert_equal(len(frame.payload), 3)
    assert_equal(frame.payload[0], UInt8(0x41))
    assert_equal(frame.bytes_consumed, 5)


def test_parse_returns_none_when_buffer_short():
    var raw = List[UInt8]()
    raw.append(UInt8(0x82))
    raw.append(UInt8(0x03))
    raw.append(UInt8(0x41))
    # missing one byte
    var parsed = try_parse_frame(raw)
    assert_false(Bool(parsed))


def test_roundtrip_build_then_parse():
    # Build a client frame, then strip the mask bit so we can parse it
    # as a server-style unmasked frame (the parser handles both, but the
    # XOR-based parsing only un-masks when the mask bit is set).
    var payload = _bytes("hello world")
    var frame = build_client_frame(OPCODE_TEXT, payload.copy(), _mask())
    var parsed = try_parse_frame(frame)
    assert_true(parsed)
    var got = parsed.value().copy()
    assert_equal(got.opcode, OPCODE_TEXT)
    assert_equal(len(got.payload), len(payload))
    for i in range(len(payload)):
        assert_equal(got.payload[i], payload[i])


def test_mask_must_be_4_bytes():
    with assert_raises():
        _ = build_client_frame(OPCODE_BINARY, _bytes("x"), List[UInt8]())


def test_frame_masks_are_random():
    """Every frame used the mask 12 34 56 78. Copies of a transport must not
    hand out the same masks either."""
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    var a = ws._next_mask()
    var copy = ws.copy()
    var b = ws._next_mask()
    var c = copy._next_mask()
    assert_false(_same(a, b))
    # With a pool on the struct, the copy handed out the original's next mask.
    assert_false(_same(b, c))


fn _same(x: List[UInt8], y: List[UInt8]) -> Bool:
    for i in range(4):
        if x[i] != y[i]:
            return False
    return True


def _hex(b: List[UInt8]) -> String:
    comptime digits = "0123456789abcdef"
    var out = String("")
    for x in b:
        var n = Int(x)
        out += String(digits[n >> 4 : (n >> 4) + 1]) + String(digits[n & 15 : (n & 15) + 1])
    return out^


def test_sha1_vectors():
    assert_equal(_hex(sha1(_bytes(""))), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
    assert_equal(_hex(sha1(_bytes("abc"))), "a9993e364706816aba3e25717850c26c9cd0d89d")
    # Two blocks.
    assert_equal(
        _hex(sha1(_bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))),
        "84983e441c3bd26ebaae4aa1f95129e5e54670f1",
    )


def test_base64():
    assert_equal(base64_encode(_bytes("")), "")
    assert_equal(base64_encode(_bytes("f")), "Zg==")
    assert_equal(base64_encode(_bytes("fo")), "Zm8=")
    assert_equal(base64_encode(_bytes("foo")), "Zm9v")
    assert_equal(base64_encode(_bytes("foobar")), "Zm9vYmFy")


def test_websocket_accept_rfc_example():
    # RFC 6455 section 1.3
    assert_equal(websocket_accept("dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")


comptime _KEY = "dGhlIHNhbXBsZSBub25jZQ=="


def _response(accept: String, protocol: String = "cbor", status: String = "101 Switching Protocols") -> String:
    var head = "HTTP/1.1 " + status + "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
    head += "sec-websocket-accept: " + accept + "\r\n"
    if len(protocol) > 0:
        head += "Sec-WebSocket-Protocol: " + protocol + "\r\n"
    return head^


def test_handshake_accepts_valid_response():
    _ = check_handshake_response(_response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="), _KEY, "cbor")
    _ = check_handshake_response(_response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", protocol=""), _KEY, "cbor")


def test_handshake_returns_the_chosen_subprotocol():
    """The SDK offers cbor.2 and cbor; a 4.0 server picks cbor.2, an older
    one cbor."""
    var offered = String("cbor.2, cbor")
    assert_equal(
        check_handshake_response(_response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", protocol="cbor.2"), _KEY, offered),
        "cbor.2",
    )
    assert_equal(
        check_handshake_response(_response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", protocol="cbor"), _KEY, offered),
        "cbor",
    )
    assert_equal(
        check_handshake_response(_response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", protocol=""), _KEY, offered),
        "",
    )
    with assert_raises(contains="subprotocol"):
        _ = check_handshake_response(_response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", protocol="json"), _KEY, offered)


def test_handshake_rejects_bad_responses():
    with assert_raises(contains="Sec-WebSocket-Accept"):
        _ = check_handshake_response(_response("AAAAAAAAAAAAAAAAAAAAAAAAAAA="), _KEY, "cbor")
    with assert_raises(contains="handshake failed"):
        _ = check_handshake_response(
            _response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", status="200 OK 101"), _KEY, "cbor"
        )
    with assert_raises(contains="subprotocol"):
        _ = check_handshake_response(_response("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", protocol="json"), _KEY, "cbor")
    # "upgrade" must be a token of Connection, not a substring.
    with assert_raises(contains="Upgrade"):
        _ = check_handshake_response(
            "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: notupgrade\r\n"
            + "sec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
            _KEY,
            "cbor",
        )
    _ = check_handshake_response(
        "HTTP/1.1 101 Switching Protocols\r\nUpgrade: WebSocket, foo\r\nConnection: keep-alive, Upgrade\r\n"
        + "sec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
        _KEY,
        "cbor",
    )
    # Repeated field lines are one combined list.
    _ = check_handshake_response(
        "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nUpgrade: h2c\r\n"
        + "Connection: Upgrade\r\nConnection: keep-alive\r\n"
        + "sec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
        _KEY,
        "cbor",
    )
    with assert_raises(contains="Upgrade"):
        _ = check_handshake_response(
            "HTTP/1.1 101 Switching Protocols\r\nsec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
            _KEY,
            "cbor",
        )


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
