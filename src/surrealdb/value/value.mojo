# `SurrealValue`: the one value model the SDK decodes into and encodes from.
#
# This mirrors the value set of `@surrealdb/sqon` (the codec package behind
# surrealdb.js v2): every SurrealQL value has exactly one representation here,
# so a decoded response is a tree you can walk rather than a rendered string.
#
# Shape notes:
#
#  * Mojo 1.0 has no enums and no recursive `Variant`, so the tree is a tagged
#    struct: `kind` selects which fields carry meaning. Unused fields stay at
#    their zero value.
#  * A self-referential field (`List[Self]`) makes `Deinitable` conformance a
#    cycle, so the explicit `__deinit__` below is load-bearing -- without it
#    the struct does not compile. See `_bytes.mojo` for the other Mojo 1.0
#    sharp edge this module has to work around.
#
# Composite payloads reuse `items` rather than adding a field per kind:
#
#   RECORD_ID       text = table,  items[0] = id
#   RANGE           items[0] = begin, items[1] = end, int_val = bound flags
#   FILE            text = bucket, text2 = key
#   OBJECT          keys[i] -> values[i]
#   ARRAY / SET     items
#   GEOMETRY_POINT  float_val = longitude, float2 = latitude
#   GEOMETRY_*      items = sub-geometries

from std.collections import Dict, List, Optional


struct ValueKind:
    """Tag for `SurrealValue`. `NONE` and `NULL` are distinct in SurrealQL."""

    comptime NULL = 0
    comptime NONE = 1
    comptime BOOL = 2
    comptime INT = 3
    comptime FLOAT = 4
    comptime DECIMAL = 5
    comptime STRING = 6
    comptime BYTES = 7
    comptime ARRAY = 8
    comptime OBJECT = 9
    comptime SET = 10
    comptime DATETIME = 11
    comptime DURATION = 12
    comptime UUID = 13
    comptime RECORD_ID = 14
    comptime TABLE = 15
    comptime FILE = 16
    comptime FUTURE = 17
    comptime RANGE = 18
    comptime GEOMETRY_POINT = 19
    comptime GEOMETRY_LINE = 20
    comptime GEOMETRY_POLYGON = 21
    comptime GEOMETRY_MULTI_POINT = 22
    comptime GEOMETRY_MULTI_LINE = 23
    comptime GEOMETRY_MULTI_POLYGON = 24
    comptime GEOMETRY_COLLECTION = 25

    @staticmethod
    def name(kind: Int) -> String:
        if kind == ValueKind.NULL:
            return "null"
        if kind == ValueKind.NONE:
            return "none"
        if kind == ValueKind.BOOL:
            return "bool"
        if kind == ValueKind.INT:
            return "int"
        if kind == ValueKind.FLOAT:
            return "float"
        if kind == ValueKind.DECIMAL:
            return "decimal"
        if kind == ValueKind.STRING:
            return "string"
        if kind == ValueKind.BYTES:
            return "bytes"
        if kind == ValueKind.ARRAY:
            return "array"
        if kind == ValueKind.OBJECT:
            return "object"
        if kind == ValueKind.SET:
            return "set"
        if kind == ValueKind.DATETIME:
            return "datetime"
        if kind == ValueKind.DURATION:
            return "duration"
        if kind == ValueKind.UUID:
            return "uuid"
        if kind == ValueKind.RECORD_ID:
            return "record"
        if kind == ValueKind.TABLE:
            return "table"
        if kind == ValueKind.FILE:
            return "file"
        if kind == ValueKind.FUTURE:
            return "future"
        if kind == ValueKind.RANGE:
            return "range"
        return "geometry"


struct BoundFlag:
    """Bit flags packed into `SurrealValue.int_val` for `RANGE`."""

    comptime BEGIN_PRESENT = 1
    comptime BEGIN_INCLUSIVE = 2
    comptime END_PRESENT = 4
    comptime END_INCLUSIVE = 8


struct SurrealValue(Copyable, Movable, Deinitable, Sized, Equatable, Writable):
    var kind: Int
    var bool_val: Bool
    var int_val: Int
    var float_val: Float64
    var float2: Float64
    var seconds: Int
    var nanos: Int
    var text: String
    var text2: String
    var bytes: List[UInt8]
    var items: List[SurrealValue]
    var keys: List[String]
    var values: List[SurrealValue]

    # `Deinitable` is resolved structurally, so the `List[Self]` fields above
    # make the conformance circular. An explicit destructor breaks the cycle.
    def __deinit__(deinit self):
        pass

    def __init__(out self):
        self.kind = ValueKind.NULL
        self.bool_val = False
        self.int_val = 0
        self.float_val = 0.0
        self.float2 = 0.0
        self.seconds = 0
        self.nanos = 0
        self.text = ""
        self.text2 = ""
        self.bytes = List[UInt8]()
        self.items = List[SurrealValue]()
        self.keys = List[String]()
        self.values = List[SurrealValue]()

    # ----- constructors ---------------------------------------------------

    @staticmethod
    def null() -> SurrealValue:
        return SurrealValue()

    @staticmethod
    def none() -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.NONE
        return v^

    @staticmethod
    def boolean(b: Bool) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.BOOL
        v.bool_val = b
        return v^

    @staticmethod
    def integer(n: Int) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.INT
        v.int_val = n
        return v^

    @staticmethod
    def floating(f: Float64) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.FLOAT
        v.float_val = f
        return v^

    @staticmethod
    def decimal(text: String) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.DECIMAL
        v.text = text
        return v^

    @staticmethod
    def string(s: String) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.STRING
        v.text = s
        return v^

    @staticmethod
    def raw_bytes(var b: List[UInt8]) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.BYTES
        v.bytes = b^
        return v^

    @staticmethod
    def array(var items: List[SurrealValue]) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.ARRAY
        v.items = items^
        return v^

    @staticmethod
    def empty_array() -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.ARRAY
        return v^

    @staticmethod
    def set_of(var items: List[SurrealValue]) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.SET
        v.items = items^
        return v^

    @staticmethod
    def object() -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.OBJECT
        return v^

    @staticmethod
    def datetime(seconds: Int, nanos: Int = 0) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.DATETIME
        v.seconds = seconds
        v.nanos = nanos
        return v^

    @staticmethod
    def duration(seconds: Int, nanos: Int = 0) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.DURATION
        v.seconds = seconds
        v.nanos = nanos
        return v^

    @staticmethod
    def uuid(text: String) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.UUID
        v.text = text
        return v^

    @staticmethod
    def table(name: String) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.TABLE
        v.text = name
        return v^

    @staticmethod
    def record(table: String, var id: SurrealValue) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.RECORD_ID
        v.text = table
        v.items.append(id^)
        return v^

    @staticmethod
    def record_str(table: String, id: String) -> SurrealValue:
        return SurrealValue.record(table, SurrealValue.string(id))

    @staticmethod
    def file(bucket: String, key: String) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.FILE
        v.text = bucket
        v.text2 = key
        return v^

    @staticmethod
    def future(body: String) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.FUTURE
        v.text = body
        return v^

    @staticmethod
    def point(longitude: Float64, latitude: Float64) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.GEOMETRY_POINT
        v.float_val = longitude
        v.float2 = latitude
        return v^

    @staticmethod
    def geometry(kind: Int, var parts: List[SurrealValue]) -> SurrealValue:
        var v = SurrealValue()
        v.kind = kind
        v.items = parts^
        return v^

    @staticmethod
    def range(
        var begin: Optional[SurrealValue],
        begin_inclusive: Bool,
        var end: Optional[SurrealValue],
        end_inclusive: Bool,
    ) -> SurrealValue:
        var v = SurrealValue()
        v.kind = ValueKind.RANGE
        var flags = 0
        if begin:
            flags |= BoundFlag.BEGIN_PRESENT
            if begin_inclusive:
                flags |= BoundFlag.BEGIN_INCLUSIVE
            v.items.append(begin.value().copy())
        else:
            v.items.append(SurrealValue.null())
        if end:
            flags |= BoundFlag.END_PRESENT
            if end_inclusive:
                flags |= BoundFlag.END_INCLUSIVE
            v.items.append(end.value().copy())
        else:
            v.items.append(SurrealValue.null())
        v.int_val = flags
        return v^

    # ----- inspection -----------------------------------------------------

    def is_null(self) -> Bool:
        return self.kind == ValueKind.NULL

    def is_none(self) -> Bool:
        return self.kind == ValueKind.NONE

    def is_nullish(self) -> Bool:
        return self.kind == ValueKind.NULL or self.kind == ValueKind.NONE

    def is_array(self) -> Bool:
        return self.kind == ValueKind.ARRAY or self.kind == ValueKind.SET

    def is_object(self) -> Bool:
        return self.kind == ValueKind.OBJECT

    def is_geometry(self) -> Bool:
        return (
            self.kind >= ValueKind.GEOMETRY_POINT
            and self.kind <= ValueKind.GEOMETRY_COLLECTION
        )

    def kind_name(self) -> String:
        return ValueKind.name(self.kind)

    def __len__(self) -> Int:
        if self.kind == ValueKind.OBJECT:
            return len(self.keys)
        if self.kind == ValueKind.BYTES:
            return len(self.bytes)
        return len(self.items)

    # ----- object access --------------------------------------------------

    def set(mut self, key: String, var value: SurrealValue):
        """Insert or replace `key`. Key order is preserved on first insert."""
        self.kind = ValueKind.OBJECT
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                self.values[i] = value^
                return
        self.keys.append(key)
        self.values.append(value^)

    def has(self, key: String) -> Bool:
        for k in self.keys:
            if k == key:
                return True
        return False

    def get(self, key: String) -> Optional[SurrealValue]:
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                return Optional(self.values[i].copy())
        return None

    def get_or_null(self, key: String) -> SurrealValue:
        var found = self.get(key)
        if found:
            return found.value().copy()
        return SurrealValue.null()

    def at(self, index: Int) -> SurrealValue:
        """Element `index` of an array/set, or NULL when out of range."""
        if index < 0 or index >= len(self.items):
            return SurrealValue.null()
        return self.items[index].copy()

    def append(mut self, var value: SurrealValue):
        self.items.append(value^)

    def take_items(mut self) -> List[SurrealValue]:
        """Transfer the element list out, leaving this value empty.

        A struct with an explicit `__deinit__` can never have a field moved
        out of it (Mojo 1.0), and `SurrealValue` needs one to break the
        `List[Self]` conformance cycle. Swapping sidesteps that, so composite
        decoding does not have to deep-copy every nested level.
        """
        var out = List[SurrealValue]()
        swap(out, self.items)
        return out^

    # ----- coercions ------------------------------------------------------

    def as_bool(self, default: Bool = False) -> Bool:
        if self.kind == ValueKind.BOOL:
            return self.bool_val
        return default

    def as_int(self, default: Int = 0) -> Int:
        if self.kind == ValueKind.INT:
            return self.int_val
        if self.kind == ValueKind.FLOAT:
            return Int(self.float_val)
        return default

    def as_float(self, default: Float64 = 0.0) -> Float64:
        if self.kind == ValueKind.FLOAT:
            return self.float_val
        if self.kind == ValueKind.INT:
            return Float64(self.int_val)
        return default

    def as_string(self, default: String = "") -> String:
        """The text payload for the string-backed kinds; `default` otherwise.

        Deliberately not a rendering of the whole value -- use `to_surql()`
        for that, so a caller never mistakes a rendered tree for a string
        field that was actually absent.
        """
        if (
            self.kind == ValueKind.STRING
            or self.kind == ValueKind.DECIMAL
            or self.kind == ValueKind.UUID
            or self.kind == ValueKind.TABLE
            or self.kind == ValueKind.FUTURE
        ):
            return self.text
        return default

    def record_table(self) -> String:
        if self.kind != ValueKind.RECORD_ID:
            return ""
        return self.text

    def record_id(self) -> SurrealValue:
        if self.kind != ValueKind.RECORD_ID or len(self.items) == 0:
            return SurrealValue.null()
        return self.items[0].copy()

    def has_begin(self) -> Bool:
        return (self.int_val & BoundFlag.BEGIN_PRESENT) != 0

    def begin_inclusive(self) -> Bool:
        return (self.int_val & BoundFlag.BEGIN_INCLUSIVE) != 0

    def has_end(self) -> Bool:
        return (self.int_val & BoundFlag.END_PRESENT) != 0

    def end_inclusive(self) -> Bool:
        return (self.int_val & BoundFlag.END_INCLUSIVE) != 0

    # ----- equality -------------------------------------------------------

    def __eq__(self, other: SurrealValue) -> Bool:
        if self.kind != other.kind:
            return False
        if self.kind == ValueKind.NULL or self.kind == ValueKind.NONE:
            return True
        if self.kind == ValueKind.BOOL:
            return self.bool_val == other.bool_val
        if self.kind == ValueKind.INT:
            return self.int_val == other.int_val
        if self.kind == ValueKind.FLOAT:
            return self.float_val == other.float_val
        if self.kind == ValueKind.DATETIME or self.kind == ValueKind.DURATION:
            return self.seconds == other.seconds and self.nanos == other.nanos
        if self.kind == ValueKind.GEOMETRY_POINT:
            return (
                self.float_val == other.float_val and self.float2 == other.float2
            )
        if self.kind == ValueKind.BYTES:
            if len(self.bytes) != len(other.bytes):
                return False
            for i in range(len(self.bytes)):
                if self.bytes[i] != other.bytes[i]:
                    return False
            return True
        if self.kind == ValueKind.FILE:
            return self.text == other.text and self.text2 == other.text2
        if self.kind == ValueKind.OBJECT:
            if len(self.keys) != len(other.keys):
                return False
            for i in range(len(self.keys)):
                var mine = other.get(self.keys[i])
                if not mine:
                    return False
                if not (self.values[i] == mine.value()):
                    return False
            return True
        # remaining composite kinds compare their text payload plus items
        if self.text != other.text or self.int_val != other.int_val:
            return False
        if len(self.items) != len(other.items):
            return False
        for i in range(len(self.items)):
            if not (self.items[i] == other.items[i]):
                return False
        return True

    def __ne__(self, other: SurrealValue) -> Bool:
        return not (self == other)

    # ----- rendering ------------------------------------------------------

    def to_surql(self) -> String:
        """SurrealQL literal form. Used for diagnostics and `__str__`; the
        wire always goes through the CBOR/JSON codecs, never through this."""
        if self.kind == ValueKind.NULL:
            return "null"
        if self.kind == ValueKind.NONE:
            return "NONE"
        if self.kind == ValueKind.BOOL:
            return "true" if self.bool_val else "false"
        if self.kind == ValueKind.INT:
            return String(self.int_val)
        if self.kind == ValueKind.FLOAT:
            return String(self.float_val)
        if self.kind == ValueKind.DECIMAL:
            return self.text + "dec"
        if self.kind == ValueKind.STRING:
            return escape_surql_string(self.text)
        if self.kind == ValueKind.BYTES:
            return "<bytes len=" + String(len(self.bytes)) + ">"
        if self.kind == ValueKind.UUID:
            return 'u"' + self.text + '"'
        if self.kind == ValueKind.TABLE:
            return self.text
        if self.kind == ValueKind.FUTURE:
            return "<future> { " + self.text + " }"
        if self.kind == ValueKind.FILE:
            return "f'" + self.text + ":/" + self.text2 + "'"
        if self.kind == ValueKind.DATETIME:
            return 'd"' + format_timestamp(self.seconds, self.nanos) + '"'
        if self.kind == ValueKind.DURATION:
            return format_duration(self.seconds, self.nanos)
        if self.kind == ValueKind.RECORD_ID:
            return self.text + ":" + _record_id_part(self.record_id())
        if self.kind == ValueKind.ARRAY or self.kind == ValueKind.SET:
            var out = String("[")
            for i in range(len(self.items)):
                if i > 0:
                    out += ", "
                out += self.items[i].to_surql()
            return out + "]"
        if self.kind == ValueKind.OBJECT:
            var out = String("{ ")
            for i in range(len(self.keys)):
                if i > 0:
                    out += ", "
                out += escape_ident(self.keys[i]) + ": " + self.values[i].to_surql()
            return out + " }"
        if self.kind == ValueKind.RANGE:
            var out = String("")
            if self.has_begin():
                out += self.items[0].to_surql()
            out += ">.." if self.has_begin() and not self.begin_inclusive() else ".."
            if self.has_end():
                out += "=" if self.end_inclusive() else ""
                out += self.items[1].to_surql()
            return out
        if self.kind == ValueKind.GEOMETRY_POINT:
            return "(" + String(self.float_val) + ", " + String(self.float2) + ")"
        # remaining geometries render as their coordinate tree
        var out = String("{ type: '") + _geometry_name(self.kind) + "', coordinates: ["
        for i in range(len(self.items)):
            if i > 0:
                out += ", "
            out += self.items[i].to_surql()
        return out + "] }"

    def __str__(self) -> String:
        return self.to_surql()

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.to_surql())


def _geometry_name(kind: Int) -> String:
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


def _record_id_part(id: SurrealValue) -> String:
    """Record ids render bare when they are simple identifiers and escaped
    otherwise, matching how SurrealQL prints `table:id`."""
    if id.kind == ValueKind.INT:
        return String(id.int_val)
    if id.kind == ValueKind.STRING:
        return escape_ident(id.text)
    if id.kind == ValueKind.UUID:
        return 'u"' + id.text + '"'
    return id.to_surql()


def is_simple_ident(s: String) -> Bool:
    """Whether `s` can appear unquoted in SurrealQL (`[A-Za-z_][A-Za-z0-9_]*`)."""
    if s.byte_length() == 0:
        return False
    var b = s.as_bytes()
    var first = b[0]
    var alpha = (first >= 65 and first <= 90) or (first >= 97 and first <= 122)
    if not (alpha or first == 95):
        return False
    for i in range(1, len(b)):
        var c = b[i]
        var ok = (
            (c >= 48 and c <= 57)
            or (c >= 65 and c <= 90)
            or (c >= 97 and c <= 122)
            or c == 95
        )
        if not ok:
            return False
    return True


def escape_ident(s: String) -> String:
    """Backtick-quote an identifier unless it is already simple."""
    if is_simple_ident(s):
        return s
    var b = s.as_bytes()
    var out = List[UInt8](capacity=len(b) + 2)
    out.append(96)
    for i in range(len(b)):
        if b[i] == 96:  # a literal backtick
            out.append(92)
        out.append(b[i])
    out.append(96)
    return String(unsafe_from_utf8=Span(out))


def escape_surql_string(s: String) -> String:
    var b = s.as_bytes()
    var out = List[UInt8](capacity=len(b) + 2)
    out.append(34)
    for i in range(len(b)):
        var c = b[i]
        if c == 34 or c == 92:
            out.append(92)
            out.append(c)
        elif c == 10:
            out.append(92)
            out.append(110)  # n
        elif c == 13:
            out.append(92)
            out.append(114)  # r
        elif c == 9:
            out.append(92)
            out.append(116)  # t
        else:
            out.append(c)
    out.append(34)
    return String(unsafe_from_utf8=Span(out))


def format_duration(seconds: Int, nanos: Int) -> String:
    """SurrealQL compound duration literal, e.g. `1h30m`, `250ms`, `0ns`."""
    if seconds == 0 and nanos == 0:
        return "0ns"

    var out = String("")
    var rest = seconds
    var weeks = rest // 604800
    if weeks > 0:
        out += String(weeks) + "w"
        rest -= weeks * 604800
    var days = rest // 86400
    if days > 0:
        out += String(days) + "d"
        rest -= days * 86400
    var hours = rest // 3600
    if hours > 0:
        out += String(hours) + "h"
        rest -= hours * 3600
    var minutes = rest // 60
    if minutes > 0:
        out += String(minutes) + "m"
        rest -= minutes * 60
    if rest > 0:
        out += String(rest) + "s"

    var ns = nanos
    var millis = ns // 1000000
    if millis > 0:
        out += String(millis) + "ms"
        ns -= millis * 1000000
    var micros = ns // 1000
    if micros > 0:
        out += String(micros) + "us"
        ns -= micros * 1000
    if ns > 0:
        out += String(ns) + "ns"
    return out^


def _pad(value: Int, width: Int) -> String:
    var s = String(value)
    var out = String("")
    for _ in range(width - s.byte_length()):
        out += "0"
    return out + s


def format_timestamp(seconds: Int, nanos: Int) -> String:
    """RFC 3339 in UTC. Proleptic Gregorian via days-from-civil, so it is
    correct for dates before 1970 (negative `seconds`) too."""
    var days = seconds // 86400
    var secs_of_day = seconds - days * 86400  # floor-mod, so never negative

    # days-from-civil, inverted (Howard Hinnant's civil_from_days)
    var z = days + 719468
    var era = (z if z >= 0 else z - 146096) // 146097
    var doe = z - era * 146097
    var yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    var y = yoe + era * 400
    var doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    var mp = (5 * doy + 2) // 153
    var d = doy - (153 * mp + 2) // 5 + 1
    var m = mp + 3 if mp < 10 else mp - 9
    if m <= 2:
        y += 1

    var out = _pad(y, 4) + "-" + _pad(m, 2) + "-" + _pad(d, 2) + "T"
    out += _pad(secs_of_day // 3600, 2) + ":"
    out += _pad((secs_of_day // 60) % 60, 2) + ":"
    out += _pad(secs_of_day % 60, 2)
    if nanos > 0:
        out += "." + _pad(nanos, 9)
    return out + "Z"
