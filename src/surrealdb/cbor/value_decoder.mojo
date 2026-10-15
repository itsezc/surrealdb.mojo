from std.collections import List, Optional
from memory import bitcast

from .codec import CborCodec
from .tags import CborTags
from ..value.types import DateTime, Duration, RecordId, Table, Uuid


struct DecodedValue(Copyable, Movable):
    var kind: String
    var bool_val: Bool
    var int_val: Int
    var float_val: Float64
    var text_val: String
    var bytes_val: List[UInt8]
    var array_items: List[DecodedValue]
    var tag_num: Int
    var tagged_items: List[DecodedValue]

    def __init__(out self):
        self.kind = "null"
        self.bool_val = False
        self.int_val = 0
        self.float_val = 0.0
        self.text_val = ""
        self.bytes_val = List[UInt8]()
        self.array_items = List[DecodedValue]()
        self.tag_num = -1
        self.tagged_items = List[DecodedValue]()

    @staticmethod
    def null() -> DecodedValue:
        return DecodedValue()

    @staticmethod
    def boolean(b: Bool) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "bool"
        v.bool_val = b
        return v^

    @staticmethod
    def integer(n: Int) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "int"
        v.int_val = n
        return v^

    @staticmethod
    def float(f: Float64) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "float"
        v.float_val = f
        return v^

    @staticmethod
    def text(s: String) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "text"
        v.text_val = s
        return v^

    @staticmethod
    def bytes(var b: List[UInt8]) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "bytes"
        v.bytes_val = b^
        return v^

    @staticmethod
    def array(var items: List[DecodedValue]) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "array"
        v.array_items = items^
        return v^

    @staticmethod
    def tagged(tag: Int, var inner: DecodedValue) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "tagged"
        v.tag_num = tag
        v.tagged_items.append(inner^)
        return v^

    def inner(self) -> Optional[DecodedValue]:
        if self.kind == "tagged" and len(self.tagged_items) > 0:
            return Optional(self.tagged_items[0].copy())
        return None

    def to_string(self) -> String:
        if self.kind == "null":
            return "null"
        if self.kind == "bool":
            if self.bool_val:
                return "true"
            return "false"
        if self.kind == "int":
            return String(self.int_val)
        if self.kind == "float":
            return String(self.float_val)
        if self.kind == "text":
            return '"' + self.text_val + '"'
        if self.kind == "bytes":
            return "<bytes len=" + String(len(self.bytes_val)) + ">"
        if self.kind == "array":
            var out = String("[")
            for i in range(len(self.array_items)):
                if i > 0:
                    out += ", "
                out += self.array_items[i].to_string()
            return out + "]"
        if self.kind == "tagged":
            var inner_str = String("")
            if len(self.tagged_items) > 0:
                inner_str = self.tagged_items[0].to_string()
            return "tag(" + String(self.tag_num) + ", " + inner_str + ")"
        return "<unknown>"


struct CborValueDecoder:
    var codec: CborCodec

    def __init__(out self):
        self.codec = CborCodec()

    def decode(self, payload: List[UInt8]) -> DecodedValue:
        var result = self._decode_at(payload, 0)
        return result[0].copy()

    def _decode_at(self, payload: List[UInt8], at: Int) -> Tuple[DecodedValue, Int]:
        var head = self.codec._read_head(payload, at)
        var major = head[0]
        var ai = head[1]
        var value = head[2]
        var cursor = head[3]

        if major < 0:
            return Tuple(DecodedValue.null(), at)

        # unsigned int
        if major == 0:
            return Tuple(DecodedValue.integer(value), cursor)

        # negative int
        if major == 1:
            return Tuple(DecodedValue.integer(-1 - value), cursor)

        # bytes
        if major == 2:
            if value < 0 or value > len(payload) - cursor:
                return Tuple(DecodedValue.null(), at)
            var end = cursor + value
            var b = List[UInt8](capacity=value)
            for i in range(cursor, end):
                b.append(payload[i])
            return Tuple(DecodedValue.bytes(b^), end)

        # text
        if major == 3:
            if value < 0 or value > len(payload) - cursor:
                return Tuple(DecodedValue.null(), at)
            var end = cursor + value
            var b = List[UInt8](capacity=value)
            for i in range(cursor, end):
                b.append(payload[i])
            return Tuple(DecodedValue.text(String(unsafe_from_utf8=Span(b))), end)

        # array
        if major == 4:
            var items = List[DecodedValue]()
            var pos = cursor
            for _ in range(value):
                if pos >= len(payload):
                    return Tuple(DecodedValue.null(), at)  # truncated
                var item = self._decode_at(payload, pos)
                items.append(item[0].copy())
                pos = item[1]
            return Tuple(DecodedValue.array(items^), pos)

        # map — decode as array of key-value pairs stored in tagged items
        if major == 5:
            var items = List[DecodedValue]()
            var pos = cursor
            for _ in range(value * 2):
                if pos >= len(payload):
                    return Tuple(DecodedValue.null(), at)  # truncated
                var item = self._decode_at(payload, pos)
                items.append(item[0].copy())
                pos = item[1]
            var v = DecodedValue()
            v.kind = "map"
            v.array_items = items^
            return Tuple(v^, pos)

        # tag
        if major == 6:
            var inner = self._decode_at(payload, cursor)
            return Tuple(DecodedValue.tagged(value, inner[0].copy()), inner[1])

        # simple / float / bool / null
        if major == 7:
            if ai == 20:
                return Tuple(DecodedValue.boolean(False), cursor)
            if ai == 21:
                return Tuple(DecodedValue.boolean(True), cursor)
            if ai == 22 or ai == 23:
                return Tuple(DecodedValue.null(), cursor)
            # For floats, _read_head has already consumed the payload bytes
            # and returned them as `value`; reinterpret (not convert) them.
            if ai == 25:
                var f16 = bitcast[DType.float16](UInt16(value))
                return Tuple(DecodedValue.float(Float64(f16)), cursor)
            if ai == 26:
                var f32 = bitcast[DType.float32](UInt32(value))
                return Tuple(DecodedValue.float(Float64(f32)), cursor)
            if ai == 27:
                var f64 = bitcast[DType.float64](UInt64(value))
                return Tuple(DecodedValue.float(Float64(f64)), cursor)
            return Tuple(DecodedValue.null(), cursor)

        return Tuple(DecodedValue.null(), self.codec._item_end(payload, at))

    def to_record_id(self, v: DecodedValue) -> RecordId:
        if v.kind != "tagged" or v.tag_num != CborTags.RECORD_ID:
            raise Error("DecodedValue is not a RecordId (tag " + String(CborTags.RECORD_ID) + ")")
        if len(v.tagged_items) == 0:
            raise Error("RecordId tag has no inner value")
        var inner = v.tagged_items[0].copy()
        if inner.kind != "array" or len(inner.array_items) < 2:
            raise Error("RecordId inner value must be a 2-element array")
        var table_name = inner.array_items[0].text_val
        var record_id = inner.array_items[1].text_val
        return RecordId(table_name, record_id)

    def to_uuid(self, v: DecodedValue) -> Uuid:
        # The server sends tag 37 (16 raw bytes); tag 9 (text) is accepted too.
        if v.kind != "tagged" or (
            v.tag_num != CborTags.SPEC_UUID and v.tag_num != CborTags.UUID_STRING
        ):
            raise Error("DecodedValue is not a UUID (tag 37 or 9)")
        if len(v.tagged_items) == 0:
            raise Error("UUID tag has no inner value")
        var inner = v.tagged_items[0].copy()
        if v.tag_num == CborTags.SPEC_UUID:
            if inner.kind != "bytes":
                raise Error("UUID tag 37 must wrap a byte string")
            return Uuid.from_bytes(inner.bytes_val)
        if inner.kind != "text":
            raise Error("UUID tag 9 must wrap a text string")
        return Uuid(inner.text_val)

    def to_datetime(self, v: DecodedValue) -> DateTime:
        if v.kind != "tagged" or v.tag_num != CborTags.CUSTOM_DATETIME:
            raise Error("DecodedValue is not a DateTime (tag " + String(CborTags.CUSTOM_DATETIME) + ")")
        if len(v.tagged_items) == 0:
            raise Error("DateTime tag has no inner value")
        var inner = v.tagged_items[0].copy()
        if inner.kind == "array" and len(inner.array_items) >= 2:
            return DateTime(inner.array_items[0].int_val, inner.array_items[1].int_val)
        if inner.kind == "int":
            return DateTime(inner.int_val, 0)
        raise Error("DateTime inner value has unexpected format")

    def to_duration(self, v: DecodedValue) -> Duration:
        # The server sends tag 14 ([seconds?, nanos?], trailing zeros
        # omitted); tag 13 (duration text such as "1h30m") is accepted too.
        if v.kind != "tagged" or (
            v.tag_num != CborTags.DURATION_COMPACT and v.tag_num != CborTags.DURATION_STRING
        ):
            raise Error("DecodedValue is not a Duration (tag 14 or 13)")
        if len(v.tagged_items) == 0:
            raise Error("Duration tag has no inner value")
        var inner = v.tagged_items[0].copy()
        if v.tag_num == CborTags.DURATION_STRING:
            if inner.kind != "text":
                raise Error("Duration tag 13 must wrap a text string")
            return Duration.parse(inner.text_val)
        if inner.kind != "array" or len(inner.array_items) > 2:
            raise Error("Duration tag 14 must wrap an array of at most 2 integers")
        for item in inner.array_items:
            if item.kind != "int":
                raise Error("Duration tag 14 must wrap integers")
        var seconds = 0
        var nanos = 0
        if len(inner.array_items) >= 1:
            seconds = inner.array_items[0].int_val
        if len(inner.array_items) == 2:
            nanos = inner.array_items[1].int_val
        return Duration(seconds, nanos)
