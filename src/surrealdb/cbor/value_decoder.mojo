from std.collections import List, Optional

from .codec import CborCodec
from .tags import CborTags
from ..value.types import DateTime, Duration, RecordId, Table, Uuid


struct DecodedValue:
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
        return v

    @staticmethod
    def integer(n: Int) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "int"
        v.int_val = n
        return v

    @staticmethod
    def float(f: Float64) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "float"
        v.float_val = f
        return v

    @staticmethod
    def text(s: String) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "text"
        v.text_val = s
        return v

    @staticmethod
    def bytes(b: List[UInt8]) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "bytes"
        v.bytes_val = b
        return v

    @staticmethod
    def array(items: List[DecodedValue]) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "array"
        v.array_items = items
        return v

    @staticmethod
    def tagged(tag: Int, inner: DecodedValue) -> DecodedValue:
        var v = DecodedValue()
        v.kind = "tagged"
        v.tag_num = tag
        v.tagged_items.append(inner)
        return v

    def inner(self) -> Optional[DecodedValue]:
        if self.kind == "tagged" and len(self.tagged_items) > 0:
            return Optional(self.tagged_items[0])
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
            var out = "["
            for i in range(len(self.array_items)):
                if i > 0:
                    out += ", "
                out += self.array_items[i].to_string()
            return out + "]"
        if self.kind == "tagged":
            var inner_str = ""
            if len(self.tagged_items) > 0:
                inner_str = self.tagged_items[0].to_string()
            return "tag(" + String(self.tag_num) + ", " + inner_str + ")"
        return "<unknown>"


struct CborValueDecoder:
    var codec: CborCodec

    def __init__(out self):
        self.codec = CborCodec()

    def decode(self, payload: List[UInt8]) raises -> DecodedValue:
        var result = self._decode_at(payload, 0)
        return result[0]

    def _decode_at(self, payload: List[UInt8], at: Int) -> (DecodedValue, Int):
        var head = self.codec._read_head(payload, at)
        var major = head[0]
        var ai = head[1]
        var value = head[2]
        var cursor = head[3]

        if major < 0:
            return (DecodedValue.null(), at)

        # unsigned int
        if major == 0:
            return (DecodedValue.integer(value), cursor)

        # negative int
        if major == 1:
            return (DecodedValue.integer(-1 - value), cursor)

        # bytes
        if major == 2:
            var end = cursor + value
            if end > len(payload):
                return (DecodedValue.null(), at)
            var b = List[UInt8](capacity=value)
            for i in range(cursor, end):
                b.append(payload[i])
            return (DecodedValue.bytes(b), end)

        # text
        if major == 3:
            var end = cursor + value
            if end > len(payload):
                return (DecodedValue.null(), at)
            var b = List[UInt8](capacity=value)
            for i in range(cursor, end):
                b.append(payload[i])
            return (DecodedValue.text(String(unsafe_from_utf8=Span(b))), end)

        # array
        if major == 4:
            var items = List[DecodedValue]()
            var pos = cursor
            for _ in range(value):
                var item = self._decode_at(payload, pos)
                items.append(item[0])
                pos = item[1]
            return (DecodedValue.array(items), pos)

        # map — decode as array of key-value pairs stored in tagged items
        if major == 5:
            var items = List[DecodedValue]()
            var pos = cursor
            for _ in range(value * 2):
                var item = self._decode_at(payload, pos)
                items.append(item[0])
                pos = item[1]
            var v = DecodedValue()
            v.kind = "map"
            v.array_items = items
            return (v, pos)

        # tag
        if major == 6:
            var inner = self._decode_at(payload, cursor)
            return (DecodedValue.tagged(value, inner[0]), inner[1])

        # simple / float / bool / null
        if major == 7:
            if ai == 20:
                return (DecodedValue.boolean(False), cursor)
            if ai == 21:
                return (DecodedValue.boolean(True), cursor)
            if ai == 22 or ai == 23:
                return (DecodedValue.null(), cursor)
            if ai == 26:
                # float32 — read 4 bytes
                if cursor + 4 > len(payload):
                    return (DecodedValue.null(), at)
                var bits = (
                    (Int(payload[cursor]) << 24)
                    | (Int(payload[cursor + 1]) << 16)
                    | (Int(payload[cursor + 2]) << 8)
                    | Int(payload[cursor + 3])
                )
                return (DecodedValue.float(Float64(bits)), cursor + 4)
            if ai == 27:
                # float64 — read 8 bytes
                if cursor + 8 > len(payload):
                    return (DecodedValue.null(), at)
                var bits = 0
                for i in range(8):
                    bits = (bits << 8) | Int(payload[cursor + i])
                return (DecodedValue.float(Float64.from_bits(bits)), cursor + 8)
            return (DecodedValue.null(), cursor)

        return (DecodedValue.null(), self.codec._item_end(payload, at))

    def to_record_id(self, v: DecodedValue) raises -> RecordId:
        if v.kind != "tagged" or v.tag_num != CborTags.RECORD_ID:
            raise Error("DecodedValue is not a RecordId (tag " + String(CborTags.RECORD_ID) + ")")
        if len(v.tagged_items) == 0:
            raise Error("RecordId tag has no inner value")
        var inner = v.tagged_items[0]
        if inner.kind != "array" or len(inner.array_items) < 2:
            raise Error("RecordId inner value must be a 2-element array")
        var table_name = inner.array_items[0].text_val
        var record_id = inner.array_items[1].text_val
        return RecordId(table_name, record_id)

    def to_uuid(self, v: DecodedValue) raises -> Uuid:
        if v.kind != "tagged" or v.tag_num != CborTags.UUID:
            raise Error("DecodedValue is not a UUID (tag " + String(CborTags.UUID) + ")")
        if len(v.tagged_items) == 0:
            raise Error("UUID tag has no inner value")
        return Uuid(v.tagged_items[0].text_val)

    def to_datetime(self, v: DecodedValue) raises -> DateTime:
        if v.kind != "tagged" or v.tag_num != CborTags.DATETIME:
            raise Error("DecodedValue is not a DateTime (tag " + String(CborTags.DATETIME) + ")")
        if len(v.tagged_items) == 0:
            raise Error("DateTime tag has no inner value")
        var inner = v.tagged_items[0]
        if inner.kind == "array" and len(inner.array_items) >= 2:
            return DateTime(inner.array_items[0].int_val, inner.array_items[1].int_val)
        if inner.kind == "int":
            return DateTime(inner.int_val, 0)
        raise Error("DateTime inner value has unexpected format")

    def to_duration(self, v: DecodedValue) raises -> Duration:
        if v.kind != "tagged" or v.tag_num != CborTags.DURATION_STRING:
            raise Error("DecodedValue is not a Duration (tag " + String(CborTags.DURATION_STRING) + ")")
        if len(v.tagged_items) == 0:
            raise Error("Duration tag has no inner value")
        var inner = v.tagged_items[0]
        if inner.kind == "array" and len(inner.array_items) >= 2:
            return Duration(inner.array_items[0].int_val, inner.array_items[1].int_val)
        if inner.kind == "int":
            return Duration(inner.int_val, 0)
        raise Error("Duration inner value has unexpected format")
