from std.testing import TestSuite, assert_equal, assert_true, assert_raises

from surrealdb.cbor import CborCodec, CborValueDecoder, CborValueEncoder, DecodedValue
from surrealdb.value import Duration, RecordId, Uuid


def _bytes(*values: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for v in values:
        out.append(UInt8(v))
    return out^


def test_decode_null():
    var decoder = CborValueDecoder()
    var payload = List[UInt8]()
    payload.append(UInt8(0xF6))
    var v = decoder.decode(payload)
    assert_equal(v.kind, "null")


def test_decode_bool_true():
    var decoder = CborValueDecoder()
    var payload = List[UInt8]()
    payload.append(UInt8(0xF5))
    var v = decoder.decode(payload)
    assert_equal(v.kind, "bool")
    assert_true(v.bool_val)


def test_decode_bool_false():
    var decoder = CborValueDecoder()
    var payload = List[UInt8]()
    payload.append(UInt8(0xF4))
    var v = decoder.decode(payload)
    assert_equal(v.kind, "bool")
    assert_true(not v.bool_val)


def test_decode_int():
    var decoder = CborValueDecoder()
    var codec = CborCodec()
    var payload = codec.encode_int(42)
    var v = decoder.decode(payload)
    assert_equal(v.kind, "int")
    assert_equal(v.int_val, 42)


def test_decode_negative_int():
    var decoder = CborValueDecoder()
    var codec = CborCodec()
    var payload = codec.encode_int(-10)
    var v = decoder.decode(payload)
    assert_equal(v.kind, "int")
    assert_equal(v.int_val, -10)


def test_decode_text():
    var decoder = CborValueDecoder()
    var codec = CborCodec()
    var payload = codec.encode_text("hello")
    var v = decoder.decode(payload)
    assert_equal(v.kind, "text")
    assert_equal(v.text_val, "hello")


def test_decode_array():
    var decoder = CborValueDecoder()
    var codec = CborCodec()
    var items = List[List[UInt8]]()
    items.append(codec.encode_int(1))
    items.append(codec.encode_int(2))
    var payload = codec.encode_array(items^)
    var v = decoder.decode(payload)
    assert_equal(v.kind, "array")
    assert_equal(len(v.array_items), 2)
    assert_equal(v.array_items[0].int_val, 1)
    assert_equal(v.array_items[1].int_val, 2)


def test_decode_tagged():
    var decoder = CborValueDecoder()
    # Build tag(37, text("test")) — tag 37 needs 0xD8 0x25
    var payload = List[UInt8]()
    payload.append(UInt8(0xD8))
    payload.append(UInt8(37))
    # text "test" = 0x64 0x74 0x65 0x73 0x74
    payload.append(UInt8(0x64))
    payload.append(UInt8(0x74))
    payload.append(UInt8(0x65))
    payload.append(UInt8(0x73))
    payload.append(UInt8(0x74))
    var v = decoder.decode(payload)
    assert_equal(v.kind, "tagged")
    assert_equal(v.tag_num, 37)
    assert_true(len(v.tagged_items) == 1)
    assert_equal(v.tagged_items[0].kind, "text")
    assert_equal(v.tagged_items[0].text_val, "test")


def test_decode_float32():
    var decoder = CborValueDecoder()
    # 0xFA 0x3FC00000 is float32 1.5; reading the bits as an int gave 1069547520.
    var v = decoder.decode(_bytes(0xFA, 0x3F, 0xC0, 0x00, 0x00))
    assert_equal(v.kind, "float")
    assert_equal(v.float_val, 1.5)


def test_decode_float16():
    var decoder = CborValueDecoder()
    # 0xF9 0x3E00 is float16 1.5.
    var v = decoder.decode(_bytes(0xF9, 0x3E, 0x00))
    assert_equal(v.kind, "float")
    assert_equal(v.float_val, 1.5)


def test_decode_float64():
    var decoder = CborValueDecoder()
    var v = decoder.decode(CborCodec().encode_float64(-2.25))
    assert_equal(v.kind, "float")
    assert_equal(v.float_val, -2.25)


def test_to_uuid_from_tag_37_bytes():
    var decoder = CborValueDecoder()
    # The server's form: tag(37, h'550e8400e29b41d4a716446655440000')
    var payload = _bytes(
        0xD8, 37, 0x50,
        0x55, 0x0E, 0x84, 0x00, 0xE2, 0x9B, 0x41, 0xD4,
        0xA7, 0x16, 0x44, 0x66, 0x55, 0x44, 0x00, 0x00,
    )
    var u = decoder.to_uuid(decoder.decode(payload))
    assert_equal(u.value, "550e8400-e29b-41d4-a716-446655440000")


def test_uuid_round_trip():
    var decoder = CborValueDecoder()
    var encoder = CborValueEncoder()
    var original = Uuid("01890a5d-ac96-774b-bcce-b302099a8057")
    var u = decoder.to_uuid(decoder.decode(encoder.encode_uuid(original)))
    assert_equal(u.value, original.value)


def test_to_uuid_from_tag_9_text():
    var decoder = CborValueDecoder()
    var payload = CborCodec().encode_tagged_text(9, "550e8400-e29b-41d4-a716-446655440000")
    var u = decoder.to_uuid(decoder.decode(payload))
    assert_equal(u.value, "550e8400-e29b-41d4-a716-446655440000")


def test_duration_round_trip():
    var decoder = CborValueDecoder()
    var encoder = CborValueEncoder()
    var cases = List[Tuple[Int, Int]]()
    cases.append((0, 0))
    cases.append((7, 0))
    cases.append((0, 5))
    cases.append((5400, 123456789))
    for c in cases:
        var d = decoder.to_duration(decoder.decode(encoder.encode_duration(Duration(c[0], c[1]))))
        assert_equal(d.seconds, c[0])
        assert_equal(d.nanos, c[1])


def test_to_duration_from_tag_13_text():
    var decoder = CborValueDecoder()
    var payload = CborCodec().encode_tagged_text(13, "1h30m1s500ms")
    var d = decoder.to_duration(decoder.decode(payload))
    assert_equal(d.seconds, 5401)
    assert_equal(d.nanos, 500_000_000)


def test_duration_parse_units():
    assert_equal(Duration.parse("1w2d").seconds, 9 * 86_400)
    assert_equal(Duration.parse("1y").seconds, 365 * 86_400)
    assert_equal(Duration.parse("3us").nanos, 3_000)
    assert_equal(Duration.parse("3µs").nanos, 3_000)
    assert_equal(Duration.parse("1500ms").seconds, 1)
    assert_equal(Duration.parse("1500ms").nanos, 500_000_000)
    with assert_raises():
        _ = Duration.parse("10x")
    with assert_raises():
        _ = Duration.parse("")
    # Large sub-second counts are normalised before they can overflow.
    assert_equal(Duration.parse("10000000000000ms").seconds, 10_000_000_000)
    assert_equal(Duration.parse("10000000000000ms").nanos, 0)
    with assert_raises(contains="out of range"):
        _ = Duration.parse("99999999999999999999s")
    with assert_raises(contains="out of range"):
        _ = Duration.parse("9999999999999999y")
    # A carry from sub-second parts is range-checked like any other.
    with assert_raises(contains="out of range"):
        _ = Duration.parse("9223372036854775807s999999999ns1ns")
    var top = Duration.parse("9223372036854775806s999999999ns1ns")
    assert_equal(top.seconds, Int.MAX)
    assert_equal(top.nanos, 0)


def test_tag_14_rejects_non_integers():
    var decoder = CborValueDecoder()
    # tag(14) [true]
    with assert_raises():
        _ = decoder.to_duration(decoder.decode(_bytes(0xCE, 0x81, 0xF5)))
    # tag(14) ["5"]
    with assert_raises():
        _ = decoder.to_duration(decoder.decode(_bytes(0xCE, 0x81, 0x61, 0x35)))


def test_decoded_value_to_string_null():
    var v = DecodedValue.null()
    assert_equal(v.to_string(), "null")


def test_decoded_value_to_string_int():
    var v = DecodedValue.integer(99)
    assert_equal(v.to_string(), "99")


def test_decoded_value_to_string_text():
    var v = DecodedValue.text("hello")
    assert_equal(v.to_string(), '"hello"')


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
