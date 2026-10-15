from std.collections import List, Optional

from .._random import random_bytes


struct Table(Copyable, Movable):
    var name: String

    def __init__(out self, name: String):
        self.name = name


struct Uuid(Copyable, Movable):
    """Canonical lowercase hyphenated form, e.g.
    `550e8400-e29b-41d4-a716-446655440000`."""

    var value: String

    def __init__(out self, value: String):
        self.value = value

    @staticmethod
    def v4() -> Uuid:
        """A random (version 4) UUID."""
        var b = random_bytes(16)
        b[6] = (b[6] & 0x0F) | 0x40
        b[8] = (b[8] & 0x3F) | 0x80
        return Uuid.from_bytes(b)

    @staticmethod
    def from_bytes(bytes: List[UInt8]) -> Uuid:
        """Builds a Uuid from the 16 raw bytes carried by CBOR tag 37."""
        if len(bytes) != 16:
            raise Error("UUID must be 16 bytes, got " + String(len(bytes)))
        var out = List[UInt8](capacity=36)
        for i in range(16):
            if i == 4 or i == 6 or i == 8 or i == 10:
                out.append(UInt8(0x2D))  # '-'
            out.append(_hex_digit(Int(bytes[i]) >> 4))
            out.append(_hex_digit(Int(bytes[i]) & 0x0F))
        return Uuid(String(unsafe_from_utf8=Span(out)))

    def to_bytes(self) -> List[UInt8]:
        """Parses the hyphenated 8-4-4-4-12 form, or 32 bare hex digits,
        into 16 bytes. Hyphens anywhere else are rejected."""
        var bytes = self.value.as_bytes()
        var hyphenated = len(bytes) == 36
        if not hyphenated and len(bytes) != 32:
            raise Error("invalid UUID: " + self.value)
        var digits = List[Int](capacity=32)
        for i in range(len(bytes)):
            var c = Int(bytes[i])
            if hyphenated and (i == 8 or i == 13 or i == 18 or i == 23):
                if c != 0x2D:  # '-'
                    raise Error("invalid UUID: " + self.value)
                continue
            if c >= 0x30 and c <= 0x39:
                digits.append(c - 0x30)
            elif c >= 0x61 and c <= 0x66:
                digits.append(c - 0x61 + 10)
            elif c >= 0x41 and c <= 0x46:
                digits.append(c - 0x41 + 10)
            else:
                raise Error("invalid UUID: " + self.value)
        var out = List[UInt8](capacity=16)
        for i in range(16):
            out.append(UInt8((digits[2 * i] << 4) | digits[2 * i + 1]))
        return out^


fn _hex_digit(n: Int) -> UInt8:
    if n < 10:
        return UInt8(0x30 + n)
    return UInt8(0x61 + n - 10)


struct Decimal(Copyable, Movable):
    var value: String

    def __init__(out self, value: String):
        self.value = value


struct DateTime(Copyable, Movable):
    var seconds: Int
    var nanos: Int

    def __init__(out self, seconds: Int, nanos: Int = 0):
        self.seconds = seconds
        self.nanos = nanos


struct Duration(Copyable, Movable):
    var seconds: Int
    var nanos: Int

    def __init__(out self, seconds: Int, nanos: Int = 0):
        self.seconds = seconds
        self.nanos = nanos

    @staticmethod
    def parse(text: String) -> Duration:
        """Parses SurrealQL duration text such as `1h30m` or `1s500ms`, the
        form carried by CBOR tag 13."""
        comptime NANOS = 1_000_000_000
        var seconds = 0
        var nanos = 0
        var bytes = text.as_bytes()
        var i = 0
        var n = len(bytes)
        if n == 0:
            raise Error("invalid duration: empty string")
        while i < n:
            var start = i
            var amount = 0
            while i < n and Int(bytes[i]) >= 0x30 and Int(bytes[i]) <= 0x39:
                var digit = Int(bytes[i]) - 0x30
                if amount > (Int.MAX - digit) // 10:
                    raise Error("duration out of range: " + text)
                amount = amount * 10 + digit
                i += 1
            if i == start:
                raise Error("invalid duration: " + text)
            var unit_start = i
            while i < n and not (Int(bytes[i]) >= 0x30 and Int(bytes[i]) <= 0x39):
                i += 1
            var unit = String(text[unit_start:i])
            # Sub-second units are split into whole seconds and a remainder
            # first, so a large count can't overflow as nanoseconds.
            var per_second = 0
            var multiplier = 0
            if unit == "ns":
                per_second = NANOS
            elif unit == "us" or unit == "µs":
                per_second = 1_000_000
            elif unit == "ms":
                per_second = 1_000
            elif unit == "s":
                multiplier = 1
            elif unit == "m":
                multiplier = 60
            elif unit == "h":
                multiplier = 3_600
            elif unit == "d":
                multiplier = 86_400
            elif unit == "w":
                multiplier = 604_800
            elif unit == "y":
                multiplier = 31_536_000
            else:
                raise Error("invalid duration unit '" + unit + "' in " + text)
            var add: Int
            if per_second > 0:
                add = amount // per_second
                nanos += (amount % per_second) * (NANOS // per_second)
                # Carry whole seconds now, so the carry is range-checked too.
                add += nanos // NANOS
                nanos = nanos % NANOS
            else:
                if amount > Int.MAX // multiplier:
                    raise Error("duration out of range: " + text)
                add = amount * multiplier
            if seconds > Int.MAX - add:
                raise Error("duration out of range: " + text)
            seconds += add
        return Duration(seconds, nanos)


struct RecordId(Copyable, Movable):
    var table: Table
    var id: String

    def __init__(out self, table: String, id: String):
        self.table = Table(table)
        self.id = id

    def to_string(self) -> String:
        return self.table.name + ":" + self.id


struct FutureValue(Copyable, Movable):
    var body: String

    def __init__(out self, body: String):
        self.body = body


struct FileRef(Copyable, Movable):
    var bucket: String
    var key: String

    def __init__(out self, bucket: String, key: String):
        self.bucket = bucket
        self.key = key


struct BoundIncluded(Copyable, Movable):
    var value: String

    def __init__(out self, value: String):
        self.value = value


struct BoundExcluded(Copyable, Movable):
    var value: String

    def __init__(out self, value: String):
        self.value = value


struct RangeValue(Copyable, Movable):
    var begin_included: Optional[BoundIncluded]
    var begin_excluded: Optional[BoundExcluded]
    var end_included: Optional[BoundIncluded]
    var end_excluded: Optional[BoundExcluded]

    def __init__(
        out self,
        begin_included: Optional[BoundIncluded] = None,
        begin_excluded: Optional[BoundExcluded] = None,
        end_included: Optional[BoundIncluded] = None,
        end_excluded: Optional[BoundExcluded] = None,
    ):
        self.begin_included = begin_included
        self.begin_excluded = begin_excluded
        self.end_included = end_included
        self.end_excluded = end_excluded


struct GeometryPoint(Copyable, Movable):
    var longitude: Float64
    var latitude: Float64

    def __init__(out self, longitude: Float64, latitude: Float64):
        self.longitude = longitude
        self.latitude = latitude


struct GeometryLine(Copyable, Movable):
    var points: List[GeometryPoint]

    def __init__(out self, points: Optional[List[GeometryPoint]] = None):
        if points:
            self.points = points.value().copy()
        else:
            self.points = List[GeometryPoint]()


struct GeometryPolygon(Copyable, Movable):
    var lines: List[GeometryLine]

    def __init__(out self, lines: Optional[List[GeometryLine]] = None):
        if lines:
            self.lines = lines.value().copy()
        else:
            self.lines = List[GeometryLine]()


struct GeometryMultiPoint(Copyable, Movable):
    var points: List[GeometryPoint]

    def __init__(out self, points: Optional[List[GeometryPoint]] = None):
        if points:
            self.points = points.value().copy()
        else:
            self.points = List[GeometryPoint]()


struct GeometryMultiLine(Copyable, Movable):
    var lines: List[GeometryLine]

    def __init__(out self, lines: Optional[List[GeometryLine]] = None):
        if lines:
            self.lines = lines.value().copy()
        else:
            self.lines = List[GeometryLine]()


struct GeometryMultiPolygon(Copyable, Movable):
    var polygons: List[GeometryPolygon]

    def __init__(out self, polygons: Optional[List[GeometryPolygon]] = None):
        if polygons:
            self.polygons = polygons.value().copy()
        else:
            self.polygons = List[GeometryPolygon]()


struct GeometryCollection(Copyable, Movable):
    var points: List[GeometryPoint]
    var lines: List[GeometryLine]
    var polygons: List[GeometryPolygon]

    def __init__(out self):
        self.points = List[GeometryPoint]()
        self.lines = List[GeometryLine]()
        self.polygons = List[GeometryPolygon]()


struct SurrealSet(Copyable, Movable):
    var items: List[String]

    def __init__(out self):
        self.items = List[String]()

    def add(mut self, value: String):
        for item in self.items:
            if item == value:
                return
        self.items.append(value)
