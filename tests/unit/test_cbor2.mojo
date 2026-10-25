from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true
from std.collections import List

from surrealdb import CborCodec, decode_value, encode_json_value, encode_value
from surrealdb.rpc.envelope import RequestBuilder
from surrealdb.transport.http import is_cbor2_media_type
from surrealdb.value import Value, ValueKind


fn _hex(bytes: List[UInt8]) -> String:
    comptime digits = "0123456789abcdef"
    var out = String("")
    for b in bytes:
        var n = Int(b)
        out += String(digits[n >> 4 : (n >> 4) + 1]) + String(digits[n & 15 : (n & 15) + 1])
    return out^


def _bytes(*values: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for v in values:
        out.append(UInt8(v))
    return out^


def test_sized_values():
    var u8 = Value.sized_int(ValueKind.U8, 255)
    assert_equal(u8.kind, ValueKind.U8)
    assert_equal(u8.as_int(), 255)
    assert_equal(u8.as_float(), 255.0)
    assert_true(u8.is_number() and u8.is_sized_int())
    assert_equal(u8.to_string(), "255u8")
    # A u8 and an int are different values, as the server's kinds are.
    assert_false(u8 == Value.integer(255))
    with assert_raises(contains="outside the i8 range"):
        _ = Value.sized_int(ValueKind.I8, 128)
    with assert_raises(contains="outside the u32 range"):
        _ = Value.sized_int(ValueKind.U32, -1)
    with assert_raises(contains="not a sized integer"):
        _ = Value.sized_int(ValueKind.INT, 1)

    var big = Value.u64(UInt64.MAX)
    assert_equal(big.as_u64(), UInt64.MAX)
    assert_equal(big.to_string(), "18446744073709551615u64")
    with assert_raises(contains="as_u64"):
        _ = big.as_int()
    assert_equal(Value.integer(7).as_u64(), UInt64(7))

    var f32 = Value.sized_float(ValueKind.F32, 1.5)
    assert_equal(f32.as_float(), 1.5)
    assert_equal(f32.to_string(), "1.5f32")
    with assert_raises(contains="cannot be losslessly represented as f16"):
        _ = Value.sized_float(ValueKind.F16, 0.1)
    assert_equal(Value.sized_float(ValueKind.F16, Float64.MAX * 2).to_string(), "<f16>Infinity")


def test_plain_cbor_widens_sized_numbers():
    """Plain cbor has no sized numbers: send them as the server widens them."""
    assert_equal(_hex(encode_value(Value.sized_int(ValueKind.U8, 5))), "05")
    assert_equal(_hex(encode_value(Value.sized_int(ValueKind.I16, -2))), "21")
    assert_equal(_hex(encode_value(Value.sized_float(ValueKind.F32, 1.5))), "f93e00")
    # Past i64 a u64 is a decimal: tag 10, "18446744073709551615".
    assert_equal(
        _hex(encode_value(Value.u64(UInt64.MAX))),
        "ca743138343436373434303733373039353531363135",
    )


def test_cbor2_tags_sized_numbers():
    assert_equal(_hex(encode_value(Value.sized_int(ValueKind.U8, 5), cbor2=True)), "d8b505")
    assert_equal(_hex(encode_value(Value.sized_int(ValueKind.I8, -128), cbor2=True)), "d8b4387f")
    assert_equal(_hex(encode_value(Value.u64(UInt64.MAX), cbor2=True)), "d8ba1bffffffffffffffff")
    assert_equal(_hex(encode_value(Value.sized_float(ValueKind.F32, 1.5), cbor2=True)), "d8bcf93e00")
    # A record id key holds an i64, so the width isn't sent.
    var rid = Value.record_id("t", Value.sized_int(ValueKind.U8, 5))
    assert_equal(_hex(encode_value(rid, cbor2=True)), "c882617405")


def test_cbor2_decodes_sized_numbers():
    var u8 = decode_value(_bytes(0xD8, 0xB5, 0x18, 0xFF), cbor2=True)
    assert_equal(u8.kind, ValueKind.U8)
    assert_equal(u8.as_int(), 255)
    var big = decode_value(_bytes(0xD8, 0xBA, 0x1B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF), cbor2=True)
    assert_equal(big.as_u64(), UInt64.MAX)
    # Any float width under the tag, as long as the kind holds it exactly.
    var f16 = decode_value(_bytes(0xD8, 0xBB, 0xFB, 0x3F, 0xF8, 0, 0, 0, 0, 0, 0), cbor2=True)
    assert_equal(f16.kind, ValueKind.F16)
    assert_equal(f16.as_float(), 1.5)
    with assert_raises(contains="outside the i8 range"):
        _ = decode_value(_bytes(0xD8, 0xB4, 0x18, 0x80), cbor2=True)
    with assert_raises(contains="cannot be losslessly represented as f16"):
        _ = decode_value(_bytes(0xD8, 0xBB, 0xFB, 0x3F, 0xB9, 0x99, 0x99, 0x99, 0x99, 0x99, 0x9A), cbor2=True)
    with assert_raises(contains="must wrap a float"):
        _ = decode_value(_bytes(0xD8, 0xBB, 0x01), cbor2=True)
    with assert_raises(contains="must wrap an integer"):
        _ = decode_value(_bytes(0xD8, 0xB5, 0xF9, 0x3C, 0x00), cbor2=True)
    # A sized integer record id key is read as an int.
    var rid = decode_value(_bytes(0xC8, 0x82, 0x61, 0x74, 0xD8, 0xB5, 0x05), cbor2=True)
    assert_equal(rid.record_key().kind, ValueKind.INT)


def test_plain_cbor_refuses_sized_tags():
    with assert_raises(contains="only cbor.2 carries"):
        _ = decode_value(_bytes(0xD8, 0xB5, 0x05))
    var codec = CborCodec()
    assert_true(codec.decode_value_to_string(_bytes(0xD8, 0xB5, 0x05)).startswith("<undecodable"))
    codec.cbor2 = True
    assert_equal(codec.decode_value_to_string(_bytes(0xD8, 0xB5, 0x05)), "5u8")


def test_strict_decoding():
    """What the 4.0 server's decoder refuses, the SDK refuses too."""
    with assert_raises(contains="tag 9 is refused"):
        _ = decode_value(_bytes(0xC9, 0x60))
    with assert_raises(contains="tag 0 is refused"):
        _ = decode_value(_bytes(0xC0, 0x60))
    with assert_raises(contains="tag 13 is refused"):
        _ = decode_value(_bytes(0xCD, 0x60))
    with assert_raises(contains="duplicate map key"):
        _ = decode_value(_bytes(0xA2, 0x61, 0x61, 0x01, 0x61, 0x61, 0x02))
    with assert_raises(contains="tag 6 must wrap null"):
        _ = decode_value(_bytes(0xC6, 0x01))
    with assert_raises(contains="outside i64"):
        _ = decode_value(_bytes(0x1B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF), cbor2=True)


def test_floats_take_the_shortest_exact_width():
    assert_equal(_hex(encode_value(Value.float(1.5))), "f93e00")
    assert_equal(_hex(encode_value(Value.float(0.10000000149011612))), "fa3dcccccd")
    assert_equal(_hex(encode_value(Value.float(0.1))), "fb3fb999999999999a")
    assert_equal(_hex(encode_value(Value.float(-0.0))), "f98000")
    assert_equal(_hex(encode_value(Value.float(Float64.MAX * 2 - Float64.MAX * 2))), "f97e00")


def test_request_builder_follows_the_dialect():
    var builder = RequestBuilder()
    var v = Value.sized_int(ValueKind.U8, 5)
    assert_equal(_hex(builder.value(v)), "05")
    builder.cbor.cbor2 = True
    assert_equal(_hex(builder.value(v)), "d8b505")


def test_json_widens_sized_numbers():
    var arr = Value.array()
    arr.append(Value.sized_int(ValueKind.U8, 5))
    arr.append(Value.u64(UInt64.MAX))
    arr.append(Value.sized_float(ValueKind.F32, 1.5))
    assert_equal(encode_json_value(arr), "[5,18446744073709551615,1.5]")


def test_cbor2_media_type():
    assert_true(is_cbor2_media_type("application/cbor; v=2"))
    assert_true(is_cbor2_media_type("Application/CBOR;v=2"))
    assert_true(is_cbor2_media_type('application/cbor; charset=x; v="2"'))
    assert_false(is_cbor2_media_type("application/cbor"))
    assert_false(is_cbor2_media_type("application/json; v=2"))
    assert_false(is_cbor2_media_type(""))


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
