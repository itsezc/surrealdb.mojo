from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true
from std.collections import List, Optional

from surrealdb import (
    CborCodec,
    DateTime,
    Duration,
    GeometryType,
    RangeBound,
    RecordId,
    RpcErrorObject,
    RpcResponse,
    Table,
    Uuid,
    Value,
    ValueKind,
    decode_json_value,
    decode_value,
    encode_json_value,
    encode_value,
    escape_ident,
    quote_string,
)
from surrealdb.value import format_datetime, parse_datetime


def _hex(text: String) -> List[UInt8]:
    """Hex to bytes; spaces are ignored."""
    var digits = String("")
    for part in text.split(" "):
        digits += part
    var out = List[UInt8]()
    for i in range(0, len(digits), 2):
        out.append(UInt8(atol(String(digits[i : i + 2]), base=16)))
    return out^


def _round_trip(v: Value) -> Value:
    return decode_value(encode_value(v))


# ----- decoding the server's encodings -----------------------------------


def test_decode_scalars():
    assert_true(decode_value(_hex("c6f6")).is_none())
    assert_true(decode_value(_hex("f6")).is_null())
    assert_true(decode_value(_hex("f5")).as_bool())
    assert_equal(decode_value(_hex("3903e7")).as_int(), -1000)
    assert_equal(decode_value(_hex("fb3ff8000000000000")).as_float(), 1.5)
    assert_equal(decode_value(_hex("fa3fc00000")).as_float(), 1.5)
    assert_equal(decode_value(_hex("6568656c6c6f")).as_string(), "hello")
    assert_equal(decode_value(_hex("ca64312e3235")).as_decimal().value, "1.25")


def test_decode_uuid_tag_37():
    var v = decode_value(_hex("d82550550e8400e29b41d4a716446655440000"))
    assert_equal(v.kind, ValueKind.UUID)
    assert_equal(v.as_uuid().value, "550e8400-e29b-41d4-a716-446655440000")


def test_decode_duration_tag_14():
    var d = decode_value(_hex("ce82191518 1a1dcd6500")).as_duration()
    assert_equal(d.seconds, 5400)
    assert_equal(d.nanos, 500_000_000)
    assert_equal(decode_value(_hex("ce80")).as_duration().seconds, 0)


def test_decode_datetime_tag_12():
    # [1709208000, 500000000] = 2024-02-29T12:00:00.5Z
    var v = decode_value(_hex("cc82 1a65e071c0 1a1dcd6500"))
    assert_equal(v.as_datetime().seconds, 1709208000)
    assert_equal(v.to_string(), "d'2024-02-29T12:00:00.5Z'")
    # Nanoseconds may be left out.
    assert_equal(decode_value(_hex("cc81 1a65e071c0")).as_datetime().nanos, 0)


def test_decode_record_id_keys():
    # person:tobie
    var a = decode_value(_hex("c88266706572736f6e65746f626965"))
    assert_equal(a.record_table(), "person")
    assert_equal(a.record_key().as_string(), "tobie")
    assert_equal(a.as_record_id().to_string(), "person:tobie")
    # person:42
    var b = decode_value(_hex("c88266706572736f6e182a"))
    assert_equal(b.record_key().as_int(), 42)
    assert_equal(b.to_string(), "person:42")


def test_decode_object_and_array():
    # { a: [1, 2.5f], b: NONE }
    var v = decode_value(_hex("a2616182 01fb4004000000000000 6162c6f6"))
    assert_equal(v.kind, ValueKind.OBJECT)
    assert_equal(v["a"][0].as_int(), 1)
    assert_equal(v["a"][1].as_float(), 2.5)
    assert_true(v["b"].is_none())
    assert_false(v.get("c").__bool__())
    assert_equal(v.to_string(), "{ a: [1, 2.5f], b: NONE }")


def test_decode_rejects_malformed():
    with assert_raises():
        _ = decode_value(_hex("82 01"))  # truncated array
    with assert_raises():
        _ = decode_value(_hex("0101"))  # trailing bytes
    with assert_raises():
        _ = decode_value(_hex("d903e801"))  # unknown tag 1000
    with assert_raises():
        _ = decode_value(_hex("a10101"))  # non-string object key
    with assert_raises():
        _ = decode_value(_hex("9b 7fffffffffffffff"))  # huge array count
    with assert_raises():
        _ = decode_value(_hex("5b 7fffffffffffffff 00"))  # huge byte length
    with assert_raises():
        _ = decode_value(_hex("1b ffffffffffffffff"))  # beyond Int.MAX


# ----- round trips --------------------------------------------------------


def test_round_trip_every_kind():
    var cases = List[Value]()
    cases.append(Value.none())
    cases.append(Value.null())
    cases.append(Value(True))
    cases.append(Value(0))
    cases.append(Value(-9_000_000_000))
    cases.append(Value(3.25))
    cases.append(Value.decimal("99.0001"))
    cases.append(Value(String("héllo")))
    var raw = List[UInt8]()
    raw.append(UInt8(0))
    raw.append(UInt8(255))
    cases.append(Value.bytes(raw))
    cases.append(Value(Duration(0, 0)))
    cases.append(Value(Duration(60, 0)))
    cases.append(Value(Duration(1, 1)))
    cases.append(Value(DateTime(-86_400, 7)))
    cases.append(Value(Uuid("01890a5d-ac96-774b-bcce-b302099a8057")))
    cases.append(Value(Table("person")))
    cases.append(Value(RecordId("person", "tobie")))
    cases.append(Value.record_id("person", Value(Uuid("01890a5d-ac96-774b-bcce-b302099a8057"))))
    cases.append(Value.file("bucket", "/a/b.txt"))
    cases.append(Value.range(Value(1), RangeBound.INCLUDED, Value(5), RangeBound.EXCLUDED))
    cases.append(Value.range(Value.none(), RangeBound.UNBOUNDED, Value(5), RangeBound.INCLUDED))
    cases.append(Value.point(-0.118, 51.509))
    var line = List[Value]()
    line.append(Value.point(0.0, 0.0))
    line.append(Value.point(1.0, 1.0))
    cases.append(Value.geometry(GeometryType.LINE, line))
    var arr = Value.array()
    arr.append(Value(1))
    arr.append(Value(String("two")))
    cases.append(arr.copy())
    var set_items = List[Value]()
    set_items.append(Value(1))
    cases.append(Value.set(set_items))
    var obj = Value.object()
    obj.put("name", Value(String("Tobie")))
    obj.put("tags", arr)
    obj.put("nested", Value.object())
    cases.append(obj^)
    for c in cases:
        var back = _round_trip(c)
        if back != c:
            raise Error("round trip changed " + c.to_string() + " into " + back.to_string())


def test_encode_matches_server_bytes():
    # Durations drop trailing zero fields, as the server writes them.
    var d = encode_value(Value(Duration(60, 0)))
    assert_equal(len(d), 4)
    assert_equal(d[0], UInt8(0xCE))
    assert_equal(d[1], UInt8(0x81))
    # UUIDs are tag 37 bytes.
    var u = encode_value(Value(Uuid("550e8400-e29b-41d4-a716-446655440000")))
    assert_equal(u[0], UInt8(0xD8))
    assert_equal(u[1], UInt8(37))
    # NONE is tag 6 wrapping null.
    var n = encode_value(Value.none())
    assert_equal(n[0], UInt8(0xC6))
    assert_equal(n[1], UInt8(0xF6))


# ----- building values ----------------------------------------------------


def test_implicit_construction():
    var obj = Value.object()
    obj.put("age", 30)
    obj.put("score", 1.5)
    obj.put("active", True)
    obj.put("name", String("Tobie"))
    obj.put("age", 31)  # replaces
    assert_equal(len(obj), 4)
    assert_equal(obj["age"].as_int(), 31)
    assert_equal(obj.keys()[3], "name")


def test_object_equality_ignores_field_order():
    var a = Value.object()
    a.put("a", 1)
    a.put("b", 2)
    var b = Value.object()
    b.put("b", 2)
    b.put("a", 1)
    assert_true(a == b)
    b.put("a", 3)
    assert_false(a == b)
    var c = Value.object()
    c.put("a", 1)
    c.put("c", 2)
    assert_false(a == c)


def test_set_and_range_equality():
    # Set members carry no order.
    var ab = List[Value]()
    ab.append(Value(1))
    ab.append(Value(2))
    var ba = List[Value]()
    ba.append(Value(2))
    ba.append(Value(1))
    assert_true(Value.set(ab.copy()) == Value.set(ba.copy()))
    var ac = List[Value]()
    ac.append(Value(1))
    ac.append(Value(3))
    assert_false(Value.set(ab.copy()) == Value.set(ac.copy()))
    # Arrays keep their order.
    assert_false(Value.array(ab.copy()) == Value.array(ba.copy()))
    # The value beside an unbounded end is ignored.
    var r1 = Value.range(Value(123), RangeBound.UNBOUNDED, Value(5), RangeBound.INCLUDED)
    var r2 = Value.range(Value.none(), RangeBound.UNBOUNDED, Value(5), RangeBound.INCLUDED)
    assert_true(r1 == r2)
    assert_true(decode_value(encode_value(r1)) == r2)


def test_accessors_check_kind():
    var v = Value(String("x"))
    with assert_raises():
        _ = v.as_int()
    with assert_raises():
        _ = v["field"]
    with assert_raises():
        _ = Value.array()[0]
    assert_equal(Value(2).as_float(), 2.0)


# ----- rendering ----------------------------------------------------------


def test_render_surrealql():
    assert_equal(Value(1.5).to_string(), "1.5f")
    assert_equal(Value(String("it's")).to_string(), "'it\\'s'")
    assert_equal(Value(Duration(5401, 500_000_000)).to_string(), "1h30m1s500ms")
    assert_equal(Value(Duration(0, 0)).to_string(), "0ns")
    assert_equal(Value(Uuid("550e8400-e29b-41d4-a716-446655440000")).to_string(), "u'550e8400-e29b-41d4-a716-446655440000'")
    assert_equal(Value.record_id("person", Value(String("a-b"))).to_string(), "person:`a-b`")
    assert_equal(Value.record_id("person", Value(String("123"))).to_string(), "person:`123`")
    assert_equal(Value.range(Value(1), RangeBound.EXCLUDED, Value(5), RangeBound.INCLUDED).to_string(), "1>..=5")
    assert_equal(Value.point(1.5, 2.0).to_string(), "(1.5, 2)")
    var one = List[Value]()
    one.append(Value(1))
    assert_equal(Value.set(one).to_string(), "{1,}")
    assert_equal(Value.set().to_string(), "{,}")
    # Sets hold each value once.
    var twice = List[Value]()
    twice.append(Value(1))
    twice.append(Value(1))
    var set = Value.set(twice)
    assert_equal(len(set), 1)
    set.append(Value(1))
    set.append(Value(2))
    assert_equal(len(set), 2)
    var obj = Value.object()
    obj.put("a b", 1)
    assert_equal(obj.to_string(), "{ 'a b': 1 }")


def test_escape_ident():
    assert_equal(escape_ident("person"), "person")
    assert_equal(escape_ident("my-table"), "`my-table`")
    assert_equal(escape_ident("a`b"), "`a\\`b`")
    assert_equal(escape_ident("c\\d"), "`c\\\\d`")
    assert_equal(escape_ident(""), "``")
    assert_equal(escape_ident("10_product"), "`10_product`")
    assert_equal(escape_ident("p10"), "p10")
    assert_equal(escape_ident("select"), "`select`")
    assert_equal(escape_ident("Table"), "`Table`")
    assert_equal(escape_ident("selected"), "selected")
    assert_equal(quote_string("a\\b"), "'a\\\\b'")


def test_datetime_text():
    assert_equal(format_datetime(0, 0), "1970-01-01T00:00:00Z")
    assert_equal(format_datetime(-1, 0), "1969-12-31T23:59:59Z")
    var d = parse_datetime("2024-02-29T13:00:00.25+01:00")
    assert_equal(d.seconds, 1709208000)
    assert_equal(d.nanos, 250_000_000)
    with assert_raises():
        _ = parse_datetime("2024-02-29")
    # Separators are checked, not skipped.
    with assert_raises():
        _ = parse_datetime("2024x02x29x12x00x00Z")
    # Out-of-range fields are rejected, not normalised.
    for bad in ["2024-02-30T00:00:00Z", "2023-02-29T00:00:00Z", "2024-13-01T00:00:00Z",
                "2024-01-01T24:00:00Z", "2024-01-01T00:61:00Z", "2024-01-01T00:00:00+24:00"]:
        with assert_raises():
            _ = parse_datetime(bad)
    assert_equal(parse_datetime("2024-02-29T23:59:59-23:59").nanos, 0)
    with assert_raises():
        _ = parse_datetime("2024-02-29T12:00:00+01x00")
    # A '.' needs at least one digit after it.
    with assert_raises(contains="digits"):
        _ = parse_datetime("2024-01-01T00:00:00.Z")


# ----- JSON ---------------------------------------------------------------


def test_json_decode_and_encode():
    var text = String('{"a":[1,2.5,"x\\u00e9\\n"],"b":null,"c":true,"d":{}}')
    var bytes = List[UInt8]()
    for b in text.as_bytes():
        bytes.append(b)
    var v = decode_json_value(bytes)
    assert_equal(v["a"][0].as_int(), 1)
    assert_equal(v["a"][1].as_float(), 2.5)
    assert_equal(v["a"][2].as_string(), "xé\n")
    assert_true(v["b"].is_null())
    assert_equal(encode_json_value(v), '{"a":[1,2.5,"xé\\n"],"b":null,"c":true,"d":{}}')
    with assert_raises():
        _ = decode_json_value(List[UInt8]())


# ----- RpcResponse --------------------------------------------------------


def test_take_statement_results():
    var codec = CborCodec()
    var ok = Value.object()
    ok.put("status", String("OK"))
    ok.put("result", 2)
    var err = Value.object()
    err.put("status", String("ERR"))
    err.put("result", String("An error occurred: boom"))
    var results = Value.array()
    results.append(ok)
    results.append(err)
    var pairs = List[Tuple[String, List[UInt8]]]()
    pairs.append(Tuple(String("id"), codec.encode_text("1")))
    pairs.append(Tuple(String("result"), encode_value(results)))
    var resp = codec.decode_rpc_response(codec.encode_map(pairs))
    assert_equal(resp.take(0).as_int(), 2)
    with assert_raises(contains="boom"):
        _ = resp.take(1)
    with assert_raises():
        _ = resp.take(2)


def test_error_response_value_raises():
    var resp = RpcResponse()
    resp.error = Optional(RpcErrorObject(-32000, "There was a problem"))
    with assert_raises(contains="There was a problem"):
        _ = resp.value()


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
