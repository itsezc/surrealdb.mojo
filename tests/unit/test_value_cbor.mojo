from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.collections import List, Optional

from surrealdb.cbor import (
    decode_value,
    encode_value_bytes,
    uuid_bytes_to_text,
    uuid_text_to_bytes,
)
from surrealdb.cbor.tags import CborTags
from surrealdb.value import SurrealValue, ValueKind


def _round_trip(value: SurrealValue) raises -> SurrealValue:
    return decode_value(encode_value_bytes(value))


def _assert_round_trips(value: SurrealValue) raises:
    var back = _round_trip(value)
    assert_true(
        back == value,
        String("round trip changed the value: ")
        + value.to_surql()
        + " -> "
        + back.to_surql(),
    )


# ----- scalars -------------------------------------------------------------


def test_round_trip_scalars() raises:
    _assert_round_trips(SurrealValue.null())
    _assert_round_trips(SurrealValue.none())
    _assert_round_trips(SurrealValue.boolean(True))
    _assert_round_trips(SurrealValue.boolean(False))
    _assert_round_trips(SurrealValue.integer(0))
    _assert_round_trips(SurrealValue.integer(23))
    _assert_round_trips(SurrealValue.integer(24))
    _assert_round_trips(SurrealValue.integer(255))
    _assert_round_trips(SurrealValue.integer(65535))
    _assert_round_trips(SurrealValue.integer(4294967295))
    _assert_round_trips(SurrealValue.integer(-1))
    _assert_round_trips(SurrealValue.integer(-1000000))
    _assert_round_trips(SurrealValue.string(""))
    _assert_round_trips(SurrealValue.string("hello"))
    _assert_round_trips(SurrealValue.string("unicode: é日本"))


def test_null_and_none_survive_separately() raises:
    """NONE is tag 6; NULL is bare 0xF6. They must not collapse."""
    assert_true(_round_trip(SurrealValue.null()).is_null())
    assert_true(_round_trip(SurrealValue.none()).is_none())
    assert_false(_round_trip(SurrealValue.none()).is_null())


def test_floats_decode_to_values_not_placeholders() raises:
    """v1 rendered every float as the literal text `<float64>`."""
    for f in [0.0, 1.5, -2.25, 3.141592653589793, 1e300, -1e-300]:
        var back = _round_trip(SurrealValue.floating(f))
        assert_equal(back.kind, ValueKind.FLOAT)
        assert_equal(back.as_float(), f)


def test_float32_decodes_via_bitcast() raises:
    """v1 built an Int from the 4 bytes and called Float64(bits), yielding the
    integer value of the bit pattern instead of the float it encodes."""
    # CBOR float32 1.5 == 0x3FC00000
    var payload = List[UInt8]()
    payload.append(0xFA)
    payload.append(0x3F)
    payload.append(0xC0)
    payload.append(0x00)
    payload.append(0x00)
    var v = decode_value(payload)
    assert_equal(v.kind, ValueKind.FLOAT)
    assert_equal(v.as_float(), 1.5)


def test_float16_decodes() raises:
    # CBOR float16 1.0 == 0x3C00
    var payload = List[UInt8]()
    payload.append(0xF9)
    payload.append(0x3C)
    payload.append(0x00)
    assert_equal(decode_value(payload).as_float(), 1.0)


# ----- tagged types --------------------------------------------------------


def test_duration_uses_the_compact_tag() raises:
    """v1 wrote the [seconds, nanos] array under tag 13, which is the *string*
    form. The array form is tag 14."""
    var encoded = encode_value_bytes(SurrealValue.duration(90, 500))
    assert_equal(Int(encoded[0]), 0xC0 | CborTags.DURATION_COMPACT)
    _assert_round_trips(SurrealValue.duration(90, 500))
    _assert_round_trips(SurrealValue.duration(0, 0))


def test_duration_string_form_still_decodes() raises:
    """Tag 13 carries a text duration; the SDK must read what the server may
    send even though it never writes that form."""
    var inner = encode_value_bytes(SurrealValue.string("1h30m"))
    var payload = List[UInt8]()
    payload.append(UInt8(0xC0 | CborTags.DURATION_STRING))
    for b in inner:
        payload.append(b)
    var v = decode_value(payload)
    assert_equal(v.kind, ValueKind.DURATION)
    assert_equal(v.seconds, 5400)


def test_datetime_round_trip_and_rfc3339_decode() raises:
    _assert_round_trips(SurrealValue.datetime(1700000000, 123456789))
    _assert_round_trips(SurrealValue.datetime(-86400, 0))

    var inner = encode_value_bytes(SurrealValue.string("2023-11-14T22:13:20Z"))
    var payload = List[UInt8]()
    payload.append(UInt8(0xC0 | CborTags.SPEC_DATETIME))
    for b in inner:
        payload.append(b)
    var v = decode_value(payload)
    assert_equal(v.kind, ValueKind.DATETIME)
    assert_equal(v.seconds, 1700000000)


def test_uuid_uses_the_binary_tag_and_round_trips() raises:
    var u = SurrealValue.uuid("8c6b0f5a-1e2d-4c3b-9a7e-0d1f2e3a4b5c")
    var encoded = encode_value_bytes(u)
    # tag 37 exceeds the 5-bit inline argument, so it is written as 0xD8 0x25
    assert_equal(Int(encoded[0]), 0xD8)
    assert_equal(Int(encoded[1]), CborTags.SPEC_UUID)
    _assert_round_trips(u)


def test_uuid_hex_conversion() raises:
    var raw = uuid_text_to_bytes("8c6b0f5a-1e2d-4c3b-9a7e-0d1f2e3a4b5c")
    assert_equal(len(raw), 16)
    assert_equal(Int(raw[0]), 0x8C)
    assert_equal(uuid_bytes_to_text(raw, 0), "8c6b0f5a-1e2d-4c3b-9a7e-0d1f2e3a4b5c")
    # uppercase and unhyphenated both parse
    assert_equal(len(uuid_text_to_bytes("8C6B0F5A1E2D4C3B9A7E0D1F2E3A4B5C")), 16)
    # anything else is rejected rather than silently truncated
    assert_equal(len(uuid_text_to_bytes("not-a-uuid")), 0)
    assert_equal(len(uuid_text_to_bytes("8c6b")), 0)


def test_record_id_round_trip() raises:
    _assert_round_trips(SurrealValue.record_str("user", "alex"))
    _assert_round_trips(SurrealValue.record("user", SurrealValue.integer(42)))
    _assert_round_trips(
        SurrealValue.record("user", SurrealValue.uuid("8c6b0f5a-1e2d-4c3b-9a7e-0d1f2e3a4b5c"))
    )
    var parts = List[SurrealValue]()
    parts.append(SurrealValue.string("a"))
    parts.append(SurrealValue.integer(1))
    _assert_round_trips(SurrealValue.record("grid", SurrealValue.array(parts^)))


def test_string_record_id_decodes() raises:
    """Tag 8 with a bare string is the StringRecordId spelling."""
    var inner = encode_value_bytes(SurrealValue.string("user:alex"))
    var payload = List[UInt8]()
    payload.append(UInt8(0xC0 | CborTags.RECORD_ID))
    for b in inner:
        payload.append(b)
    var v = decode_value(payload)
    assert_equal(v.kind, ValueKind.RECORD_ID)
    assert_equal(v.record_table(), "user")
    assert_equal(v.record_id().as_string(), "alex")


def test_table_decimal_future_file() raises:
    _assert_round_trips(SurrealValue.table("user"))
    _assert_round_trips(SurrealValue.decimal("123.456"))
    _assert_round_trips(SurrealValue.future("time::now()"))
    _assert_round_trips(SurrealValue.file("bucket", "path/to/key"))


def test_bytes_round_trip() raises:
    var raw = List[UInt8]()
    for i in range(300):
        raw.append(UInt8(i % 256))
    _assert_round_trips(SurrealValue.raw_bytes(raw^))
    _assert_round_trips(SurrealValue.raw_bytes(List[UInt8]()))


# ----- composites ----------------------------------------------------------


def test_array_and_set_round_trip() raises:
    var items = List[SurrealValue]()
    items.append(SurrealValue.integer(1))
    items.append(SurrealValue.string("two"))
    items.append(SurrealValue.boolean(True))
    _assert_round_trips(SurrealValue.array(items.copy()))

    var back = _round_trip(SurrealValue.set_of(items^))
    assert_equal(back.kind, ValueKind.SET)
    assert_equal(len(back), 3)


def test_object_round_trip() raises:
    var o = SurrealValue.object()
    o.set("name", SurrealValue.string("alex"))
    o.set("age", SurrealValue.integer(30))
    o.set("tags", SurrealValue.empty_array())
    _assert_round_trips(o)


def test_deeply_nested_round_trip() raises:
    var v = SurrealValue.integer(0)
    for i in range(40):
        var wrapper = SurrealValue.object()
        wrapper.set("depth", SurrealValue.integer(i))
        var items = List[SurrealValue]()
        items.append(v^)
        wrapper.set("inner", SurrealValue.array(items^))
        v = wrapper^
    _assert_round_trips(v)


def test_range_round_trip() raises:
    _assert_round_trips(
        SurrealValue.range(
            Optional(SurrealValue.integer(1)), True,
            Optional(SurrealValue.integer(9)), False,
        )
    )
    _assert_round_trips(
        SurrealValue.range(Optional(SurrealValue.string("a")), False, None, False)
    )
    _assert_round_trips(
        SurrealValue.range(None, False, Optional(SurrealValue.integer(5)), True)
    )


def test_geometry_round_trip() raises:
    _assert_round_trips(SurrealValue.point(-0.118092, 51.509865))

    var pts = List[SurrealValue]()
    pts.append(SurrealValue.point(0.0, 0.0))
    pts.append(SurrealValue.point(1.0, 1.0))
    _assert_round_trips(
        SurrealValue.geometry(ValueKind.GEOMETRY_LINE, pts^)
    )


def test_unknown_tag_keeps_its_inner_value() raises:
    """An unrecognised tag must not lose the payload underneath it."""
    var inner = encode_value_bytes(SurrealValue.string("keep me"))
    var payload = List[UInt8]()
    payload.append(UInt8(0xC0 | 24))  # tag 24, not in SurrealDB's table
    payload.append(UInt8(200))
    for b in inner:
        payload.append(b)
    assert_equal(decode_value(payload).as_string(), "keep me")


def test_truncated_payload_raises() raises:
    """A short read must raise, not read past the buffer."""
    var payload = List[UInt8]()
    payload.append(UInt8(0x63))  # text(3) ...with no text following
    var raised = False
    try:
        _ = decode_value(payload)
    except:
        raised = True
    assert_true(raised, "expected a decode error for a truncated text item")


def test_empty_payload_is_null() raises:
    assert_true(decode_value(List[UInt8]()).is_null())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
