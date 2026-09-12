from std.collections import List, Optional

from ..types import RpcErrorObject, RpcRequest, RpcResponse
from .tags import CborTags


struct CborCodec(Copyable, Movable):
    def __init__(out self):
        pass

    def encode_rpc_request(self, request: RpcRequest) -> List[UInt8]:
        var out = List[UInt8]()

        var fields = 2
        if request.has_params:
            fields += 1
        if request.session:
            fields += 1
        if request.txn:
            fields += 1

        self._encode_map_header(fields, out)

        self._encode_text("id", out)
        self._encode_text(request.id, out)

        self._encode_text("method", out)
        self._encode_text(request.method, out)

        if request.has_params:
            self._encode_text("params", out)
            self._encode_raw_array(request.params, out)

        if request.session:
            self._encode_text("session", out)
            self._encode_text(request.session.value(), out)

        if request.txn:
            self._encode_text("txn", out)
            self._encode_text(request.txn.value(), out)

        return out^

    def decode_rpc_response(self, payload: List[UInt8]) -> RpcResponse:
        # Parse a SurrealDB RPC response envelope when possible:
        # { "id": "...", "result": <cbor item>, "error": { "code": ..., "message": ... } }
        var response = RpcResponse(result_raw=payload.copy())
        if len(payload) == 0:
            response.result = Optional(String("null"))
            return response^

        var head = self._read_head(payload, 0)
        if head[0] != 5:
            response.result = Optional(self.decode_value_to_string(payload))
            return response^

        var pairs = head[2]
        var cursor = head[3]
        var decoded_result: Optional[List[UInt8]] = None

        for _ in range(pairs):
            var key_start = cursor
            cursor = self._item_end(payload, key_start)
            if cursor <= key_start:
                return response^

            var key = self._decode_text_item(payload, key_start)

            var value_start = cursor
            cursor = self._item_end(payload, value_start)
            if cursor <= value_start:
                return response^

            if key == "id":
                response.id = Optional(self._decode_text_item(payload, value_start))
            elif key == "result":
                decoded_result = Optional(self._slice(payload, value_start, cursor))
            elif key == "error":
                response.error = self._decode_error_object(payload, value_start)

        if decoded_result:
            response.result_raw = decoded_result.value().copy()
        response.result = Optional(self.decode_value_to_string(response.result_raw))
        return response^

    def decode_value_to_string(self, payload: List[UInt8]) -> String:
        if len(payload) == 0:
            return "null"
        var parsed = self._decode_value_at(payload, 0)
        return parsed[0]

    def encode_text(self, s: String) -> List[UInt8]:
        var out = List[UInt8]()
        self._encode_text(s, out)
        return out^

    def encode_int(self, n: Int) -> List[UInt8]:
        var out = List[UInt8]()
        if n >= 0:
            self._encode_type_value(0, n, out)
        else:
            self._encode_type_value(1, -1 - n, out)
        return out^

    def encode_bool(self, b: Bool) -> List[UInt8]:
        var out = List[UInt8]()
        if b:
            out.append(UInt8(0xF5))
        else:
            out.append(UInt8(0xF4))
        return out^

    def encode_null(self) -> List[UInt8]:
        var out = List[UInt8]()
        out.append(UInt8(0xF6))
        return out^

    def encode_float64(self, f: Float64) -> List[UInt8]:
        var out = List[UInt8]()
        out.append(UInt8(0xFB))
        var bits = f.to_bits()
        out.append(UInt8((bits >> 56) & 0xFF))
        out.append(UInt8((bits >> 48) & 0xFF))
        out.append(UInt8((bits >> 40) & 0xFF))
        out.append(UInt8((bits >> 32) & 0xFF))
        out.append(UInt8((bits >> 24) & 0xFF))
        out.append(UInt8((bits >> 16) & 0xFF))
        out.append(UInt8((bits >> 8) & 0xFF))
        out.append(UInt8(bits & 0xFF))
        return out^

    def encode_array(self, items: List[List[UInt8]]) -> List[UInt8]:
        var out = List[UInt8]()
        self._encode_raw_array(items, out)
        return out^

    def encode_map(self, pairs: List[Tuple[String, List[UInt8]]]) -> List[UInt8]:
        var out = List[UInt8]()
        self._encode_map_header(len(pairs), out)
        for pair in pairs:
            self._encode_text(pair[0], out)
            for b in pair[1]:
                out.append(b)
        return out^

    def decode_live_notification(
        self, payload: List[UInt8]
    ) -> Optional[Tuple[String, String, List[UInt8]]]:
        # Returns (query_id, action, record_raw) if this is an unsolicited live notification.
        # A notification has "id": null in the envelope.
        if len(payload) < 2:
            return None

        var head = self._read_head(payload, 0)
        if head[0] != 5:
            return None

        var pairs = head[2]
        var cursor = head[3]
        var id_is_null = False
        var action = String("")
        var result_raw = List[UInt8]()

        for _ in range(pairs):
            var key_start = cursor
            cursor = self._item_end(payload, key_start)
            if cursor <= key_start:
                return None
            var key = self._decode_text_item(payload, key_start)

            var val_start = cursor
            cursor = self._item_end(payload, val_start)
            if cursor <= val_start:
                return None

            if key == "id":
                # Check for null (0xF6)
                if val_start < len(payload) and payload[val_start] == UInt8(0xF6):
                    id_is_null = True
            elif key == "result":
                result_raw = self._slice(payload, val_start, cursor)
                # Try to extract action from the result map
                action = self._extract_action(result_raw)

        if not id_is_null:
            return None
        return Optional(Tuple[String, String, List[UInt8]](String(""), action^, result_raw^))

    def _extract_action(self, payload: List[UInt8]) -> String:
        var head = self._read_head(payload, 0)
        if head[0] != 5:
            return ""
        var pairs = head[2]
        var cursor = head[3]
        for _ in range(pairs):
            var key_start = cursor
            cursor = self._item_end(payload, key_start)
            if cursor <= key_start:
                return ""
            var key = self._decode_text_item(payload, key_start)
            var val_start = cursor
            cursor = self._item_end(payload, val_start)
            if cursor <= val_start:
                return ""
            if key == "action":
                return self._decode_text_item(payload, val_start)
        return ""

    def encode_tagged_text(self, tag: Int, value: String) -> List[UInt8]:
        var out = List[UInt8]()
        self._encode_tag(tag, out)
        self._encode_text(value, out)
        return out^

    def encode_tagged_bytes(self, tag: Int, value: List[UInt8]) -> List[UInt8]:
        var out = List[UInt8]()
        self._encode_tag(tag, out)
        self._encode_bytes(value, out)
        return out^

    def _encode_tag(self, tag: Int, mut out: List[UInt8]):
        self._encode_type_value(6, tag, out)

    def _encode_map_header(self, count: Int, mut out: List[UInt8]):
        self._encode_type_value(5, count, out)

    def _encode_array_header(self, count: Int, mut out: List[UInt8]):
        self._encode_type_value(4, count, out)

    def _encode_text(self, value: String, mut out: List[UInt8]):
        var bytes = List(value.as_bytes())
        self._encode_type_value(3, len(bytes), out)
        for b in bytes:
            out.append(b)

    def _encode_bytes(self, value: List[UInt8], mut out: List[UInt8]):
        self._encode_type_value(2, len(value), out)
        for b in value:
            out.append(b)

    def _encode_raw_array(self, items: List[List[UInt8]], mut out: List[UInt8]):
        self._encode_array_header(len(items), out)
        for item in items:
            for b in item:
                out.append(b)

    def _encode_text_array(self, values: List[String], mut out: List[UInt8]):
        self._encode_array_header(len(values), out)
        for item in values:
            self._encode_text(item, out)

    def _encode_type_value(
        self,
        major_type: Int,
        value: Int,
        mut out: List[UInt8],
    ):
        var mt = UInt8(major_type << 5)
        if value < 24:
            out.append(mt | UInt8(value))
            return

        if value <= 0xFF:
            out.append(mt | UInt8(24))
            out.append(UInt8(value))
            return

        if value <= 0xFFFF:
            out.append(mt | UInt8(25))
            out.append(UInt8((value >> 8) & 0xFF))
            out.append(UInt8(value & 0xFF))
            return

        if value <= 0xFFFFFFFF:
            out.append(mt | UInt8(26))
            out.append(UInt8((value >> 24) & 0xFF))
            out.append(UInt8((value >> 16) & 0xFF))
            out.append(UInt8((value >> 8) & 0xFF))
            out.append(UInt8(value & 0xFF))
            return

        out.append(mt | UInt8(27))
        out.append(UInt8((value >> 56) & 0xFF))
        out.append(UInt8((value >> 48) & 0xFF))
        out.append(UInt8((value >> 40) & 0xFF))
        out.append(UInt8((value >> 32) & 0xFF))
        out.append(UInt8((value >> 24) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8(value & 0xFF))

    def _read_head(self, payload: List[UInt8], at: Int) -> Tuple[Int, Int, Int, Int]:
        if at < 0 or at >= len(payload):
            return Tuple(-1, -1, 0, at)

        var first = Int(payload[at])
        var major = first >> 5
        var ai = first & 0x1F
        var cursor = at + 1
        var value: Int

        if ai < 24:
            value = ai
            return Tuple(major, ai, value, cursor)
        if ai == 24:
            if cursor >= len(payload):
                return Tuple(-1, -1, 0, at)
            value = Int(payload[cursor])
            return Tuple(major, ai, value, cursor + 1)
        if ai == 25:
            if cursor + 1 >= len(payload):
                return Tuple(-1, -1, 0, at)
            value = (Int(payload[cursor]) << 8) | Int(payload[cursor + 1])
            return Tuple(major, ai, value, cursor + 2)
        if ai == 26:
            if cursor + 3 >= len(payload):
                return Tuple(-1, -1, 0, at)
            value = (
                (Int(payload[cursor]) << 24)
                | (Int(payload[cursor + 1]) << 16)
                | (Int(payload[cursor + 2]) << 8)
                | Int(payload[cursor + 3])
            )
            return Tuple(major, ai, value, cursor + 4)
        if ai == 27:
            if cursor + 7 >= len(payload):
                return Tuple(-1, -1, 0, at)
            value = 0
            for i in range(8):
                value = (value << 8) | Int(payload[cursor + i])
            return Tuple(major, ai, value, cursor + 8)

        return Tuple(-1, -1, 0, at)

    def _item_end(self, payload: List[UInt8], at: Int) -> Int:
        var head = self._read_head(payload, at)
        var major = head[0]
        var ai = head[1]
        var value = head[2]
        var cursor = head[3]
        if major < 0:
            return at

        # ints
        if major == 0 or major == 1:
            return cursor

        # bytes/text
        if major == 2 or major == 3:
            return cursor + value

        # array
        if major == 4:
            var end = cursor
            for _ in range(value):
                end = self._item_end(payload, end)
                if end <= cursor:
                    return at
                cursor = end
            return end

        # map
        if major == 5:
            var end = cursor
            for _ in range(value * 2):
                end = self._item_end(payload, end)
                if end <= cursor:
                    return at
                cursor = end
            return end

        # tag
        if major == 6:
            return self._item_end(payload, cursor)

        # simple / floats
        if major == 7:
            if ai < 24:
                return cursor
            if ai == 24:
                return cursor + 1
            if ai == 25:
                return cursor + 2
            if ai == 26:
                return cursor + 4
            if ai == 27:
                return cursor + 8
            return cursor

        return at

    def _decode_text_item(self, payload: List[UInt8], at: Int) -> String:
        var head = self._read_head(payload, at)
        if head[0] != 3:
            return ""
        var start = head[3]
        var stop = start + head[2]
        if stop > len(payload):
            return ""
        var b = self._slice(payload, start, stop)
        return String(unsafe_from_utf8=Span(b))

    def _try_render_record_id(self, payload: List[UInt8], at: Int) -> Optional[String]:
        """Tag-8 inner is a 2-element array [table, id]. Returns
        `"table:id"` when the inner is well-formed, None otherwise."""
        var head = self._read_head(payload, at)
        if head[0] != 4 or head[2] < 2:
            return None
        var cursor = head[3]
        var table = self._decode_text_item(payload, cursor)
        if table.byte_length() == 0:
            return None
        var id_at = self._item_end(payload, cursor)
        var id = self._decode_text_item(payload, id_at)
        if id.byte_length() == 0:
            return None
        return Optional(table + ":" + id)

    def _decode_int_item(self, payload: List[UInt8], at: Int) -> Optional[Int]:
        var head = self._read_head(payload, at)
        if head[0] == 0:
            return Optional(head[2])
        if head[0] == 1:
            return Optional(-1 - head[2])
        return None

    def _decode_error_object(self, payload: List[UInt8], at: Int) -> Optional[RpcErrorObject]:
        var head = self._read_head(payload, at)
        if head[0] != 5:
            return None

        var code = -1
        var message = String("")
        var cursor = head[3]

        for _ in range(head[2]):
            var key_start = cursor
            cursor = self._item_end(payload, key_start)
            if cursor <= key_start:
                return None
            var key = self._decode_text_item(payload, key_start)

            var val_start = cursor
            cursor = self._item_end(payload, val_start)
            if cursor <= val_start:
                return None

            if key == "code":
                var v = self._decode_int_item(payload, val_start)
                if v:
                    code = v.value()
            elif key == "message":
                message = self._decode_text_item(payload, val_start)

        return Optional(RpcErrorObject(code, message))

    def _slice(self, payload: List[UInt8], start: Int, stop: Int) -> List[UInt8]:
        var out = List[UInt8](capacity=max(0, stop - start))
        if start < 0 or stop > len(payload) or stop < start:
            return out^
        for i in range(start, stop):
            out.append(payload[i])
        return out^

    def _decode_value_at(self, payload: List[UInt8], at: Int) -> Tuple[String, Int]:
        var head = self._read_head(payload, at)
        var major = head[0]
        var ai = head[1]
        var value = head[2]
        var cursor = head[3]

        if major < 0:
            return Tuple(String("<invalid>"), at)

        if major == 0:
            return Tuple(String(value), cursor)
        if major == 1:
            return Tuple(String(-1 - value), cursor)
        if major == 2:
            return Tuple(String("<bytes len=" + String(value) + ">"), cursor + value)
        if major == 3:
            return Tuple(String("\"" + self._decode_text_item(payload, at) + "\""), cursor + value)
        if major == 4:
            var out = String("[")
            var end = cursor
            for i in range(value):
                if i > 0:
                    out += ", "
                var item = self._decode_value_at(payload, end)
                out += item[0]
                end = item[1]
            out += "]"
            return Tuple(out^, end)
        if major == 5:
            var out = String("{")
            var end = cursor
            for i in range(value):
                if i > 0:
                    out += ", "
                var key = self._decode_value_at(payload, end)
                end = key[1]
                var val = self._decode_value_at(payload, end)
                end = val[1]
                out += key[0] + ": " + val[0]
            out += "}"
            return Tuple(out^, end)
        if major == 6:
            # Render well-known SurrealDB tags in their natural SurrealQL
            # form rather than the raw `tag(N, <inner>)` shape.
            if value == CborTags.RECORD_ID:
                var rid = self._try_render_record_id(payload, cursor)
                if rid:
                    return Tuple(rid.value(), self._item_end(payload, cursor))
            if value == CborTags.NONE:
                return Tuple(String("NONE"), self._item_end(payload, cursor))
            if (
                value == CborTags.UUID_STRING
                or value == CborTags.DECIMAL_STRING
                or value == CborTags.DURATION_STRING
                or value == CborTags.TABLE
            ):
                # These tags wrap a plain string; render that without the
                # surrounding `tag(N, "...")` noise.
                var inner = self._decode_value_at(payload, cursor)
                return Tuple(inner[0], inner[1])
            var inner = self._decode_value_at(payload, cursor)
            return Tuple(String("tag(" + String(value) + ", " + inner[0] + ")"), inner[1])
        if major == 7:
            if ai == 20:
                return Tuple(String("false"), cursor)
            if ai == 21:
                return Tuple(String("true"), cursor)
            if ai == 22:
                return Tuple(String("null"), cursor)
            if ai == 23:
                return Tuple(String("undefined"), cursor)
            if ai == 24:
                return Tuple(String("simple(" + String(value) + ")"), cursor)
            if ai == 25:
                return Tuple(String("<float16>"), cursor)
            if ai == 26:
                return Tuple(String("<float32>"), cursor)
            if ai == 27:
                return Tuple(String("<float64>"), cursor)
            return Tuple(String("<simple>"), cursor)

        return Tuple(String("<unsupported>"), self._item_end(payload, at))



def encode_none() -> List[UInt8]:
    # SurrealDB custom NONE tag: 6(null)
    var codec = CborCodec()
    var out = List[UInt8]()
    codec._encode_tag(CborTags.NONE, out)
    out.append(UInt8(0xF6))
    return out^
