# SQON-J: the JSON spelling of `SurrealValue`.
#
# JSON has no tags, so the types CBOR carries under a tag number are written
# as single-key objects with a `$`-prefixed key, matching `@surrealdb/sqon`'s
# JsonCodec:
#
#   $none $uuid $datetime $duration $decimal $bytes $recordId $table
#   $geometry $set $file $range (with $boundIncluded / $boundExcluded)
#
# A user object that genuinely has a `$`-prefixed key is wrapped in `$object`
# so it cannot be mistaken for one of the above on the way back.

from std.collections import List, Optional

from ..value.value import SurrealValue, ValueKind, format_duration, format_timestamp


comptime _B64URL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"


def base64url_nopad(b: List[UInt8]) -> String:
    """Unpadded base64url, the spelling `$bytes` uses."""
    var alpha = _B64URL.as_bytes()
    var out = List[UInt8](capacity=((len(b) + 2) // 3) * 4)
    var i = 0
    while i + 2 < len(b):
        var n = (Int(b[i]) << 16) | (Int(b[i + 1]) << 8) | Int(b[i + 2])
        out.append(alpha[(n >> 18) & 63])
        out.append(alpha[(n >> 12) & 63])
        out.append(alpha[(n >> 6) & 63])
        out.append(alpha[n & 63])
        i += 3
    var left = len(b) - i
    if left == 1:
        var n = Int(b[i]) << 16
        out.append(alpha[(n >> 18) & 63])
        out.append(alpha[(n >> 12) & 63])
    elif left == 2:
        var n = (Int(b[i]) << 16) | (Int(b[i + 1]) << 8)
        out.append(alpha[(n >> 18) & 63])
        out.append(alpha[(n >> 12) & 63])
        out.append(alpha[(n >> 6) & 63])
    return String(unsafe_from_utf8=Span(out))


def json_quote(s: String) -> String:
    var b = s.as_bytes()
    var out = List[UInt8](capacity=len(b) + 2)
    out.append(34)
    for i in range(len(b)):
        var c = b[i]
        if c == 34 or c == 92:
            out.append(92)
            out.append(c)
        elif c == 8:
            out.append(92)
            out.append(98)  # b
        elif c == 12:
            out.append(92)
            out.append(102)  # f
        elif c == 10:
            out.append(92)
            out.append(110)  # n
        elif c == 13:
            out.append(92)
            out.append(114)  # r
        elif c == 9:
            out.append(92)
            out.append(116)  # t
        elif c < 0x20:
            var hex = "0123456789abcdef".as_bytes()
            out.append(92)
            out.append(117)  # u
            out.append(48)
            out.append(48)
            out.append(hex[(Int(c) >> 4) & 0xF])
            out.append(hex[Int(c) & 0xF])
        else:
            out.append(c)
    out.append(34)
    return String(unsafe_from_utf8=Span(out))


def _has_dollar_key(value: SurrealValue) -> Bool:
    for k in value.keys:
        if k.byte_length() > 0 and k.as_bytes()[0] == 36:  # '$'
            return True
    return False


def _wrap(tag: String, inner: String) -> String:
    return "{" + json_quote(tag) + ":" + inner + "}"


def encode_value_json(value: SurrealValue) -> String:
    var k = value.kind

    if k == ValueKind.NULL:
        return "null"
    if k == ValueKind.NONE:
        return _wrap("$none", "true")
    if k == ValueKind.BOOL:
        return "true" if value.bool_val else "false"
    if k == ValueKind.INT:
        return String(value.int_val)
    if k == ValueKind.FLOAT:
        return String(value.float_val)
    if k == ValueKind.STRING:
        return json_quote(value.text)
    if k == ValueKind.DECIMAL:
        return _wrap("$decimal", json_quote(value.text))
    if k == ValueKind.UUID:
        return _wrap("$uuid", json_quote(value.text))
    if k == ValueKind.TABLE:
        return _wrap("$table", json_quote(value.text))
    if k == ValueKind.FUTURE:
        return _wrap("$future", json_quote(value.text))
    if k == ValueKind.BYTES:
        return _wrap("$bytes", json_quote(base64url_nopad(value.bytes)))
    if k == ValueKind.DATETIME:
        return _wrap(
            "$datetime", json_quote(format_timestamp(value.seconds, value.nanos))
        )
    if k == ValueKind.DURATION:
        return _wrap(
            "$duration", json_quote(format_duration(value.seconds, value.nanos))
        )
    if k == ValueKind.FILE:
        return _wrap(
            "$file",
            "{"
            + json_quote("bucket")
            + ":"
            + json_quote(value.text)
            + ","
            + json_quote("key")
            + ":"
            + json_quote(value.text2)
            + "}",
        )
    if k == ValueKind.RECORD_ID:
        return _wrap(
            "$recordId",
            "{"
            + json_quote("tb")
            + ":"
            + json_quote(value.text)
            + ","
            + json_quote("id")
            + ":"
            + encode_value_json(value.record_id())
            + "}",
        )
    if k == ValueKind.ARRAY:
        return _json_array(value)
    if k == ValueKind.SET:
        return _wrap("$set", _json_array(value))
    if k == ValueKind.OBJECT:
        var body = String("{")
        for i in range(len(value.keys)):
            if i > 0:
                body += ","
            body += json_quote(value.keys[i]) + ":" + encode_value_json(value.values[i])
        body += "}"
        # a user key starting with '$' would collide with the tagged forms
        if _has_dollar_key(value):
            return _wrap("$object", body)
        return body^
    if k == ValueKind.RANGE:
        var body = String("{")
        body += json_quote("begin") + ":"
        if value.has_begin():
            body += _wrap(
                "$boundIncluded" if value.begin_inclusive() else "$boundExcluded",
                encode_value_json(value.items[0]),
            )
        else:
            body += "null"
        body += "," + json_quote("end") + ":"
        if value.has_end():
            body += _wrap(
                "$boundIncluded" if value.end_inclusive() else "$boundExcluded",
                encode_value_json(value.items[1]),
            )
        else:
            body += "null"
        body += "}"
        return _wrap("$range", body)
    if value.is_geometry():
        return _wrap(
            "$geometry",
            "{"
            + json_quote("type")
            + ":"
            + json_quote(_geojson_type(k))
            + ","
            + json_quote("coordinates")
            + ":"
            + _geojson_coords(value)
            + "}",
        )
    return "null"


def _json_array(value: SurrealValue) -> String:
    var out = String("[")
    for i in range(len(value.items)):
        if i > 0:
            out += ","
        out += encode_value_json(value.items[i])
    return out + "]"


def _geojson_type(kind: Int) -> String:
    if kind == ValueKind.GEOMETRY_LINE:
        return "LineString"
    if kind == ValueKind.GEOMETRY_POLYGON:
        return "Polygon"
    if kind == ValueKind.GEOMETRY_MULTI_POINT:
        return "MultiPoint"
    if kind == ValueKind.GEOMETRY_MULTI_LINE:
        return "MultiLineString"
    if kind == ValueKind.GEOMETRY_MULTI_POLYGON:
        return "MultiPolygon"
    if kind == ValueKind.GEOMETRY_COLLECTION:
        return "GeometryCollection"
    return "Point"


def _geojson_coords(value: SurrealValue) -> String:
    if value.kind == ValueKind.GEOMETRY_POINT:
        return "[" + String(value.float_val) + "," + String(value.float2) + "]"
    var out = String("[")
    for i in range(len(value.items)):
        if i > 0:
            out += ","
        out += _geojson_coords(value.items[i])
    return out + "]"


def encode_value_json_bytes(value: SurrealValue) -> List[UInt8]:
    var text = encode_value_json(value)
    var b = text.as_bytes()
    var out = List[UInt8](capacity=len(b))
    for i in range(len(b)):
        out.append(b[i])
    return out^


# --------------------------------------------------------------------------- #
# Decode                                                                       #
# --------------------------------------------------------------------------- #
#
# Recursive-descent JSON -> SurrealValue, recognising the `$`-tagged forms
# above on the way back in. Scans bytes throughout: a JSON body is UTF-8 but
# indexing it as a String would assert on the first multi-byte codepoint.

from ..errors import fail_decode
from ..cbor.value_codec import _parse_duration_text, _parse_rfc3339


struct _JsonCursor(Copyable, Movable, ImplicitlyCopyable):
    var at: Int

    def __init__(out self, at: Int = 0):
        self.at = at


def _skip_ws(b: Span[UInt8, _], at: Int) -> Int:
    var i = at
    while i < len(b):
        var c = b[i]
        if c == 32 or c == 9 or c == 10 or c == 13:
            i += 1
        else:
            break
    return i


def _parse_json_string(b: Span[UInt8, _], mut cur: _JsonCursor) raises -> String:
    var i = _skip_ws(b, cur.at)
    if i >= len(b) or b[i] != 34:
        fail_decode("json: expected a string at offset " + String(i))
    i += 1
    var out = List[UInt8]()
    while i < len(b):
        var c = b[i]
        if c == 34:
            i += 1
            cur.at = i
            return String(unsafe_from_utf8=Span(out))
        if c != 92:
            out.append(c)
            i += 1
            continue
        i += 1
        if i >= len(b):
            break
        var e = b[i]
        i += 1
        if e == 110:
            out.append(10)
        elif e == 116:
            out.append(9)
        elif e == 114:
            out.append(13)
        elif e == 98:
            out.append(8)
        elif e == 102:
            out.append(12)
        elif e == 117:
            var code = 0
            for _ in range(4):
                if i >= len(b):
                    break
                var h = Int(b[i])
                var nib = 0
                if h >= 48 and h <= 57:
                    nib = h - 48
                elif h >= 97 and h <= 102:
                    nib = h - 87
                elif h >= 65 and h <= 70:
                    nib = h - 55
                code = code * 16 + nib
                i += 1
            # surrogate pair
            if code >= 0xD800 and code <= 0xDBFF and i + 1 < len(b) and b[i] == 92 and b[i + 1] == 117:
                i += 2
                var lo = 0
                for _ in range(4):
                    if i >= len(b):
                        break
                    var h = Int(b[i])
                    var nib = 0
                    if h >= 48 and h <= 57:
                        nib = h - 48
                    elif h >= 97 and h <= 102:
                        nib = h - 87
                    elif h >= 65 and h <= 70:
                        nib = h - 55
                    lo = lo * 16 + nib
                    i += 1
                code = 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00)
            _append_utf8(out, code)
        else:
            out.append(e)
    fail_decode("json: unterminated string")
    return ""


def _append_utf8(mut out: List[UInt8], code: Int):
    if code < 0x80:
        out.append(UInt8(code))
    elif code < 0x800:
        out.append(UInt8(0xC0 | (code >> 6)))
        out.append(UInt8(0x80 | (code & 0x3F)))
    elif code < 0x10000:
        out.append(UInt8(0xE0 | (code >> 12)))
        out.append(UInt8(0x80 | ((code >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (code & 0x3F)))
    else:
        out.append(UInt8(0xF0 | (code >> 18)))
        out.append(UInt8(0x80 | ((code >> 12) & 0x3F)))
        out.append(UInt8(0x80 | ((code >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (code & 0x3F)))


def _parse_json_at(
    b: Span[UInt8, _], mut cur: _JsonCursor, suppress_untag: Bool = False
) raises -> SurrealValue:
    var i = _skip_ws(b, cur.at)
    if i >= len(b):
        fail_decode("json: unexpected end of input")
    var c = b[i]

    if c == 34:
        cur.at = i
        return SurrealValue.string(_parse_json_string(b, cur))

    if c == 123:  # '{'
        cur.at = i + 1
        var obj = SurrealValue.object()
        var first = True
        while True:
            var j = _skip_ws(b, cur.at)
            if j < len(b) and b[j] == 125:  # '}'
                cur.at = j + 1
                break
            if not first:
                if j < len(b) and b[j] == 44:
                    cur.at = j + 1
                else:
                    fail_decode("json: expected ',' in object")
            else:
                cur.at = j
            first = False
            var key = _parse_json_string(b, cur)
            var k = _skip_ws(b, cur.at)
            if k >= len(b) or b[k] != 58:
                fail_decode("json: expected ':' after object key")
            cur.at = k + 1
            var val = _parse_json_at(b, cur, key == "$object")
            obj.set(key, val^)
        if suppress_untag:
            return obj^
        return _untag(obj^)

    if c == 91:  # '['
        cur.at = i + 1
        var items = List[SurrealValue]()
        var first = True
        while True:
            var j = _skip_ws(b, cur.at)
            if j < len(b) and b[j] == 93:  # ']'
                cur.at = j + 1
                break
            if not first:
                if j < len(b) and b[j] == 44:
                    cur.at = j + 1
                else:
                    fail_decode("json: expected ',' in array")
            else:
                cur.at = j
            first = False
            items.append(_parse_json_at(b, cur))
        return SurrealValue.array(items^)

    if c == 116 and i + 4 <= len(b):  # true
        cur.at = i + 4
        return SurrealValue.boolean(True)
    if c == 102 and i + 5 <= len(b):  # false
        cur.at = i + 5
        return SurrealValue.boolean(False)
    if c == 110 and i + 4 <= len(b):  # null
        cur.at = i + 4
        return SurrealValue.null()

    # number
    var start = i
    var is_float = False
    if i < len(b) and (b[i] == 45 or b[i] == 43):
        i += 1
    while i < len(b):
        var d = b[i]
        if d >= 48 and d <= 57:
            i += 1
        elif d == 46 or d == 101 or d == 69 or d == 45 or d == 43:
            is_float = True
            i += 1
        else:
            break
    if i == start:
        fail_decode("json: unexpected character at offset " + String(start))
    var token = List[UInt8](capacity=i - start)
    for k in range(start, i):
        token.append(b[k])
    var text = String(unsafe_from_utf8=Span(token))
    cur.at = i
    if is_float:
        return SurrealValue.floating(atof(text))
    return SurrealValue.integer(atol(text))


def _untag(var obj: SurrealValue) raises -> SurrealValue:
    """Collapse a single-key `$`-tagged object back to its typed value."""
    if len(obj.keys) != 1:
        return obj^
    var tag = obj.keys[0]
    var inner = obj.values[0].copy()

    if tag == "$none":
        return SurrealValue.none()
    if tag == "$uuid":
        return SurrealValue.uuid(inner.as_string())
    if tag == "$decimal":
        return SurrealValue.decimal(inner.as_string())
    if tag == "$table":
        return SurrealValue.table(inner.as_string())
    if tag == "$future":
        return SurrealValue.future(inner.as_string())
    if tag == "$datetime":
        return _parse_rfc3339(inner.as_string())
    if tag == "$duration":
        return _parse_duration_text(inner.as_string())
    if tag == "$bytes":
        return SurrealValue.raw_bytes(base64url_decode(inner.as_string()))
    if tag == "$set":
        return SurrealValue.set_of(inner.take_items())
    if tag == "$object":
        return inner^
    if tag == "$recordId":
        return SurrealValue.record(
            inner.get_or_null("tb").as_string(), inner.get_or_null("id")
        )
    if tag == "$file":
        return SurrealValue.file(
            inner.get_or_null("bucket").as_string(),
            inner.get_or_null("key").as_string(),
        )
    if tag == "$range":
        var begin_raw = inner.get_or_null("begin")
        var end_raw = inner.get_or_null("end")
        var begin: Optional[SurrealValue] = None
        var begin_inc = False
        var end: Optional[SurrealValue] = None
        var end_inc = False
        if not begin_raw.is_nullish():
            begin_inc = begin_raw.has("$boundIncluded")
            begin = Optional(_unwrap_bound(begin_raw))
        if not end_raw.is_nullish():
            end_inc = end_raw.has("$boundIncluded")
            end = Optional(_unwrap_bound(end_raw))
        return SurrealValue.range(begin^, begin_inc, end^, end_inc)
    if tag == "$geometry":
        return _geometry_from_json(inner)
    return obj^


def _unwrap_bound(bound: SurrealValue) -> SurrealValue:
    """`{"$boundIncluded": v}` / `{"$boundExcluded": v}` -> `v`."""
    var inc = bound.get("$boundIncluded")
    if inc:
        return inc.value().copy()
    var exc = bound.get("$boundExcluded")
    if exc:
        return exc.value().copy()
    return bound.copy()


def base64url_decode(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    var b = text.as_bytes()
    var acc = 0
    var bits = 0
    for i in range(len(b)):
        var c = Int(b[i])
        var v = -1
        if c >= 65 and c <= 90:
            v = c - 65
        elif c >= 97 and c <= 122:
            v = c - 71
        elif c >= 48 and c <= 57:
            v = c + 4
        elif c == 45:
            v = 62
        elif c == 95:
            v = 63
        elif c == 61:
            continue
        if v < 0:
            continue
        acc = (acc << 6) | v
        bits += 6
        if bits >= 8:
            bits -= 8
            out.append(UInt8((acc >> bits) & 0xFF))
    return out^


def _geometry_from_json(g: SurrealValue) -> SurrealValue:
    var kind_name = g.get_or_null("type").as_string()
    var coords = g.get_or_null("coordinates")
    var kind = ValueKind.GEOMETRY_POINT
    if kind_name == "LineString":
        kind = ValueKind.GEOMETRY_LINE
    elif kind_name == "Polygon":
        kind = ValueKind.GEOMETRY_POLYGON
    elif kind_name == "MultiPoint":
        kind = ValueKind.GEOMETRY_MULTI_POINT
    elif kind_name == "MultiLineString":
        kind = ValueKind.GEOMETRY_MULTI_LINE
    elif kind_name == "MultiPolygon":
        kind = ValueKind.GEOMETRY_MULTI_POLYGON
    elif kind_name == "GeometryCollection":
        kind = ValueKind.GEOMETRY_COLLECTION
    return _coords_to_geometry(kind, coords)


def _coords_to_geometry(kind: Int, coords: SurrealValue) -> SurrealValue:
    if kind == ValueKind.GEOMETRY_POINT:
        return SurrealValue.point(coords.at(0).as_float(), coords.at(1).as_float())
    var inner_kind = ValueKind.GEOMETRY_POINT
    if kind == ValueKind.GEOMETRY_POLYGON or kind == ValueKind.GEOMETRY_MULTI_LINE:
        inner_kind = ValueKind.GEOMETRY_LINE
    elif kind == ValueKind.GEOMETRY_MULTI_POLYGON:
        inner_kind = ValueKind.GEOMETRY_POLYGON
    var parts = List[SurrealValue]()
    for i in range(len(coords.items)):
        parts.append(_coords_to_geometry(inner_kind, coords.items[i]))
    return SurrealValue.geometry(kind, parts^)


def parse_json_value(text: String) raises -> SurrealValue:
    """Parse a JSON document into a `SurrealValue`, honouring SQON-J tags."""
    var b = text.as_bytes()
    var cur = _JsonCursor(0)
    return _parse_json_at(b, cur)
