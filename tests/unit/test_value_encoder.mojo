from std.testing import TestSuite, assert_equal, assert_true

from surrealdb.cbor import CborValueEncoder
from surrealdb.value import DateTime, Duration, RecordId, Uuid


def test_encode_string() raises:
    var enc = CborValueEncoder()
    var encoded = enc.encode_string("hello")
    # CBOR text string "hello": 0x65 + 5 bytes
    assert_equal(encoded[0], UInt8(0x65))
    assert_equal(len(encoded), 6)


def test_encode_int_positive() raises:
    var enc = CborValueEncoder()
    # 42 > 23 uses the 1-byte extended form: 0x18 0x2A
    var encoded = enc.encode_int(42)
    assert_equal(len(encoded), 2)
    assert_equal(encoded[0], UInt8(0x18))
    assert_equal(encoded[1], UInt8(42))


def test_encode_int_negative() raises:
    var enc = CborValueEncoder()
    var encoded = enc.encode_int(-5)
    # -5 => major type 1, value 4 => 0x24
    assert_equal(len(encoded), 1)
    assert_equal(encoded[0], UInt8(0x24))


def test_encode_bool_true() raises:
    var enc = CborValueEncoder()
    var encoded = enc.encode_bool(True)
    assert_equal(encoded[0], UInt8(0xF5))


def test_encode_bool_false() raises:
    var enc = CborValueEncoder()
    var encoded = enc.encode_bool(False)
    assert_equal(encoded[0], UInt8(0xF4))


def test_encode_null() raises:
    var enc = CborValueEncoder()
    var encoded = enc.encode_null()
    assert_equal(encoded[0], UInt8(0xF6))


def test_encode_uuid() raises:
    var enc = CborValueEncoder()
    var u = Uuid("550e8400-e29b-41d4-a716-446655440000")
    var encoded = enc.encode_uuid(u)
    # First byte: tag(9) = 0xC0 | 9 = 0xC9
    assert_equal(encoded[0], UInt8(0xC9))
    assert_true(len(encoded) > 1)


def test_encode_datetime() raises:
    var enc = CborValueEncoder()
    var dt = DateTime(1700000000, 0)
    var encoded = enc.encode_datetime(dt)
    # First byte: tag(12) = 0xC0 | 12 = 0xCC
    assert_equal(encoded[0], UInt8(0xCC))
    assert_true(len(encoded) > 1)


def test_encode_record_id() raises:
    var enc = CborValueEncoder()
    var rid = RecordId("person", "alice")
    var encoded = enc.encode_record_id(rid)
    # First byte: tag(8) = 0xC0 | 8 = 0xC8
    assert_equal(encoded[0], UInt8(0xC8))
    assert_true(len(encoded) > 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
