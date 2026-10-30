from std.collections import List, Optional
from memory import bitcast

from .types import DateTime, Decimal, Duration, RecordId, Table, Uuid


struct ValueKind:
    """The `kind` of a `Value`. One per SurrealDB value type."""

    comptime NONE = "none"
    comptime NULL = "null"
    comptime BOOL = "bool"
    comptime INT = "int"
    comptime FLOAT = "float"
    comptime DECIMAL = "decimal"
    comptime STRING = "string"
    comptime BYTES = "bytes"
    comptime DURATION = "duration"
    comptime DATETIME = "datetime"
    comptime UUID = "uuid"
    comptime ARRAY = "array"
    comptime SET = "set"
    comptime OBJECT = "object"
    comptime RECORD_ID = "record_id"
    comptime TABLE = "table"
    comptime GEOMETRY = "geometry"
    comptime RANGE = "range"
    comptime FILE = "file"
    # Sized numbers (SurrealDB 4.0). Only cbor.2 carries them; plain cbor
    # and JSON widen them to int, float or (a u64 above Int.MAX) decimal.
    comptime I8 = "i8"
    comptime U8 = "u8"
    comptime I16 = "i16"
    comptime U16 = "u16"
    comptime I32 = "i32"
    comptime U32 = "u32"
    comptime U64 = "u64"
    comptime F16 = "f16"
    comptime F32 = "f32"


fn is_sized_int_kind(kind: String) -> Bool:
    return (
        kind == ValueKind.I8 or kind == ValueKind.U8 or kind == ValueKind.I16
        or kind == ValueKind.U16 or kind == ValueKind.I32 or kind == ValueKind.U32
        or kind == ValueKind.U64
    )


fn is_sized_float_kind(kind: String) -> Bool:
    return kind == ValueKind.F16 or kind == ValueKind.F32


fn _sized_int_range(kind: String) -> Tuple[Int, Int]:
    if kind == ValueKind.I8:
        return Tuple(-128, 127)
    if kind == ValueKind.U8:
        return Tuple(0, 255)
    if kind == ValueKind.I16:
        return Tuple(-32_768, 32_767)
    if kind == ValueKind.U16:
        return Tuple(0, 65_535)
    if kind == ValueKind.I32:
        return Tuple(-2_147_483_648, 2_147_483_647)
    if kind == ValueKind.U32:
        return Tuple(0, 4_294_967_295)
    # U64 up to Int.MAX; Value.u64 takes the rest.
    return Tuple(0, Int.MAX)


fn fits_float_kind(kind: String, f: Float64) -> Bool:
    """Whether `f` is exactly representable as an f16 or f32. NaN fits."""
    if f != f:
        return True
    if kind == ValueKind.F16:
        return Float64(f.cast[DType.float16]()) == f
    return Float64(f.cast[DType.float32]()) == f


struct RangeBound:
    """How each end of a range value is bounded."""

    comptime UNBOUNDED = 0
    comptime INCLUDED = 1
    comptime EXCLUDED = 2


struct GeometryType:
    """Values of `Value.geometry_type()`, named as in GeoJSON."""

    comptime POINT = "Point"
    comptime LINE = "LineString"
    comptime POLYGON = "Polygon"
    comptime MULTI_POINT = "MultiPoint"
    comptime MULTI_LINE = "MultiLineString"
    comptime MULTI_POLYGON = "MultiPolygon"
    comptime COLLECTION = "GeometryCollection"


struct Value(Copyable, Movable, Sized, Stringable):
    """A decoded SurrealDB value.

    `kind` is one of the `ValueKind` constants. Use the `as_*` accessors to
    read a value; each raises if the value is of another kind. Build values
    with the static constructors, or implicitly from Bool, Int, Float64,
    String and the types in `surrealdb.value`.

    `str(value)` renders the value as SurrealQL, e.g. `{ id: person:tobie,
    age: 30, score: 1.5f }`.
    """

    var kind: String
    var _bool: Bool
    # int; seconds of a datetime or duration; begin bound of a range
    var _int: Int
    # nanoseconds of a datetime or duration; end bound of a range
    var _nanos: Int
    var _float: Float64
    # string, decimal, uuid text, table name, record table, file bucket,
    # geometry type
    var _str: String
    # file key
    var _str2: String
    var _bytes: List[UInt8]
    # array/set items, object values, [record key], [range begin, range
    # end], geometry children (or [x, y] for a point)
    var _items: List[Value]
    # object keys, parallel to _items
    var _keys: List[String]

    fn __init__(out self):
        """The NONE value."""
        self.kind = ValueKind.NONE
        self._bool = False
        self._int = 0
        self._nanos = 0
        self._float = 0.0
        self._str = String("")
        self._str2 = String("")
        self._bytes = List[UInt8]()
        self._items = List[Value]()
        self._keys = List[String]()

    @implicit
    fn __init__(out self, b: Bool):
        self = Value.boolean(b)

    @implicit
    fn __init__(out self, n: Int):
        self = Value.integer(n)

    @implicit
    fn __init__(out self, f: Float64):
        self = Value.float(f)

    @implicit
    fn __init__(out self, s: String):
        self = Value.string(s)

    @implicit
    fn __init__(out self, d: Duration):
        self = Value.duration(d)

    @implicit
    fn __init__(out self, d: DateTime):
        self = Value.datetime(d)

    @implicit
    fn __init__(out self, u: Uuid):
        self = Value.uuid(u)

    @implicit
    fn __init__(out self, r: RecordId):
        self = Value.record_id(r.table.name, Value.string(r.id))

    @implicit
    fn __init__(out self, t: Table):
        self = Value.table(t.name)

    # ----- constructors -------------------------------------------------

    @staticmethod
    fn none() -> Value:
        return Value()

    @staticmethod
    fn null() -> Value:
        var v = Value()
        v.kind = ValueKind.NULL
        return v^

    @staticmethod
    fn boolean(b: Bool) -> Value:
        var v = Value()
        v.kind = ValueKind.BOOL
        v._bool = b
        return v^

    @staticmethod
    fn integer(n: Int) -> Value:
        var v = Value()
        v.kind = ValueKind.INT
        v._int = n
        return v^

    @staticmethod
    fn float(f: Float64) -> Value:
        var v = Value()
        v.kind = ValueKind.FLOAT
        v._float = f
        return v^

    @staticmethod
    def sized_int(kind: String, n: Int) -> Value:
        """A sized integer: `kind` is `ValueKind.I8`, `U8`, `I16`, `U16`,
        `I32`, `U32` or `U64`. Raises when `n` is outside the kind's range.
        For a u64 above Int.MAX use `Value.u64`."""
        if not is_sized_int_kind(kind):
            raise Error("'" + kind + "' is not a sized integer kind")
        var bounds = _sized_int_range(kind)
        if n < bounds[0] or n > bounds[1]:
            raise Error("integer " + String(n) + " is outside the " + kind + " range")
        var v = Value()
        v.kind = kind
        v._int = n
        return v^

    @staticmethod
    fn u64(n: UInt64) -> Value:
        """A u64, including values above Int.MAX."""
        var v = Value()
        v.kind = ValueKind.U64
        # Kept as the same 64 bits; above Int.MAX that reads as negative.
        v._int = Int(bitcast[DType.int64](n))
        return v^

    @staticmethod
    def sized_float(kind: String, f: Float64) -> Value:
        """A sized float: `kind` is `ValueKind.F16` or `F32`. Raises unless
        the kind holds `f` exactly; round with `Float16(f)` or `Float32(f)`
        first."""
        if not is_sized_float_kind(kind):
            raise Error("'" + kind + "' is not a sized float kind")
        if not fits_float_kind(kind, f):
            raise Error("float " + String(f) + " cannot be losslessly represented as " + kind)
        var v = Value()
        v.kind = kind
        v._float = f
        return v^

    @staticmethod
    fn decimal(text: String) -> Value:
        """A decimal, kept as its exact text, e.g. `"1.25"`."""
        var v = Value()
        v.kind = ValueKind.DECIMAL
        v._str = text
        return v^

    @staticmethod
    fn string(s: String) -> Value:
        var v = Value()
        v.kind = ValueKind.STRING
        v._str = s
        return v^

    @staticmethod
    fn bytes(b: List[UInt8]) -> Value:
        var v = Value()
        v.kind = ValueKind.BYTES
        v._bytes = b.copy()
        return v^

    @staticmethod
    fn duration(d: Duration) -> Value:
        var v = Value()
        v.kind = ValueKind.DURATION
        v._int = d.seconds
        v._nanos = d.nanos
        return v^

    @staticmethod
    fn datetime(d: DateTime) -> Value:
        var v = Value()
        v.kind = ValueKind.DATETIME
        v._int = d.seconds
        v._nanos = d.nanos
        return v^

    @staticmethod
    fn uuid(u: Uuid) -> Value:
        var v = Value()
        v.kind = ValueKind.UUID
        v._str = u.value
        return v^

    @staticmethod
    fn array(items: List[Value] = List[Value]()) -> Value:
        var v = Value()
        v.kind = ValueKind.ARRAY
        v._items = items.copy()
        return v^

    @staticmethod
    fn set(items: List[Value] = List[Value]()) -> Value:
        var v = Value()
        v.kind = ValueKind.SET
        # A set holds each value once.
        for item in items:
            if not v._has_item(item):
                v._items.append(item.copy())
        return v^

    @staticmethod
    fn object() -> Value:
        """An empty object; add fields with `put`."""
        var v = Value()
        v.kind = ValueKind.OBJECT
        return v^

    @staticmethod
    fn record_id(table: String, key: Value) -> Value:
        """A record id. `key` is a string, int, uuid, array, object or range."""
        var v = Value()
        v.kind = ValueKind.RECORD_ID
        v._str = table
        v._items.append(key.copy())
        return v^

    @staticmethod
    fn table(name: String) -> Value:
        var v = Value()
        v.kind = ValueKind.TABLE
        v._str = name
        return v^

    @staticmethod
    fn file(bucket: String, key: String) -> Value:
        var v = Value()
        v.kind = ValueKind.FILE
        v._str = bucket
        v._str2 = key
        return v^

    @staticmethod
    fn range(
        begin: Value,
        begin_bound: Int,
        end: Value,
        end_bound: Int,
    ) -> Value:
        """A range. Each bound is a `RangeBound` constant; the matching value
        is ignored when the bound is UNBOUNDED."""
        var v = Value()
        v.kind = ValueKind.RANGE
        v._int = begin_bound
        v._nanos = end_bound
        # An unbounded end holds NONE, so the ignored value can't make two
        # equal ranges differ.
        v._items.append(Value.none() if begin_bound == RangeBound.UNBOUNDED else begin.copy())
        v._items.append(Value.none() if end_bound == RangeBound.UNBOUNDED else end.copy())
        return v^

    @staticmethod
    fn point(x: Float64, y: Float64) -> Value:
        """A geometry point (longitude, latitude)."""
        var v = Value()
        v.kind = ValueKind.GEOMETRY
        v._str = GeometryType.POINT
        v._items.append(Value.float(x))
        v._items.append(Value.float(y))
        return v^

    @staticmethod
    fn geometry(geometry_type: String, children: List[Value]) -> Value:
        """A non-point geometry. `children` are the points of a line or
        multipoint, the lines of a polygon or multiline, the polygons of a
        multipolygon, or the geometries of a collection."""
        var v = Value()
        v.kind = ValueKind.GEOMETRY
        v._str = geometry_type
        v._items = children.copy()
        return v^

    # ----- kind checks --------------------------------------------------

    fn is_none(self) -> Bool:
        return self.kind == ValueKind.NONE

    fn is_null(self) -> Bool:
        return self.kind == ValueKind.NULL

    fn is_nullish(self) -> Bool:
        """True for NONE and NULL."""
        return self.is_none() or self.is_null()

    fn is_bool(self) -> Bool:
        return self.kind == ValueKind.BOOL

    fn is_int(self) -> Bool:
        return self.kind == ValueKind.INT

    fn is_float(self) -> Bool:
        return self.kind == ValueKind.FLOAT

    fn is_number(self) -> Bool:
        return (
            self.is_int() or self.is_float() or self.kind == ValueKind.DECIMAL
            or self.is_sized_int() or self.is_sized_float()
        )

    fn is_sized_int(self) -> Bool:
        """True for i8, u8, i16, u16, i32, u32 and u64."""
        return is_sized_int_kind(self.kind)

    fn is_sized_float(self) -> Bool:
        """True for f16 and f32."""
        return is_sized_float_kind(self.kind)

    fn is_string(self) -> Bool:
        return self.kind == ValueKind.STRING

    fn is_array(self) -> Bool:
        return self.kind == ValueKind.ARRAY

    fn is_object(self) -> Bool:
        return self.kind == ValueKind.OBJECT

    fn is_record_id(self) -> Bool:
        return self.kind == ValueKind.RECORD_ID

    # ----- accessors ----------------------------------------------------

    def _expect(self, kind: String):
        if self.kind != kind:
            raise Error("expected a " + kind + " value, got " + self.kind)

    def as_bool(self) -> Bool:
        self._expect(ValueKind.BOOL)
        return self._bool

    def as_int(self) -> Int:
        """The value of an int or a sized integer. Raises for a u64 above
        Int.MAX; read that with `as_u64`."""
        if self.is_sized_int():
            if self._int < 0 and self.kind == ValueKind.U64:
                raise Error("u64 " + String(self.as_u64()) + " does not fit in an Int; use as_u64()")
            return self._int
        self._expect(ValueKind.INT)
        return self._int

    def as_u64(self) -> UInt64:
        """The value of a u64, or of any other integer that isn't negative."""
        if self.kind == ValueKind.U64:
            return bitcast[DType.uint64](Int64(self._int))
        var n = self.as_int()
        if n < 0:
            raise Error("integer " + String(n) + " is negative, so not a u64")
        return UInt64(n)

    def as_float(self) -> Float64:
        """The value of a float or sized float, or of an integer converted
        to a float."""
        if self.kind == ValueKind.INT:
            return Float64(self._int)
        if self.kind == ValueKind.U64:
            return Float64(self.as_u64())
        if self.is_sized_int():
            return Float64(self._int)
        if self.is_sized_float():
            return self._float
        self._expect(ValueKind.FLOAT)
        return self._float

    def as_decimal(self) -> Decimal:
        self._expect(ValueKind.DECIMAL)
        return Decimal(self._str)

    def as_string(self) -> String:
        self._expect(ValueKind.STRING)
        return self._str

    def as_bytes(self) -> List[UInt8]:
        self._expect(ValueKind.BYTES)
        return self._bytes.copy()

    def as_duration(self) -> Duration:
        self._expect(ValueKind.DURATION)
        return Duration(self._int, self._nanos)

    def as_datetime(self) -> DateTime:
        self._expect(ValueKind.DATETIME)
        return DateTime(self._int, self._nanos)

    def as_uuid(self) -> Uuid:
        self._expect(ValueKind.UUID)
        return Uuid(self._str)

    def as_table(self) -> Table:
        self._expect(ValueKind.TABLE)
        return Table(self._str)

    def as_record_id(self) -> RecordId:
        """The record id with its key as text: a string key as-is, any
        other key as SurrealQL. Use `record_key()` for the typed key."""
        self._expect(ValueKind.RECORD_ID)
        var key = self._items[0].copy()
        if key.kind == ValueKind.STRING:
            return RecordId(self._str, key._str)
        return RecordId(self._str, key.to_string())

    def record_table(self) -> String:
        self._expect(ValueKind.RECORD_ID)
        return self._str

    def record_key(self) -> Value:
        self._expect(ValueKind.RECORD_ID)
        return self._items[0].copy()

    def file_bucket(self) -> String:
        self._expect(ValueKind.FILE)
        return self._str

    def file_key(self) -> String:
        self._expect(ValueKind.FILE)
        return self._str2

    def geometry_type(self) -> String:
        self._expect(ValueKind.GEOMETRY)
        return self._str

    def range_begin(self) -> Tuple[Int, Value]:
        """(RangeBound, value) for the start of a range."""
        self._expect(ValueKind.RANGE)
        return Tuple(self._int, self._items[0].copy())

    def range_end(self) -> Tuple[Int, Value]:
        """(RangeBound, value) for the end of a range."""
        self._expect(ValueKind.RANGE)
        return Tuple(self._nanos, self._items[1].copy())

    def items(self) -> List[Value]:
        """The items of an array or set, the values of an object, or the
        children of a geometry."""
        if (
            self.kind != ValueKind.ARRAY
            and self.kind != ValueKind.SET
            and self.kind != ValueKind.OBJECT
            and self.kind != ValueKind.GEOMETRY
        ):
            raise Error("expected an array, set, object or geometry, got " + self.kind)
        return self._items.copy()

    def keys(self) -> List[String]:
        self._expect(ValueKind.OBJECT)
        return self._keys.copy()

    fn __len__(self) -> Int:
        """Items in an array or set, fields in an object, characters in a
        string's UTF-8 bytes, otherwise 0."""
        if self.kind == ValueKind.STRING:
            return len(self._str)
        if self.kind == ValueKind.BYTES:
            return len(self._bytes)
        return len(self._items)

    def __getitem__(self, index: Int) -> Value:
        if self.kind != ValueKind.ARRAY and self.kind != ValueKind.SET:
            raise Error("cannot index a " + self.kind + " value by position")
        var i = index
        if i < 0:
            i += len(self._items)
        if i < 0 or i >= len(self._items):
            raise Error("index " + String(index) + " out of range")
        return self._items[i].copy()

    def __getitem__(self, key: String) -> Value:
        var found = self.get(key)
        if not found:
            raise Error("object has no field '" + key + "'")
        return found.value().copy()

    def get(self, key: String) -> Optional[Value]:
        """The field `key` of an object, or None if absent."""
        self._expect(ValueKind.OBJECT)
        for i in range(len(self._keys)):
            if self._keys[i] == key:
                return Optional(self._items[i].copy())
        return None

    fn contains(self, key: String) -> Bool:
        if self.kind != ValueKind.OBJECT:
            return False
        for k in self._keys:
            if k == key:
                return True
        return False

    # ----- mutation -----------------------------------------------------

    def put(mut self, key: String, value: Value):
        """Sets field `key` of an object, replacing any existing value."""
        self._expect(ValueKind.OBJECT)
        for i in range(len(self._keys)):
            if self._keys[i] == key:
                self._items[i] = value.copy()
                return
        self._keys.append(key)
        self._items.append(value.copy())

    def remove(mut self, key: String) -> Bool:
        """Removes field `key` of an object. Returns whether it was present."""
        self._expect(ValueKind.OBJECT)
        for i in range(len(self._keys)):
            if self._keys[i] == key:
                _ = self._keys.pop(i)
                _ = self._items.pop(i)
                return True
        return False

    def append(mut self, value: Value):
        """Appends to an array, or adds to a set if not already in it."""
        if self.kind != ValueKind.ARRAY and self.kind != ValueKind.SET:
            raise Error("cannot append to a " + self.kind + " value")
        if self.kind == ValueKind.SET and self._has_item(value):
            return
        self._items.append(value.copy())

    fn _has_item(self, value: Value) -> Bool:
        for item in self._items:
            if item == value:
                return True
        return False

    # ----- comparison ---------------------------------------------------

    fn __eq__(self, other: Value) -> Bool:
        if self.kind != other.kind:
            return False
        if self.kind == ValueKind.NONE or self.kind == ValueKind.NULL:
            return True
        if self.kind == ValueKind.BOOL:
            return self._bool == other._bool
        if self.kind == ValueKind.FLOAT or self.is_sized_float():
            return self._float == other._float
        if self.kind == ValueKind.BYTES:
            if len(self._bytes) != len(other._bytes):
                return False
            for i in range(len(self._bytes)):
                if self._bytes[i] != other._bytes[i]:
                    return False
            return True
        if (
            self._int != other._int
            or self._nanos != other._nanos
            or self._str != other._str
            or self._str2 != other._str2
            or len(self._items) != len(other._items)
            or len(self._keys) != len(other._keys)
        ):
            return False
        if self.kind == ValueKind.OBJECT:
            # Field order carries no meaning: match fields by name.
            for i in range(len(self._keys)):
                var found = False
                for j in range(len(other._keys)):
                    if other._keys[j] == self._keys[i]:
                        found = self._items[i] == other._items[j]
                        break
                if not found:
                    return False
            return True
        if self.kind == ValueKind.SET:
            # Members carry no order; the server may send its own.
            for item in self._items:
                if not other._has_item(item):
                    return False
            for item in other._items:
                if not self._has_item(item):
                    return False
            return True
        for i in range(len(self._items)):
            if not (self._items[i] == other._items[i]):
                return False
        return True

    fn __ne__(self, other: Value) -> Bool:
        return not (self == other)

    # ----- rendering ----------------------------------------------------

    fn __str__(self) -> String:
        return self.to_string()

    fn to_string(self) -> String:
        """Renders the value as SurrealQL."""
        var out = String("")
        self._write_sql(out)
        return out^

    fn _write_sql(self, mut out: String):
        if self.kind == ValueKind.NONE:
            out += "NONE"
        elif self.kind == ValueKind.NULL:
            out += "NULL"
        elif self.kind == ValueKind.BOOL:
            out += "true" if self._bool else "false"
        elif self.kind == ValueKind.INT:
            out += String(self._int)
        elif self.kind == ValueKind.FLOAT:
            out += _format_float(self._float)
        elif self.kind == ValueKind.U64:
            out += String(bitcast[DType.uint64](Int64(self._int))) + "u64"
        elif self.is_sized_int():
            out += String(self._int) + self.kind
        elif self.is_sized_float():
            var f = self._float
            if f != f or f == Float64.MAX * 2 or f == -Float64.MAX * 2:
                # As the server writes them: there's no suffixed literal.
                out += "<" + self.kind + ">" + _format_float(f)
            else:
                out += _format_coord(f) + self.kind
        elif self.kind == ValueKind.DECIMAL:
            out += self._str + "dec"
        elif self.kind == ValueKind.STRING:
            out += quote_string(self._str)
        elif self.kind == ValueKind.BYTES:
            out += 'b"'
            for b in self._bytes:
                out += _hex_byte(b)
            out += '"'
        elif self.kind == ValueKind.DURATION:
            out += format_duration(self._int, self._nanos)
        elif self.kind == ValueKind.DATETIME:
            out += "d'" + format_datetime(self._int, self._nanos) + "'"
        elif self.kind == ValueKind.UUID:
            out += "u'" + self._str + "'"
        elif self.kind == ValueKind.ARRAY:
            out += "["
            for i in range(len(self._items)):
                if i > 0:
                    out += ", "
                self._items[i]._write_sql(out)
            out += "]"
        elif self.kind == ValueKind.SET:
            # As the server renders sets: {,}  {a,}  {a, b}
            out += "{"
            if len(self._items) == 0:
                out += ","
            for i in range(len(self._items)):
                if i > 0:
                    out += ", "
                self._items[i]._write_sql(out)
            if len(self._items) == 1:
                out += ","
            out += "}"
        elif self.kind == ValueKind.OBJECT:
            if len(self._keys) == 0:
                out += "{}"
                return
            out += "{ "
            for i in range(len(self._keys)):
                if i > 0:
                    out += ", "
                out += _object_key(self._keys[i]) + ": "
                self._items[i]._write_sql(out)
            out += " }"
        elif self.kind == ValueKind.RECORD_ID:
            out += escape_ident(self._str) + ":"
            var key = self._items[0].copy()
            if key.kind == ValueKind.STRING:
                out += escape_ident(key._str)
            else:
                key._write_sql(out)
        elif self.kind == ValueKind.TABLE:
            out += escape_ident(self._str)
        elif self.kind == ValueKind.FILE:
            out += 'f"' + self._str + ":" + self._str2 + '"'
        elif self.kind == ValueKind.RANGE:
            if self._int != RangeBound.UNBOUNDED:
                self._items[0]._write_sql(out)
                if self._int == RangeBound.EXCLUDED:
                    out += ">"
            out += ".."
            if self._nanos != RangeBound.UNBOUNDED:
                if self._nanos == RangeBound.INCLUDED:
                    out += "="
                self._items[1]._write_sql(out)
        elif self.kind == ValueKind.GEOMETRY:
            if self._str == GeometryType.POINT:
                out += "(" + _format_coord(self._items[0]._float) + ", "
                out += _format_coord(self._items[1]._float) + ")"
            elif self._str == GeometryType.COLLECTION:
                out += "{ type: 'GeometryCollection', geometries: ["
                for i in range(len(self._items)):
                    if i > 0:
                        out += ", "
                    self._items[i]._write_sql(out)
                out += "] }"
            else:
                out += "{ type: '" + self._str + "', coordinates: "
                self._write_coordinates(out)
                out += " }"
        else:
            out += "<" + self.kind + ">"

    fn _write_coordinates(self, mut out: String):
        if self._str == GeometryType.POINT:
            out += "[" + _format_coord(self._items[0]._float) + ", "
            out += _format_coord(self._items[1]._float) + "]"
            return
        out += "["
        for i in range(len(self._items)):
            if i > 0:
                out += ", "
            self._items[i]._write_coordinates(out)
        out += "]"


# ----- SurrealQL text helpers ---------------------------------------------


# Words the SurrealQL parser may read as keywords where an identifier is
# expected; quoted like the server's own formatter does
# (surrealdb/common/src/keywords.rs).
comptime _RESERVED = (
    "|ALTER|BEGIN|BREAK|CANCEL|COMMIT|CONTINUE|CREATE|DEFINE|DELETE|FOR|IF"
    "|INFO|INSERT|KILL|LIVE|OPTION|REBUILD|RETURN|RELATE|REMOVE|SELECT|LET"
    "|SHOW|SLEEP|THROW|UPDATE|UPSERT|USE|DIFF|RAND|NONE|NULL|AFTER|BEFORE"
    "|VALUE|BY|ALL|TRUE|FALSE|WHERE|TABLE|TB|SEQUENCE|FUNCTION|"
)


fn _is_reserved(name: String) -> Bool:
    # Only called for names of letters, digits and `_`, so `|` can't occur.
    return String(_RESERVED).find("|" + name.upper() + "|") >= 0


fn _is_ident_byte(c: Int) -> Bool:
    return (
        (c >= 0x30 and c <= 0x39)
        or (c >= 0x41 and c <= 0x5A)
        or (c >= 0x61 and c <= 0x7A)
        or c == 0x5F
    )


fn escape_ident(name: String) -> String:
    """Renders `name` as a SurrealQL identifier: bare when it is made only of
    ASCII letters, digits and `_` and does not start with a digit, otherwise
    in backticks with `` ` `` and `\\` escaped."""
    var bytes = name.as_bytes()
    var simple = len(bytes) > 0 and (Int(bytes[0]) < 0x30 or Int(bytes[0]) > 0x39)
    for b in bytes:
        if not _is_ident_byte(Int(b)):
            simple = False
    if simple and not _is_reserved(name):
        return name
    var out = String("`")
    var start = 0
    for i in range(len(bytes)):
        var c = Int(bytes[i])
        if c == 0x60 or c == 0x5C:
            out += String(name[start:i]) + "\\"
            start = i
    out += String(name[start:len(bytes)])
    out += "`"
    return out^


fn quote_string(s: String) -> String:
    """Renders `s` as a single-quoted SurrealQL string literal."""
    var out = String("'")
    var bytes = s.as_bytes()
    var start = 0
    for i in range(len(bytes)):
        var c = Int(bytes[i])
        var esc = String("")
        if c == 0x27:
            esc = "\\'"
        elif c == 0x5C:
            esc = "\\\\"
        elif c == 0x0A:
            esc = "\\n"
        elif c == 0x0D:
            esc = "\\r"
        elif c == 0x09:
            esc = "\\t"
        elif c == 0x00:
            esc = "\\0"
        if len(esc) > 0:
            out += String(s[start:i])
            out += esc
            start = i + 1
    out += String(s[start:len(bytes)])
    out += "'"
    return out^


fn _object_key(key: String) -> String:
    var bytes = key.as_bytes()
    var simple = len(bytes) > 0
    for b in bytes:
        if not _is_ident_byte(Int(b)):
            simple = False
    if simple:
        return key
    return quote_string(key)


fn _hex_byte(b: UInt8) -> String:
    comptime digits = "0123456789ABCDEF"
    var n = Int(b)
    return String(digits[n >> 4 : (n >> 4) + 1]) + String(digits[n & 15 : (n & 15) + 1])


fn _format_float(f: Float64) -> String:
    if f != f:
        return "NaN"
    if f == Float64.MAX * 2:
        return "Infinity"
    if f == -Float64.MAX * 2:
        return "-Infinity"
    return _format_coord(f) + "f"


fn _format_coord(f: Float64) -> String:
    var s = String(f)
    if s.endswith(".0"):
        return String(s[0 : len(s) - 2])
    return s^


fn _pad(n: Int, width: Int) -> String:
    var s = String(n)
    while len(s) < width:
        s = "0" + s
    return s^


fn format_duration(seconds: Int, nanos: Int) -> String:
    """SurrealQL duration text, e.g. `1h30m1s500ms`; zero is `0ns`."""
    if seconds == 0 and nanos == 0:
        return "0ns"
    var out = String("")
    var secs = seconds
    var units = List[Tuple[Int, String]]()
    units.append((31_536_000, "y"))
    units.append((604_800, "w"))
    units.append((86_400, "d"))
    units.append((3_600, "h"))
    units.append((60, "m"))
    units.append((1, "s"))
    for u in units:
        var n = secs // u[0]
        if n > 0:
            out += String(n) + u[1]
            secs -= n * u[0]
    var ns = nanos
    var sub = List[Tuple[Int, String]]()
    sub.append((1_000_000, "ms"))
    sub.append((1_000, "µs"))
    sub.append((1, "ns"))
    for u in sub:
        var n = ns // u[0]
        if n > 0:
            out += String(n) + u[1]
            ns -= n * u[0]
    return out^


fn _civil_from_days(days: Int) -> Tuple[Int, Int, Int]:
    # Howard Hinnant's algorithm; `//` floors, so negative days work.
    var z = days + 719_468
    var era = z // 146_097
    var doe = z - era * 146_097
    var yoe = (doe - doe // 1_460 + doe // 36_524 - doe // 146_096) // 365
    var y = yoe + era * 400
    var doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    var mp = (5 * doy + 2) // 153
    var d = doy - (153 * mp + 2) // 5 + 1
    var m = mp + 3 if mp < 10 else mp - 9
    if m <= 2:
        y += 1
    return Tuple(y, m, d)


fn _days_in_month(year: Int, month: Int) -> Int:
    if month == 2:
        var leap = (year % 4 == 0 and year % 100 != 0) or year % 400 == 0
        return 29 if leap else 28
    if month == 4 or month == 6 or month == 9 or month == 11:
        return 30
    return 31


fn days_from_civil(year: Int, month: Int, day: Int) -> Int:
    """Days since 1970-01-01 for a proleptic Gregorian date."""
    var y = year - 1 if month <= 2 else year
    var era = y // 400
    var yoe = y - era * 400
    var mp = month - 3 if month > 2 else month + 9
    var doy = (153 * mp + 2) // 5 + day - 1
    var doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146_097 + doe - 719_468


fn format_datetime(seconds: Int, nanos: Int) -> String:
    """RFC 3339 in UTC, e.g. `2024-02-29T12:00:00.5Z`."""
    var days = seconds // 86_400
    var rem = seconds - days * 86_400
    var ymd = _civil_from_days(days)
    var out = _pad(ymd[0], 4) + "-" + _pad(ymd[1], 2) + "-" + _pad(ymd[2], 2)
    out += "T" + _pad(rem // 3_600, 2) + ":" + _pad((rem % 3_600) // 60, 2)
    out += ":" + _pad(rem % 60, 2)
    if nanos > 0:
        var frac = _pad(nanos, 9)
        while frac.endswith("0"):
            frac = String(frac[0 : len(frac) - 1])
        out += "." + frac
    out += "Z"
    return out^


def parse_datetime(text: String) -> DateTime:
    """Parses RFC 3339 text such as `2024-02-29T12:00:00.5+01:00`, the form
    carried by CBOR tag 0."""
    var b = text.as_bytes()
    var n = len(b)

    @parameter
    fn digits(start: Int, count: Int) raises -> Int:
        if start + count > n:
            raise Error("invalid datetime: " + text)
        var v = 0
        for i in range(start, start + count):
            var c = Int(b[i])
            if c < 0x30 or c > 0x39:
                raise Error("invalid datetime: " + text)
            v = v * 10 + (c - 0x30)
        return v

    @parameter
    fn expect(at: Int, c: Int) raises:
        if at >= n or Int(b[at]) != c:
            raise Error("invalid datetime: " + text)

    if n < 20:
        raise Error("invalid datetime: " + text)
    expect(4, 0x2D)  # '-'
    expect(7, 0x2D)
    if Int(b[10]) != 0x54 and Int(b[10]) != 0x74:  # 'T' / 't'
        raise Error("invalid datetime: " + text)
    expect(13, 0x3A)  # ':'
    expect(16, 0x3A)
    var year = digits(0, 4)
    var month = digits(5, 2)
    var day = digits(8, 2)
    var hour = digits(11, 2)
    var minute = digits(14, 2)
    var second = digits(17, 2)
    var i = 19
    var nanos = 0
    if i < n and Int(b[i]) == 0x2E:  # '.'
        i += 1
        var frac_start = i
        var scale = 100_000_000
        while i < n and Int(b[i]) >= 0x30 and Int(b[i]) <= 0x39:
            nanos += (Int(b[i]) - 0x30) * scale
            scale //= 10
            i += 1
        if i == frac_start:
            raise Error("invalid datetime: no digits after '.' in " + text)
    var offset = 0
    if i < n and (Int(b[i]) == 0x5A or Int(b[i]) == 0x7A):  # 'Z' / 'z'
        i += 1
    elif i < n and (Int(b[i]) == 0x2B or Int(b[i]) == 0x2D):  # '+' / '-'
        var sign = 1 if Int(b[i]) == 0x2B else -1
        expect(i + 3, 0x3A)
        var offset_hours = digits(i + 1, 2)
        var offset_minutes = digits(i + 4, 2)
        if offset_hours > 23 or offset_minutes > 59:
            raise Error("invalid datetime: " + text)
        offset = sign * (offset_hours * 3_600 + offset_minutes * 60)
        i += 6
    else:
        raise Error("invalid datetime: " + text)
    if i != n:
        raise Error("invalid datetime: " + text)
    # Reject out-of-range fields rather than normalising them into another
    # instant. A second of 60 is a leap second, which RFC 3339 allows.
    if (
        month < 1 or month > 12 or day < 1 or day > _days_in_month(year, month)
        or hour > 23 or minute > 59 or second > 60
    ):
        raise Error("invalid datetime: " + text)
    var secs = days_from_civil(year, month, day) * 86_400
    secs += hour * 3_600 + minute * 60 + second - offset
    return DateTime(secs, nanos)
