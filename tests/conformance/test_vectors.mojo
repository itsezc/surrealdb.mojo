# Runs the CBOR test vectors of surrealdb-protocol (spec/vectors/cbor.yaml
# and cbor2.yaml) through the SDK's codec, following spec/README.md:
#
#   canonical  decode(cbor) == value, decode(encode(value)) == value, and
#              encode(value) == cbor byte for byte
#   decode     decode(cbor) == value
#   reject     decode(cbor) raises
#
# Every cbor.yaml vector runs as plain cbor, and also as cbor.2 unless its
# `formats` leaves cbor.2 out; every cbor2.yaml vector runs as cbor.2.
#
#   mojo run -I src tests/conformance/test_vectors.mojo <vectors.json> [known_failures.txt]
#
# Vectors named in known_failures.txt may fail; one that passes fails the
# run, so the list is kept exact.
#
# scripts/run_conformance.sh fetches the pinned surrealdb-protocol tag and
# writes vectors.json with scripts/conformance_vectors.ts.

from std.collections import List
from std.sys import argv

from surrealdb import decode_json_value, decode_value, encode_value
from surrealdb.value import (
    DateTime,
    Duration,
    GeometryType,
    RangeBound,
    Uuid,
    Value,
    ValueKind,
    parse_datetime,
)


# ----- typed JSON -> Value ------------------------------------------------


def _hex_value(c: Int) -> Int:
    if c >= 0x30 and c <= 0x39:
        return c - 0x30
    if c >= 0x61 and c <= 0x66:
        return c - 0x61 + 10
    raise Error("bad hex digit")


def from_hex(text: String) -> List[UInt8]:
    var b = text.as_bytes()
    var out = List[UInt8]()
    for i in range(0, len(b), 2):
        out.append(UInt8(_hex_value(Int(b[i])) * 16 + _hex_value(Int(b[i + 1]))))
    return out^


fn to_hex(bytes: List[UInt8]) -> String:
    comptime digits = "0123456789abcdef"
    var out = String("")
    for b in bytes:
        var n = Int(b)
        out += String(digits[n >> 4 : (n >> 4) + 1]) + String(digits[n & 15 : (n & 15) + 1])
    return out^


def _int_of(v: Value) -> Int:
    """An int written as a number, or as a string beyond ±2^53."""
    if v.is_string():
        return atol(v.as_string())
    return v.as_int()


def _float_of(v: Value) -> Float64:
    if v.is_string():
        var s = v.as_string()
        if s == "NaN":
            return Float64.MAX * 2 - Float64.MAX * 2
        if s == "Infinity":
            return Float64.MAX * 2
        if s == "-Infinity":
            return -Float64.MAX * 2
        if s == "-0":
            return -0.0
        raise Error("unknown float spelling " + s)
    return v.as_float()


def _u64_of(v: Value) -> UInt64:
    if not v.is_string():
        return UInt64(v.as_int())
    var n = UInt64(0)
    for b in v.as_string().as_bytes():
        n = n * 10 + UInt64(Int(b) - 0x30)
    return n


def _bound(v: Value) -> Tuple[Int, Value]:
    if v.is_null():
        return Tuple(RangeBound.UNBOUNDED, Value.none())
    if v.contains("included"):
        return Tuple(RangeBound.INCLUDED, typed(v["included"]))
    return Tuple(RangeBound.EXCLUDED, typed(v["excluded"]))


def _point(coords: Value) -> Value:
    return Value.point(coords[0].as_float(), coords[1].as_float())


def _geometry(g: Value) -> Value:
    """GeoJSON to a geometry Value."""
    var t = g["type"].as_string()
    if t == GeometryType.COLLECTION:
        var children = List[Value]()
        for child in g["geometries"].items():
            children.append(_geometry(child))
        return Value.geometry(t, children)
    return _coordinates(t, g["coordinates"])


def _coordinates(t: String, c: Value) -> Value:
    if t == GeometryType.POINT:
        return _point(c)
    var child_type: String
    if t == GeometryType.LINE or t == GeometryType.MULTI_POINT:
        child_type = GeometryType.POINT
    elif t == GeometryType.POLYGON or t == GeometryType.MULTI_LINE:
        child_type = GeometryType.LINE
    else:
        child_type = GeometryType.POLYGON
    var children = List[Value]()
    for item in c.items():
        children.append(_coordinates(child_type, item))
    return Value.geometry(t, children)


def typed(v: Value) -> Value:
    """A typed-JSON value (spec/README.md) as the SDK's Value."""
    if v.is_array():
        var items = List[Value]()
        for item in v.items():
            items.append(typed(item))
        return Value.array(items)
    if not v.is_object():
        return v.copy()
    var keys = v.keys()
    if len(keys) != 1 or not keys[0].startswith("$"):
        var obj = Value.object()
        for key in keys:
            obj.put(key, typed(v[key]))
        return obj^
    var tag = keys[0]
    var x = v[tag]
    if tag == "$none":
        return Value.none()
    if tag == "$int":
        return Value.integer(_int_of(x))
    if tag == "$float":
        return Value.float(_float_of(x))
    if tag == "$decimal":
        return Value.decimal(x.as_string())
    if tag == "$string":
        return Value.string(x.as_string())
    if tag == "$bytes":
        return Value.bytes(from_hex(x.as_string()))
    if tag == "$uuid":
        return Value.uuid(Uuid(x.as_string()))
    if tag == "$datetime":
        return Value.datetime(parse_datetime(x.as_string()))
    if tag == "$duration":
        return Value.duration(Duration(_int_of(x[0]), _int_of(x[1])))
    if tag == "$array":
        return typed(x)
    if tag == "$object":
        var obj = Value.object()
        for key in x.keys():
            obj.put(key, typed(x[key]))
        return obj^
    if tag == "$set":
        var items = List[Value]()
        for item in x.items():
            items.append(typed(item))
        return Value.set(items)
    if tag == "$table":
        return Value.table(x.as_string())
    if tag == "$record":
        return Value.record_id(x["table"].as_string(), typed(x["key"]))
    if tag == "$range":
        var begin = _bound(x["start"])
        var end = _bound(x["end"])
        return Value.range(begin[1], begin[0], end[1], end[0])
    if tag == "$file":
        return Value.file(x["bucket"].as_string(), x["key"].as_string())
    if tag == "$geometry":
        return _geometry(x)
    if tag == "$u64":
        return Value.u64(_u64_of(x))
    if tag == "$f16":
        return Value.sized_float(ValueKind.F16, _float_of(x))
    if tag == "$f32":
        return Value.sized_float(ValueKind.F32, _float_of(x))
    if tag == "$i8" or tag == "$u8" or tag == "$i16" or tag == "$u16" or tag == "$i32" or tag == "$u32":
        return Value.sized_int(String(tag[1 : len(tag)]), _int_of(x))
    # Not a type name: an ordinary one-field object.
    var obj = Value.object()
    obj.put(tag, typed(x))
    return obj^


# ----- comparison ---------------------------------------------------------


fn _same_float(a: Float64, b: Float64) -> Bool:
    """NaN equals NaN, and -0.0 differs from 0.0."""
    if a != a or b != b:
        return a != a and b != b
    return a == b and a.to_bits() == b.to_bits()


def same(a: Value, b: Value) -> Bool:
    if a.kind != b.kind:
        return False
    if a.kind == ValueKind.FLOAT or a.is_sized_float():
        return _same_float(a.as_float(), b.as_float())
    if a.kind == ValueKind.ARRAY or a.kind == ValueKind.GEOMETRY:
        if a.kind == ValueKind.GEOMETRY and a.geometry_type() != b.geometry_type():
            return False
        var x = a.items()
        var y = b.items()
        if len(x) != len(y):
            return False
        for i in range(len(x)):
            if not same(x[i], y[i]):
                return False
        return True
    if a.kind == ValueKind.SET:
        var x = a.items()
        var y = b.items()
        if len(x) != len(y):
            return False
        for item in x:
            var found = False
            for other in y:
                if same(item, other):
                    found = True
                    break
            if not found:
                return False
        return True
    if a.kind == ValueKind.OBJECT:
        if len(a.keys()) != len(b.keys()):
            return False
        for key in a.keys():
            var other = b.get(key)
            if not other or not same(a[key], other.value()):
                return False
        return True
    if a.kind == ValueKind.RECORD_ID:
        return a.record_table() == b.record_table() and same(a.record_key(), b.record_key())
    if a.kind == ValueKind.RANGE:
        var a0 = a.range_begin()
        var b0 = b.range_begin()
        var a1 = a.range_end()
        var b1 = b.range_end()
        return a0[0] == b0[0] and a1[0] == b1[0] and same(a0[1], b0[1]) and same(a1[1], b1[1])
    return a == b


# ----- runner -------------------------------------------------------------


def check(vector: Value, cbor2: Bool) -> String:
    """"" when the vector passes, otherwise what went wrong."""
    var kind = vector["kind"].as_string()
    var bytes = from_hex(vector["cbor"].as_string())
    if kind == "reject":
        try:
            var got = decode_value(bytes, cbor2)
            return "decoded to " + got.to_string() + " instead of failing"
        except:
            return ""
    var expected: Value
    try:
        expected = typed(vector["value"])
    except e:
        return "this SDK cannot hold the value: " + String(e)
    var got: Value
    try:
        got = decode_value(bytes, cbor2)
    except e:
        return "decode failed: " + String(e)
    if not same(got, expected):
        return "decoded to " + got.to_string() + ", expected " + expected.to_string()
    if kind != "canonical":
        return ""
    var encoded: List[UInt8]
    try:
        encoded = encode_value(expected, cbor2)
    except e:
        return "encode failed: " + String(e)
    try:
        var back = decode_value(encoded, cbor2)
        if not same(back, expected):
            return "round trip gave " + back.to_string()
    except e:
        return "re-decoding " + to_hex(encoded) + " failed: " + String(e)
    if to_hex(encoded) != vector["cbor"].as_string():
        return "encoded to " + to_hex(encoded) + ", the server writes " + vector["cbor"].as_string()
    return ""


def main():
    var args = argv()
    if len(args) < 2:
        raise Error("usage: test_vectors.mojo <vectors.json> [known_failures.txt]")
    var text: String
    with open(String(args[1]), "r") as f:
        text = f.read()
    var vectors = decode_json_value(List[UInt8](text.as_bytes()))
    var known = List[String]()
    if len(args) > 2:
        with open(String(args[2]), "r") as f:
            for line in f.read().split("\n"):
                var name = String(line).strip()
                if len(name) > 0 and not name.startswith("#"):
                    known.append(String(name))

    var passed = 0
    var failed = 0
    var expected_failures = 0
    for vector in vectors.items():
        var file = vector["file"].as_string()
        var name = vector["name"].as_string()
        var dialects = List[Bool]()
        if file == "cbor2":
            dialects.append(True)
        else:
            dialects.append(False)
            var formats = vector["formats"]
            var cbor2_too = formats.is_null()
            if not cbor2_too:
                for f in formats.items():
                    if f.as_string() == "cbor.2":
                        cbor2_too = True
            if cbor2_too:
                dialects.append(True)
        var is_known = name in known
        for cbor2 in dialects:
            var problem = check(vector, cbor2)
            var dialect = "cbor.2" if cbor2 else "cbor"
            if is_known and len(problem) > 0:
                expected_failures += 1
            elif is_known:
                failed += 1
                print("FAIL", file + ".yaml", name, "(" + dialect + "): passes; remove it from known_failures.txt")
            elif len(problem) == 0:
                passed += 1
            else:
                failed += 1
                print("FAIL", file + ".yaml", name, "(" + dialect + "):", problem)
    print(passed, "passed,", expected_failures, "known failures,", failed, "failed")
    if failed > 0:
        raise Error(String(failed) + " conformance vectors failed")
