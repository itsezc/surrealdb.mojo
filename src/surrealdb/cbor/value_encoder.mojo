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
        var inner = List[List[UInt8]]()
        inner.append(self.codec.encode_text(r.table.name))
        inner.append(self.codec.encode_text(r.id))
        return self._tagged(CborTags.RECORD_ID, self.codec.encode_array(inner))

    def encode_uuid(self, u: Uuid) -> List[UInt8]:
        # tag(37, bytes[16]), the form the server sends and expects.
        return self.codec.encode_tagged_bytes(CborTags.SPEC_UUID, u.to_bytes())

    def encode_datetime(self, d: DateTime) -> List[UInt8]:
        # tag(12, [seconds, nanos])
        var inner = List[List[UInt8]]()
        inner.append(self.codec.encode_int(d.seconds))
        inner.append(self.codec.encode_int(d.nanos))
        return self._tagged(CborTags.CUSTOM_DATETIME, self.codec.encode_array(inner))

    def encode_duration(self, d: Duration) -> List[UInt8]:
        # tag(14, [seconds, nanos]). Trailing zero fields are dropped, as
        # the server does: 0 -> [], whole seconds -> [seconds].
        var inner = List[List[UInt8]]()
        if d.seconds != 0 or d.nanos != 0:
            inner.append(self.codec.encode_int(d.seconds))
        if d.nanos != 0:
            inner.append(self.codec.encode_int(d.nanos))
        return self._tagged(CborTags.DURATION_COMPACT, self.codec.encode_array(inner))

    def encode_decimal(self, value: String) -> List[UInt8]:
        # tag(10, string)
        return self.codec.encode_tagged_text(CborTags.DECIMAL_STRING, value)

    def _tagged(self, tag: Int, inner: List[UInt8]) -> List[UInt8]:
        var out = List[UInt8]()
        self.codec._encode_tag(tag, out)
        for b in inner:
            out.append(b)
        return out^

    def encode_map_entry(self, key: String, var value: List[UInt8]) -> Tuple[String, List[UInt8]]:
        return Tuple(key, value^)
