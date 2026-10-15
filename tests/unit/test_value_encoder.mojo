from std.testing import TestSuite, assert_equal, assert_raises, assert_true

from surrealdb.cbor import CborValueEncoder
from surrealdb.value import DateTime, Duration, RecordId, Uuid


def test_encode_string():
    var enc = CborValueEncoder()
    var encoded = enc.encode_string("hello")
    # CBOR text string "hello": 0x65 + 5 bytes
    assert_equal(encoded[0], UInt8(0x65))
    assert_equal(len(encoded), 6)


def test_encode_int_positive():
    var enc = CborValueEncoder()
    # 42 > 23 uses the 1-byte extended form: 0x18 0x2A
    var encoded = enc.encode_int(42)
    assert_equal(len(encoded), 2)
    assert_equal(encoded[0], UInt8(0x18))
    assert_equal(encoded[1], UInt8(42))


def test_encode_int_negative():
    var enc = CborValueEncoder()
    var encoded = enc.encode_int(-5)
    # -5 => major type 1, value 4 => 0x24
    assert_equal(len(encoded), 1)
    assert_equal(encoded[0], UInt8(0x24))


def test_encode_bool_true():
    var enc = CborValueEncoder()
    var encoded = enc.encode_bool(True)
    assert_equal(encoded[0], UInt8(0xF5))


def test_encode_bool_false():
    var enc = CborValueEncoder()
    var encoded = enc.encode_bool(False)
    assert_equal(encoded[0], UInt8(0xF4))


def test_encode_null():
    var enc = CborValueEncoder()
    var encoded = enc.encode_null()
    assert_equal(encoded[0], UInt8(0xF6))


def test_encode_uuid():
    var enc = CborValueEncoder()
    var u = Uuid("550e8400-e29b-41d4-a716-446655440000")
    var encoded = enc.encode_uuid(u)
    # tag(37) needs the 1-byte extended form: 0xD8 0x25, then bytes(16): 0x50
    assert_equal(len(encoded), 19)
    assert_equal(encoded[0], UInt8(0xD8))
    assert_equal(encoded[1], UInt8(37))
    assert_equal(encoded[2], UInt8(0x50))
    assert_equal(encoded[3], UInt8(0x55))
    assert_equal(encoded[4], UInt8(0x0E))
    assert_equal(encoded[18], UInt8(0x00))


def test_encode_uuid_rejects_malformed():
    var enc = CborValueEncoder()
    with assert_raises():
        _ = enc.encode_uuid(Uuid("not-a-uuid"))
    # 32 hex digits, but hyphens in the wrong places.
    with assert_raises():
        _ = enc.encode_uuid(Uuid("550e8400e29b41d4a716446655440000-"))
    with assert_raises():
        _ = enc.encode_uuid(Uuid("550e840-0e29b-41d4-a716-446655440000"))
    # The bare 32-digit form is still accepted.
    assert_equal(len(enc.encode_uuid(Uuid("550e8400e29b41d4a716446655440000"))), 19)


def test_encode_duration_uses_tag_14():
    var enc = CborValueEncoder()
    var encoded = enc.encode_duration(Duration(90, 5))
    # tag(14) = 0xCE, array(2) = 0x82, 90 = 0x18 0x5A, 5 = 0x05
    assert_equal(len(encoded), 5)
    assert_equal(encoded[0], UInt8(0xCE))
    assert_equal(encoded[1], UInt8(0x82))
    assert_equal(encoded[2], UInt8(0x18))
    assert_equal(encoded[3], UInt8(90))
    assert_equal(encoded[4], UInt8(5))


def test_encode_duration_drops_trailing_zeros():
    var enc = CborValueEncoder()
    var whole = enc.encode_duration(Duration(7, 0))
    # tag(14), array(1), 7
    assert_equal(len(whole), 3)
    assert_equal(whole[1], UInt8(0x81))
    assert_equal(whole[2], UInt8(7))
    var zero = enc.encode_duration(Duration(0, 0))
    # tag(14), array(0)
    assert_equal(len(zero), 2)
    assert_equal(zero[0], UInt8(0xCE))
    assert_equal(zero[1], UInt8(0x80))


def test_encode_datetime():
    var enc = CborValueEncoder()
    var dt = DateTime(1700000000, 0)
    var encoded = enc.encode_datetime(dt)
    # First byte: tag(12) = 0xC0 | 12 = 0xCC
    assert_equal(encoded[0], UInt8(0xCC))
    assert_true(len(encoded) > 1)


def test_encode_record_id():
    var enc = CborValueEncoder()
    var rid = RecordId("person", "alice")
    var encoded = enc.encode_record_id(rid)
    # First byte: tag(8) = 0xC0 | 8 = 0xC8
    assert_equal(encoded[0], UInt8(0xC8))
    assert_true(len(encoded) > 1)


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
