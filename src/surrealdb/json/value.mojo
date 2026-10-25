# JSON <-> Value for the JSON wire format. JSON carries no type tags, so
# values decode as null, bool, int, float, string, array and object only,
# and encoding writes SurrealDB-specific types in their text form.

from std.collections import List

from ..value.value import (
    GeometryType,
    Value,
    ValueKind,
    format_datetime,
    format_duration,
)


def decode_json_value(payload: List[UInt8]) -> Value:
    """Parses one JSON document. Raises on malformed input."""
    var p = _Parser(payload)
    p.skip_ws()
    var v = p.value()
    p.skip_ws()
    if p.pos != len(p.data):
        raise Error("JSON: trailing characters at offset " + String(p.pos))
    return v^


def encode_json_value(value: Value) -> String:
    var out = String("")
    _write(value, out)
    return out^


struct _Parser:
    var data: List[UInt8]
    var pos: Int

    def __init__(out self, data: List[UInt8]):
        self.data = data.copy()
        self.pos = 0

    fn peek(self) -> Int:
        if self.pos >= len(self.data):
            return -1
        return Int(self.data[self.pos])

    fn skip_ws(mut self):
        while self.pos < len(self.data):
            var c = Int(self.data[self.pos])
            if c != 0x20 and c != 0x09 and c != 0x0A and c != 0x0D:
                return
            self.pos += 1

    def expect(mut self, c: Int):
        if self.peek() != c:
            raise Error("JSON: unexpected input at offset " + String(self.pos))
        self.pos += 1

    def literal(mut self, word: String):
        for b in word.as_bytes():
            self.expect(Int(b))

    def value(mut self) -> Value:
        var c = self.peek()
        if c == 0x7B:  # {
            return self.object()
        if c == 0x5B:  # [
            return self.array()
        if c == 0x22:  # "
            return Value.string(self.string())
        if c == 0x74:
            self.literal("true")
            return Value.boolean(True)
        if c == 0x66:
            self.literal("false")
            return Value.boolean(False)
        if c == 0x6E:
            self.literal("null")
            return Value.null()
        if c == 0x2D or (c >= 0x30 and c <= 0x39):
            return self.number()
        raise Error("JSON: unexpected input at offset " + String(self.pos))

    def object(mut self) -> Value:
        self.expect(0x7B)
        var obj = Value.object()
        self.skip_ws()
        if self.peek() == 0x7D:
            self.pos += 1
            return obj^
        while True:
            self.skip_ws()
            var key = self.string()
            self.skip_ws()
            self.expect(0x3A)  # :
            self.skip_ws()
            obj.put(key, self.value())
            self.skip_ws()
            if self.peek() == 0x2C:
                self.pos += 1
                continue
            self.expect(0x7D)
            return obj^

    def array(mut self) -> Value:
        self.expect(0x5B)
        var arr = Value.array()
        self.skip_ws()
        if self.peek() == 0x5D:
            self.pos += 1
            return arr^
        while True:
            self.skip_ws()
            arr.append(self.value())
            self.skip_ws()
            if self.peek() == 0x2C:
                self.pos += 1
                continue
            self.expect(0x5D)
            return arr^

    def hex4(mut self) -> Int:
        var v = 0
        for _ in range(4):
            var c = self.peek()
            self.pos += 1
            if c >= 0x30 and c <= 0x39:
                v = v * 16 + c - 0x30
            elif c >= 0x61 and c <= 0x66:
                v = v * 16 + c - 0x61 + 10
            elif c >= 0x41 and c <= 0x46:
                v = v * 16 + c - 0x41 + 10
            else:
                raise Error("JSON: bad \\u escape at offset " + String(self.pos))
        return v

    def string(mut self) -> String:
        self.expect(0x22)
        var out = List[UInt8]()
        while True:
            var c = self.peek()
            if c < 0:
                raise Error("JSON: unterminated string")
            self.pos += 1
            if c == 0x22:
                break
            if c < 0x20:
                raise Error("JSON: unescaped control character in string at offset " + String(self.pos - 1))
            if c != 0x5C:
                out.append(UInt8(c))
                continue
            var e = self.peek()
            self.pos += 1
            if e == 0x22 or e == 0x5C or e == 0x2F:
                out.append(UInt8(e))
            elif e == 0x62:
                out.append(UInt8(0x08))
            elif e == 0x66:
                out.append(UInt8(0x0C))
            elif e == 0x6E:
                out.append(UInt8(0x0A))
            elif e == 0x72:
                out.append(UInt8(0x0D))
            elif e == 0x74:
                out.append(UInt8(0x09))
            elif e == 0x75:
                var cp = self.hex4()
                if cp >= 0xD800 and cp <= 0xDBFF:
                    self.expect(0x5C)
                    self.expect(0x75)
                    var low = self.hex4()
                    if low < 0xDC00 or low > 0xDFFF:
                        raise Error("JSON: invalid surrogate pair at offset " + String(self.pos))
                    cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00)
                elif cp >= 0xDC00 and cp <= 0xDFFF:
                    raise Error("JSON: unpaired surrogate at offset " + String(self.pos))
                _append_utf8(cp, out)
            else:
                raise Error("JSON: bad escape at offset " + String(self.pos))
        return String(from_utf8=Span(out))

    def number(mut self) -> Value:
        # JSON grammar: -?(0|[1-9][0-9]*)(.[0-9]+)?([eE][+-]?[0-9]+)?
        var start = self.pos
        var is_float = False
        if self.peek() == 0x2D:  # -
            self.pos += 1
        if self.peek() == 0x30:  # a leading 0 stands alone
            self.pos += 1
        elif self._digits() == 0:
            raise Error("JSON: invalid number at offset " + String(start))
        if self.peek() == 0x2E:  # .
            is_float = True
            self.pos += 1
            if self._digits() == 0:
                raise Error("JSON: invalid number at offset " + String(start))
        if self.peek() == 0x65 or self.peek() == 0x45:  # e / E
            is_float = True
            self.pos += 1
            if self.peek() == 0x2B or self.peek() == 0x2D:
                self.pos += 1
            if self._digits() == 0:
                raise Error("JSON: invalid number at offset " + String(start))
        var bytes = List[UInt8]()
        for i in range(start, self.pos):
            bytes.append(self.data[i])
        var text = String(from_utf8=Span(bytes))
        if is_float:
            return Value.float(atof(text))
        return Value.integer(atol(text))

    fn _digits(mut self) -> Int:
        var count = 0
        while self.peek() >= 0x30 and self.peek() <= 0x39:
            self.pos += 1
            count += 1
        return count


fn _append_utf8(cp: Int, mut out: List[UInt8]):
    if cp < 0x80:
        out.append(UInt8(cp))
    elif cp < 0x800:
        out.append(UInt8(0xC0 | (cp >> 6)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    elif cp < 0x10000:
        out.append(UInt8(0xE0 | (cp >> 12)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    else:
        out.append(UInt8(0xF0 | (cp >> 18)))
        out.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))


fn _quote(s: String) -> String:
    var out = String('"')
    var bytes = s.as_bytes()
    var start = 0
    for i in range(len(bytes)):
        var c = Int(bytes[i])
        var esc = String("")
        if c == 0x22:
            esc = '\\"'
        elif c == 0x5C:
            esc = "\\\\"
        elif c == 0x0A:
            esc = "\\n"
        elif c == 0x0D:
            esc = "\\r"
        elif c == 0x09:
            esc = "\\t"
        elif c < 0x20:
            comptime HEX = "0123456789abcdef"
            esc = "\\u00" + String(HEX[c >> 4 : (c >> 4) + 1]) + String(HEX[c & 15 : (c & 15) + 1])
        if len(esc) > 0:
            out += String(s[start:i]) + esc
            start = i + 1
    out += String(s[start:len(bytes)])
    out += '"'
    return out^


def _write(v: Value, mut out: String):
    var kind = v.kind
    if kind == ValueKind.NONE or kind == ValueKind.NULL:
        out += "null"
    elif kind == ValueKind.BOOL:
        out += "true" if v.as_bool() else "false"
    elif kind == ValueKind.INT:
        out += String(v.as_int())
    elif kind == ValueKind.U64:
        out += String(v.as_u64())
    elif v.is_sized_int():
        out += String(v.as_int())
    elif kind == ValueKind.FLOAT or v.is_sized_float():
        var f = v.as_float()
        if f != f or f == Float64.MAX * 2 or f == -Float64.MAX * 2:
            raise Error("JSON cannot represent " + v.to_string())
        out += String(f)
    elif kind == ValueKind.DECIMAL:
        out += _quote(v.as_decimal().value)
    elif kind == ValueKind.STRING:
        out += _quote(v.as_string())
    elif kind == ValueKind.BYTES:
        out += "["
        var bytes = v.as_bytes()
        for i in range(len(bytes)):
            if i > 0:
                out += ","
            out += String(Int(bytes[i]))
        out += "]"
    elif kind == ValueKind.DURATION:
        var d = v.as_duration()
        out += _quote(format_duration(d.seconds, d.nanos))
    elif kind == ValueKind.DATETIME:
        var d = v.as_datetime()
        out += _quote(format_datetime(d.seconds, d.nanos))
    elif kind == ValueKind.UUID:
        out += _quote(v.as_uuid().value)
    elif kind == ValueKind.ARRAY or kind == ValueKind.SET:
        out += "["
        var items = v.items()
        for i in range(len(items)):
            if i > 0:
                out += ","
            _write(items[i], out)
        out += "]"
    elif kind == ValueKind.OBJECT:
        out += "{"
        var keys = v.keys()
        var items = v.items()
        for i in range(len(keys)):
            if i > 0:
                out += ","
            out += _quote(keys[i]) + ":"
            _write(items[i], out)
        out += "}"
    elif kind == ValueKind.GEOMETRY:
        # GeoJSON
        if v.geometry_type() == GeometryType.COLLECTION:
            out += '{"type":"GeometryCollection","geometries":['
            var items = v.items()
            for i in range(len(items)):
                if i > 0:
                    out += ","
                _write(items[i], out)
            out += "]}"
        else:
            out += '{"type":"' + v.geometry_type() + '","coordinates":'
            _write_coordinates(v, out)
            out += "}"
    else:
        # record ids, tables, ranges and files have no JSON form; send the
        # SurrealQL text.
        out += _quote(v.to_string())


def _write_coordinates(v: Value, mut out: String):
    var items = v.items()
    out += "["
    for i in range(len(items)):
        if i > 0:
            out += ","
        if v.geometry_type() == GeometryType.POINT:
            out += String(items[i].as_float())
        else:
            _write_coordinates(items[i], out)
    out += "]"
