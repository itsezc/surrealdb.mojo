# CBOR <-> Value, following the tag table in surrealdb-protocol
# (spec/cbor-tags.yaml, v0.14.0). `cbor2` selects the cbor.2 dialect: plain
# cbor plus the sized-number tags 180 to 188.

from std.collections import List
from memory import bitcast

from .tags import CborTags
from ..value.types import DateTime, Duration, Uuid
from ..value.value import GeometryType, RangeBound, Value, ValueKind


def decode_value(payload: List[UInt8], cbor2: Bool = False) -> Value:
    """Decodes one CBOR item into a Value. Raises on malformed or truncated
    input, trailing bytes, and anything the server's strict decoder
    refuses: unknown tags, the text-form tags 0, 9 and 13, integers outside
    i64, duplicate map keys, and tag 6 around anything but null. Tags 180
    to 188 (sized numbers) are read only when `cbor2` is set."""
    var reader = _Reader(payload, cbor2)
    var value = reader.read()
    if reader.pos != len(payload):
        raise Error("CBOR: " + String(len(payload) - reader.pos) + " trailing bytes")
    return value^


def encode_value(value: Value, cbor2: Bool = False) -> List[UInt8]:
    """Encodes `value` as the server does. Sized numbers are tagged under
    `cbor2`, and otherwise widened to int, float or (a u64 above Int.MAX)
    decimal, as plain cbor carries them."""
    var out = List[UInt8]()
    _write(value, out, cbor2)
    return out^


fn _sized_kind(tag: Int) -> String:
    if tag == CborTags.I8:
        return ValueKind.I8
    if tag == CborTags.U8:
        return ValueKind.U8
    if tag == CborTags.I16:
        return ValueKind.I16
    if tag == CborTags.U16:
        return ValueKind.U16
    if tag == CborTags.I32:
        return ValueKind.I32
    if tag == CborTags.U32:
        return ValueKind.U32
    if tag == CborTags.U64:
        return ValueKind.U64
    if tag == CborTags.F16:
        return ValueKind.F16
    return ValueKind.F32


fn _sized_tag(kind: String) -> Int:
    if kind == ValueKind.I8:
        return CborTags.I8
    if kind == ValueKind.U8:
        return CborTags.U8
    if kind == ValueKind.I16:
        return CborTags.I16
    if kind == ValueKind.U16:
        return CborTags.U16
    if kind == ValueKind.I32:
        return CborTags.I32
    if kind == ValueKind.U32:
        return CborTags.U32
    if kind == ValueKind.U64:
        return CborTags.U64
    if kind == ValueKind.F16:
        return CborTags.F16
    return CborTags.F32


# ----- decoding -----------------------------------------------------------


struct _Reader:
    var data: List[UInt8]
    var pos: Int
    var cbor2: Bool

    def __init__(out self, data: List[UInt8], cbor2: Bool):
        self.data = data.copy()
        self.pos = 0
        self.cbor2 = cbor2

    def _byte(mut self) -> Int:
        if self.pos >= len(self.data):
            raise Error("CBOR: unexpected end of input")
        var b = Int(self.data[self.pos])
        self.pos += 1
        return b

    def _uint(mut self, ai: Int) -> Int:
        if ai < 24:
            return ai
        var count: Int
        if ai == 24:
            count = 1
        elif ai == 25:
            count = 2
        elif ai == 26:
            count = 4
        elif ai == 27:
            count = 8
        else:
            raise Error("CBOR: indefinite or reserved length (" + String(ai) + ")")
        var v = 0
        for _ in range(count):
            v = (v << 8) | self._byte()
        # Above Int.MAX the 64 bits wrap negative; callers check.
        return v

    def _float(mut self, ai: Int) -> Float64:
        if ai == 25:
            return Float64(bitcast[DType.float16](UInt16(self._uint(ai))))
        if ai == 26:
            return Float64(bitcast[DType.float32](UInt32(self._uint(ai))))
        return bitcast[DType.float64](UInt64(self._uint(ai)))

    def _take(mut self, n: Int) -> List[UInt8]:
        if n < 0 or n > len(self.data) - self.pos:
            raise Error("CBOR: unexpected end of input")
        var out = List[UInt8](capacity=n)
        for i in range(self.pos, self.pos + n):
            out.append(self.data[i])
        self.pos += n
        return out^

    def read(mut self) -> Value:
        var first = self._byte()
        var major = first >> 5
        var ai = first & 0x1F

        if major == 7:
            if ai == 20:
                return Value.boolean(False)
            if ai == 21:
                return Value.boolean(True)
            if ai == 22 or ai == 23:
                return Value.null()
            if ai >= 25 and ai <= 27:
                return Value.float(self._float(ai))
            raise Error("CBOR: unsupported simple value " + String(ai))

        var arg = self._uint(ai)
        if arg < 0:
            # Above Int.MAX: outside i64 as an integer, and no length or
            # count this SDK can hold. (Floats were read above, so their
            # sign bit never lands here.)
            raise Error("CBOR: integer or length outside i64")
        if major == 0:
            return Value.integer(arg)
        if major == 1:
            return Value.integer(-1 - arg)
        if major == 2:
            return Value.bytes(self._take(arg))
        if major == 3:
            return Value.string(_utf8(self._take(arg)))
        if major == 4:
            # Every item takes at least one byte, so a count beyond the
            # remaining input is malformed; don't allocate for it.
            if arg > len(self.data) - self.pos:
                raise Error("CBOR: unexpected end of input")
            var items = List[Value](capacity=arg)
            for _ in range(arg):
                items.append(self.read())
            return Value.array(items)
        if major == 5:
            var obj = Value.object()
            for _ in range(arg):
                var key = self.read()
                if not key.is_string():
                    raise Error("CBOR: object keys must be strings, got " + key.kind)
                if obj.contains(key.as_string()):
                    raise Error("CBOR: duplicate map key '" + key.as_string() + "'")
                obj.put(key.as_string(), self.read())
            return obj^
        # major == 6: tag
        return self._tagged(arg)

    def _bound(mut self) -> Tuple[Int, Value]:
        """One end of a range: tag 50 (included), tag 51 (excluded) or null
        (unbounded)."""
        var first = self._byte()
        if first == 0xF6 or first == 0xF7:
            return Tuple(RangeBound.UNBOUNDED, Value.none())
        if first >> 5 != 6:
            raise Error("CBOR: range bounds must be tag 50, tag 51 or null")
        var tag = self._uint(first & 0x1F)
        if tag == CborTags.BOUND_INCLUDED:
            return Tuple(RangeBound.INCLUDED, self.read())
        if tag == CborTags.BOUND_EXCLUDED:
            return Tuple(RangeBound.EXCLUDED, self.read())
        raise Error("CBOR: range bounds must be tag 50, tag 51 or null")

    def _sized(mut self, tag: Int) -> Value:
        """Tags 180 to 188: the item under the tag is a CBOR integer (any
        head width) or a CBOR float (any width) that the kind holds."""
        if not self.cbor2:
            raise Error(
                "CBOR: tag " + String(tag) + " is a sized number, which only cbor.2 carries"
            )
        var kind = _sized_kind(tag)
        var first = self._byte()
        var major = first >> 5
        var ai = first & 0x1F
        if tag >= CborTags.F16:
            if major != 7 or ai < 25 or ai > 27:
                raise Error("CBOR: tag " + String(tag) + " must wrap a float")
            return Value.sized_float(kind, self._float(ai))
        if major > 1:
            raise Error("CBOR: tag " + String(tag) + " must wrap an integer")
        var arg = self._uint(ai)
        if tag == CborTags.U64:
            if major == 1:
                raise Error("CBOR: a u64 cannot be negative")
            return Value.u64(bitcast[DType.uint64](Int64(arg)))
        if arg < 0:
            raise Error("CBOR: integer is outside the " + kind + " range")
        return Value.sized_int(kind, arg if major == 0 else -1 - arg)

    def _tagged(mut self, tag: Int) -> Value:
        if tag >= CborTags.I8 and tag <= CborTags.F32:
            return self._sized(tag)
        if tag == CborTags.SPEC_DATETIME or tag == CborTags.UUID_STRING or tag == CborTags.DURATION_STRING:
            # Text forms the server refuses from 4.0 on, and never sends.
            raise Error("CBOR: tag " + String(tag) + " is refused; the binary form is tag 12, 37 or 14")
        if tag == CborTags.RANGE:
            if self._byte() != 0x82:
                raise Error("CBOR: tag 49 must wrap [begin, end]")
            var begin = self._bound()
            var end = self._bound()
            return Value.range(begin[1], begin[0], end[1], end[0])
        var inner = self.read()
        if tag == CborTags.NONE:
            if not inner.is_null():
                raise Error("CBOR: tag 6 must wrap null")
            return Value.none()
        if tag == CborTags.TABLE:
            return Value.table(_text(inner, tag))
        if tag == CborTags.RECORD_ID:
            if inner.is_string():
                # "table:key" text form; the key is taken as a string.
                var s = inner.as_string()
                var colon = s.find(":")
                if colon <= 0:
                    raise Error("CBOR: invalid record id text '" + s + "'")
                return Value.record_id(String(s[0:colon]), Value.string(String(s[colon + 1 : len(s)])))
            if not inner.is_array() or len(inner) != 2:
                raise Error("CBOR: record id must be [table, key]")
            var table = inner[0]
            var key = _record_key(inner[1])
            if table.kind == ValueKind.TABLE:
                return Value.record_id(table.as_table().name, key)
            return Value.record_id(table.as_string(), key)
        if tag == CborTags.SPEC_UUID:
            if inner.kind != ValueKind.BYTES:
                raise Error("CBOR: tag 37 must wrap 16 bytes")
            return Value.uuid(Uuid.from_bytes(inner.as_bytes()))
        if tag == CborTags.DECIMAL_STRING:
            return Value.decimal(_text(inner, tag))
        if tag == CborTags.CUSTOM_DATETIME:
            # The server always writes both; nanos may be left out.
            if not inner.is_array() or len(inner) < 1 or len(inner) > 2:
                raise Error("CBOR: tag 12 must wrap [seconds, nanos?]")
            var nanos = inner[1].as_int() if len(inner) == 2 else 0
            return Value.datetime(DateTime(inner[0].as_int(), nanos))
        if tag == CborTags.DURATION_COMPACT:
            if not inner.is_array() or len(inner) > 2:
                raise Error("CBOR: tag 14 must wrap [seconds?, nanos?]")
            var secs = inner[0].as_int() if len(inner) >= 1 else 0
            var nanos = inner[1].as_int() if len(inner) == 2 else 0
            return Value.duration(Duration(secs, nanos))
        if tag == CborTags.SET:
            if not inner.is_array():
                raise Error("CBOR: tag 56 must wrap an array")
            return Value.set(inner.items())
        if tag == CborTags.FILE_POINTER:
            if not inner.is_array() or len(inner) != 2:
                raise Error("CBOR: tag 55 must wrap [bucket, key]")
            return Value.file(inner[0].as_string(), inner[1].as_string())
        if tag == CborTags.GEOMETRY_POINT:
            if not inner.is_array() or len(inner) != 2:
                raise Error("CBOR: tag 88 must wrap [x, y]")
            return Value.point(_coord(inner[0]), _coord(inner[1]))
        if tag >= CborTags.GEOMETRY_LINE and tag <= CborTags.GEOMETRY_COLLECTION:
            if not inner.is_array():
                raise Error("CBOR: geometry tag " + String(tag) + " must wrap an array")
            var kind: String
            if tag == CborTags.GEOMETRY_LINE:
                kind = GeometryType.LINE
            elif tag == CborTags.GEOMETRY_POLYGON:
                kind = GeometryType.POLYGON
            elif tag == CborTags.GEOMETRY_MULTI_POINT:
                kind = GeometryType.MULTI_POINT
            elif tag == CborTags.GEOMETRY_MULTI_LINE:
                kind = GeometryType.MULTI_LINE
            elif tag == CborTags.GEOMETRY_MULTI_POLYGON:
                kind = GeometryType.MULTI_POLYGON
            else:
                kind = GeometryType.COLLECTION
            return Value.geometry(kind, inner.items())
        raise Error("CBOR: unsupported tag " + String(tag))


def _record_key(key: Value) -> Value:
    """A record id key holds an i64, so a sized integer key is read as a
    plain int, as the server does. Inside an array or object key the width
    is kept."""
    if key.is_sized_int():
        if key.kind == ValueKind.U64 and key.as_u64() > UInt64(Int.MAX):
            raise Error("CBOR: record id key " + key.to_string() + " is outside i64")
        return Value.integer(key.as_int())
    if key.is_sized_float():
        raise Error("CBOR: a record id key cannot be a float")
    return key.copy()


def _coord(v: Value) -> Float64:
    if v.kind == ValueKind.DECIMAL:
        return atof(v.as_decimal().value)
    return v.as_float()


def _text(v: Value, tag: Int) -> String:
    if not v.is_string():
        raise Error("CBOR: tag " + String(tag) + " must wrap a text string")
    return v.as_string()


def _utf8(b: List[UInt8]) -> String:
    return String(from_utf8=Span(b))


# ----- encoding -----------------------------------------------------------


fn _head(major: Int, value: Int, mut out: List[UInt8]):
    """A CBOR head. A negative `value` stands for the same 64 bits
    unsigned, so a u64 above Int.MAX takes the 8-byte form."""
    var mt = UInt8(major << 5)
    if value < 0:
        out.append(mt | UInt8(27))
        for shift in [56, 48, 40, 32, 24, 16, 8, 0]:
            out.append(UInt8((value >> shift) & 0xFF))
    elif value < 24:
        out.append(mt | UInt8(value))
    elif value <= 0xFF:
        out.append(mt | UInt8(24))
        out.append(UInt8(value))
    elif value <= 0xFFFF:
        out.append(mt | UInt8(25))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8(value & 0xFF))
    elif value <= 0xFFFFFFFF:
        out.append(mt | UInt8(26))
        for shift in [24, 16, 8, 0]:
            out.append(UInt8((value >> shift) & 0xFF))
    else:
        out.append(mt | UInt8(27))
        for shift in [56, 48, 40, 32, 24, 16, 8, 0]:
            out.append(UInt8((value >> shift) & 0xFF))


fn _int(n: Int, mut out: List[UInt8]):
    if n >= 0:
        _head(0, n, out)
    else:
        _head(1, -1 - n, out)


fn _float_item(f: Float64, mut out: List[UInt8]):
    """The shortest float width that holds `f` exactly, as the server
    writes floats; NaN is the canonical half-width quiet NaN."""
    if f != f:
        out.append(UInt8(0xF9))
        out.append(UInt8(0x7E))
        out.append(UInt8(0x00))
        return
    var half = f.cast[DType.float16]()
    if Float64(half) == f:
        var bits = Int(bitcast[DType.uint16](half))
        out.append(UInt8(0xF9))
        out.append(UInt8(bits >> 8))
        out.append(UInt8(bits & 0xFF))
        return
    var single = f.cast[DType.float32]()
    if Float64(single) == f:
        var bits = Int(bitcast[DType.uint32](single))
        out.append(UInt8(0xFA))
        for shift in [24, 16, 8, 0]:
            out.append(UInt8((bits >> shift) & 0xFF))
        return
    out.append(UInt8(0xFB))
    var bits = f.to_bits()
    for shift in [56, 48, 40, 32, 24, 16, 8, 0]:
        out.append(UInt8((bits >> shift) & 0xFF))


fn _text_item(s: String, mut out: List[UInt8]):
    var bytes = s.as_bytes()
    _head(3, len(bytes), out)
    for b in bytes:
        out.append(b)


def _write(v: Value, mut out: List[UInt8], cbor2: Bool):
    var kind = v.kind
    if kind == ValueKind.NONE:
        _head(6, CborTags.NONE, out)
        out.append(UInt8(0xF6))
    elif kind == ValueKind.NULL:
        out.append(UInt8(0xF6))
    elif kind == ValueKind.BOOL:
        out.append(UInt8(0xF5) if v._bool else UInt8(0xF4))
    elif kind == ValueKind.INT:
        _int(v._int, out)
    elif kind == ValueKind.FLOAT:
        _float_item(v._float, out)
    elif v.is_sized_int():
        if cbor2:
            _head(6, _sized_tag(kind), out)
            if kind == ValueKind.U64:
                _head(0, v._int, out)
            else:
                _int(v._int, out)
        elif kind == ValueKind.U64 and v._int < 0:
            # Past i64, plain cbor carries it as a decimal.
            _head(6, CborTags.DECIMAL_STRING, out)
            _text_item(String(v.as_u64()), out)
        else:
            _int(v._int, out)
    elif v.is_sized_float():
        if cbor2:
            _head(6, _sized_tag(kind), out)
        _float_item(v._float, out)
    elif kind == ValueKind.DECIMAL:
        _head(6, CborTags.DECIMAL_STRING, out)
        _text_item(v._str, out)
    elif kind == ValueKind.STRING:
        _text_item(v._str, out)
    elif kind == ValueKind.BYTES:
        _head(2, len(v._bytes), out)
        for b in v._bytes:
            out.append(b)
    elif kind == ValueKind.DURATION:
        # Trailing zero fields are dropped, as the server does.
        _head(6, CborTags.DURATION_COMPACT, out)
        if v._nanos != 0:
            _head(4, 2, out)
            _int(v._int, out)
            _int(v._nanos, out)
        elif v._int != 0:
            _head(4, 1, out)
            _int(v._int, out)
        else:
            _head(4, 0, out)
    elif kind == ValueKind.DATETIME:
        _head(6, CborTags.CUSTOM_DATETIME, out)
        _head(4, 2, out)
        _int(v._int, out)
        _int(v._nanos, out)
    elif kind == ValueKind.UUID:
        _head(6, CborTags.SPEC_UUID, out)
        var bytes = v.as_uuid().to_bytes()
        _head(2, len(bytes), out)
        for b in bytes:
            out.append(b)
    elif kind == ValueKind.ARRAY or kind == ValueKind.SET:
        if kind == ValueKind.SET:
            _head(6, CborTags.SET, out)
        _head(4, len(v._items), out)
        for item in v._items:
            _write(item, out, cbor2)
    elif kind == ValueKind.OBJECT:
        _head(5, len(v._keys), out)
        for i in range(len(v._keys)):
            _text_item(v._keys[i], out)
            _write(v._items[i], out, cbor2)
    elif kind == ValueKind.RECORD_ID:
        _head(6, CborTags.RECORD_ID, out)
        _head(4, 2, out)
        _text_item(v._str, out)
        var key = v._items[0].copy()
        if key.is_sized_int() and not (key.kind == ValueKind.U64 and key._int < 0):
            # A record id key holds an i64; the width isn't kept.
            _int(key._int, out)
        else:
            _write(key, out, cbor2)
    elif kind == ValueKind.TABLE:
        _head(6, CborTags.TABLE, out)
        _text_item(v._str, out)
    elif kind == ValueKind.FILE:
        _head(6, CborTags.FILE_POINTER, out)
        _head(4, 2, out)
        _text_item(v._str, out)
        _text_item(v._str2, out)
    elif kind == ValueKind.RANGE:
        _head(6, CborTags.RANGE, out)
        _head(4, 2, out)
        _write_bound(v._int, v._items[0], out, cbor2)
        _write_bound(v._nanos, v._items[1], out, cbor2)
    elif kind == ValueKind.GEOMETRY:
        var t = v._str
        var tag: Int
        if t == GeometryType.POINT:
            tag = CborTags.GEOMETRY_POINT
        elif t == GeometryType.LINE:
            tag = CborTags.GEOMETRY_LINE
        elif t == GeometryType.POLYGON:
            tag = CborTags.GEOMETRY_POLYGON
        elif t == GeometryType.MULTI_POINT:
            tag = CborTags.GEOMETRY_MULTI_POINT
        elif t == GeometryType.MULTI_LINE:
            tag = CborTags.GEOMETRY_MULTI_LINE
        elif t == GeometryType.MULTI_POLYGON:
            tag = CborTags.GEOMETRY_MULTI_POLYGON
        elif t == GeometryType.COLLECTION:
            tag = CborTags.GEOMETRY_COLLECTION
        else:
            raise Error("cannot encode geometry type '" + t + "'")
        _head(6, tag, out)
        _head(4, len(v._items), out)
        for item in v._items:
            _write(item, out, cbor2)
    else:
        raise Error("cannot encode a " + kind + " value")


def _write_bound(bound: Int, value: Value, mut out: List[UInt8], cbor2: Bool):
    if bound == RangeBound.UNBOUNDED:
        out.append(UInt8(0xF6))
        return
    _head(6, CborTags.BOUND_INCLUDED if bound == RangeBound.INCLUDED else CborTags.BOUND_EXCLUDED, out)
    _write(value, out, cbor2)
