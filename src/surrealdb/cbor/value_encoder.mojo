from std.collections import List

from .codec import CborCodec
from .tags import CborTags
from ..value.types import DateTime, Duration, RecordId, Uuid


struct CborValueEncoder:
    var codec: CborCodec

    def __init__(out self):
        self.codec = CborCodec()

    def encode_string(self, s: String) -> List[UInt8]:
        return self.codec.encode_text(s)

    def encode_int(self, n: Int) -> List[UInt8]:
        return self.codec.encode_int(n)

    def encode_float64(self, f: Float64) -> List[UInt8]:
        return self.codec.encode_float64(f)

    def encode_bool(self, b: Bool) -> List[UInt8]:
        return self.codec.encode_bool(b)

    def encode_null(self) -> List[UInt8]:
        return self.codec.encode_null()

    def encode_record_id(self, r: RecordId) -> List[UInt8]:
        # tag(8, [table_text, id_text])
        var out = List[UInt8]()
        var inner = List[List[UInt8]]()
        inner.append(self.codec.encode_text(r.table.name))
        inner.append(self.codec.encode_text(r.id))
        var inner_bytes = self.codec.encode_array(inner)
        out.append(UInt8(0xC0 | UInt8(CborTags.RECORD_ID)))
        for b in inner_bytes:
            out.append(b)
        return out^

    def encode_uuid(self, u: Uuid) -> List[UInt8]:
        # tag(9, string)
        var out = List[UInt8]()
        out.append(UInt8(0xC0 | UInt8(CborTags.UUID_STRING)))
        var text = self.codec.encode_text(u.value)
        for b in text:
            out.append(b)
        return out^

    def encode_datetime(self, d: DateTime) -> List[UInt8]:
        # tag(12, [seconds, nanos])
        var inner = List[List[UInt8]]()
        inner.append(self.codec.encode_int(d.seconds))
        inner.append(self.codec.encode_int(d.nanos))
        var inner_bytes = self.codec.encode_array(inner)
        var tag_byte = UInt8(0xC0 | UInt8(CborTags.CUSTOM_DATETIME))
        var out = List[UInt8]()
        out.append(tag_byte)
        for b in inner_bytes:
            out.append(b)
        return out^

    def encode_duration(self, d: Duration) -> List[UInt8]:
        # tag(14, [seconds, nanos])
        var inner = List[List[UInt8]]()
        inner.append(self.codec.encode_int(d.seconds))
        inner.append(self.codec.encode_int(d.nanos))
        var inner_bytes = self.codec.encode_array(inner)
        var tag_byte = UInt8(0xC0 | UInt8(CborTags.DURATION_STRING))
        var out = List[UInt8]()
        out.append(tag_byte)
        for b in inner_bytes:
            out.append(b)
        return out^

    def encode_decimal(self, value: String) -> List[UInt8]:
        # tag(10, string)
        var out = List[UInt8]()
        out.append(UInt8(0xC0 | UInt8(CborTags.DECIMAL_STRING)))
        var text = self.codec.encode_text(value)
        for b in text:
            out.append(b)
        return out^

    def encode_map_entry(self, key: String, var value: List[UInt8]) -> Tuple[String, List[UInt8]]:
        return Tuple(key, value^)
